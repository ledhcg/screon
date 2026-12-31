import ConnectionKit
import Foundation
import InputKit
import MotionKit
import Network
import Observation
import RFBKit
import RemoteDisplay
import SessionKit
import UIKit

/// Controls the lifecycle of one connection: opens it, receives updates, pushes them to the view, forwards the user's input to the Mac,
/// reconnects automatically when it drops, and disconnects.
///
/// Runs on the main actor. The heavy decoding lives in `RFBSession` (its own actor), so the main thread only receives
/// a copy of the frame (copy-on-write) and pushes the changed regions to the GPU.
@MainActor
@Observable
final class SessionController {
    enum State: Equatable {
        case idle
        case connecting
        case connected(name: String)
        /// It had connected before but dropped, and is retrying. The last screen stays visible, input is ignored.
        case reconnecting(name: String, attempt: Int, of: Int)
        case failed(String)
    }

    private(set) var state: State = .idle {
        didSet { updateWatch() }
    }
    /// Security warning for the current session (weak VNC password, no authentication), shown for the whole session.
    private(set) var securityWarning: String?
    /// The device the app runs on (phone, iPad, Mac, Vision Pro): decides the defaults below.
    let deviceProfile: DeviceProfile
    /// Direct touch, trackpad or air pointer. Persisted between launches; the default depends on the device (`DeviceProfile.defaultTouchMode`).
    private(set) var touchMode: TouchMode
    /// How fast the air pointer moves. Persisted between launches.
    private(set) var airSpeed: AirSpeed
    /// Trackpad mode: tap, then touch again and drag, to drag with the button held (taps click a moment later). Persisted.
    private(set) var tapToDrag: Bool
    /// The Mac screen slides along when the pointer nears an edge of what is visible (zoomed in, keyboard up). Persisted.
    private(set) var followsPointerAtEdges: Bool
    /// "Click to drag": the left mouse button is held down until a tap or until it is turned off.
    private(set) var isDragLocked = false
    /// The Hold button of the extra-keys bar: off, waiting for a key, or holding one.
    private(set) var keyHold = KeyHold.State.off
    private(set) var isKeyboardVisible = false
    /// Fit, fill or native pixels. Persisted between launches.
    private(set) var displayMode: DisplayMode
    private(set) var isKeyBarVisible = false
    /// "View only" (Observe): no mouse or key events are sent to the Mac, only the picture is received. The clipboard is not pushed to the Mac either.
    private(set) var isViewOnly = false
    /// Draw the Mac cursor on screen (the server does not draw it into the frame).
    private(set) var isRemoteCursorVisible = true
    /// The Mac's own cursor or one of Screon's arrows. Persisted between launches, shared with App Mode windows.
    private(set) var cursorStyle: CursorStyle
    /// Stream statistics panel (frames/s, Mbit/s, decode ms, draw ms): to tell whether lag comes from the network, decoding or drawing.
    private(set) var isStatsVisible = false
    private(set) var streamStats: StreamStats?
    /// Modifier keys currently pressed on the Mac via the sidebar or extra-keys bar: held, sticky once, or locked. A key missing here is `.up`.
    private(set) var modifierStates: [StickyModifier: ModifierState] = [:]
    /// Sidecar-style modifier-key sidebar: left, right or hidden. Persisted between launches.
    private(set) var sidebarPosition: SidebarPosition
    /// The connected server is Apple's `screensharingd`: only then are smooth scrolling and pinch/rotate on the Mac available (message 23).
    private(set) var isAppleServer = false
    /// Trackpad-style scrolling with inertia on the Mac (message 23 type 11), on by default. Tested on a real Mac: apps receive scrolling
    /// precisely in points, with all phases and inertia. When off, scrolling uses standard RFB wheel notches.
    private(set) var smoothScroll: Bool
    /// Two-finger pinch/rotate: zoom the viewport on the iPad (default) or send to the Mac (message 23 type 3, 5 version 2, tested for real).
    private(set) var pinchSendsToMac: Bool
    /// What a double tap on Apple Pencil does. Persisted between launches.
    private(set) var pencilDoubleTapAction: PencilDoubleTapAction
    /// After the first pencil stroke, fingers only scroll and zoom (like Sidecar). Defaults to the system setting "Only Draw with Apple Pencil".
    private(set) var fingersOnlyScrollWithPencil: Bool
    /// Three-finger swipes send macOS Mission Control / App Windows / Spaces shortcuts. Persisted between launches.
    private(set) var threeFingerSwipes: Bool

    let clipboard: ClipboardBridge
    let console: ConsoleController
    /// This device's microphone on the Mac. Only a Mac reached through Screon on it can have one.
    let microphone = MicrophoneLink()
    @ObservationIgnored private let video = ScreenVideo()
    /// The picture is video from Screon on the Mac.
    private(set) var isVideoShowing = false
    /// Where the floating toolbar was put. Persisted between launches.
    private(set) var toolbarPlacement: FloatingPlacement
    /// Picture quality mode, persisted between launches (`UserDefaults`).
    private(set) var qualityMode: QualityMode
    /// Briefly reconnecting to apply the new color depth (the user just changed the quality mode). Lets the banner say what is actually happening.
    private(set) var isApplyingQuality = false
    /// The frame-rate cap currently applied (`nil` means unlimited), shown in the statistics panel.
    private(set) var currentMaxFramesPerSecond: Int?
    /// When to retry connecting, and when to stop. Change `ReconnectPolicy.standard` to tune the experience.
    @ObservationIgnored var reconnectPolicy = ReconnectPolicy.standard

    /// Returning from the background after longer than this means the old connection is considered dead and we reconnect right away, instead of waiting for the OS to report an error.
    static let staleAfterBackground: TimeInterval = 10
    /// A session that lives at least this long resets the next drop to the start of the backoff table. Prevents a "connects then drops immediately" loop.
    static let stableSessionDuration: Duration = .seconds(30)

    private struct Request {
        let target: SavedConnection.Target
        let username: String
        let password: String
        let onConnected: (@MainActor () -> Void)?
    }

    @ObservationIgnored private var governor = AdaptiveGovernor()
    /// Counters for the current statistics window; the receive loop adds to them and a separate clock reads them every second (even when the screen is idle).
    @ObservationIgnored private var pacing = FramePacing()
    @ObservationIgnored private var windowUpdates = 0
    @ObservationIgnored private var windowDraw = Duration.zero
    /// View size in device pixels, and the downscale factor the server was asked to apply for the current session (`nil` means not sent, i.e. 1).
    @ObservationIgnored private var viewPixelSize = CGSize.zero
    @ObservationIgnored private var serverScaleSent: Double?
    @ObservationIgnored private var scalingTask: Task<Void, Never>?
    /// Color depth of the open (or just opened) session: compared with the new mode to know whether changing mode needs a reconnect.
    @ObservationIgnored private var sessionDepth: ColorDepth?
    /// The next drop is us deliberately reconnecting to change quality: retry immediately, do not wait, and do not count it against the retry attempts.
    @ObservationIgnored private var reconnectingForQuality = false
    @ObservationIgnored private let defaults: UserDefaults
    static let qualityModeKey = "qualityMode"
    static let displayModeKey = "displayMode"
    static let sidebarPositionKey = "sidebarPosition"
    static let pencilDoubleTapKey = "pencilDoubleTap"
    static let smoothScrollKey = "appleSmoothScroll"
    static let pinchToMacKey = "pinchSendsToMac"
    static let pencilFingersKey = "pencilFingersOnlyScroll"
    static let touchModeKey = "touchMode"
    static let airSpeedKey = "airSpeed"
    static let tapToDragKey = "tapToDrag"
    static let followPointerKey = "followPointerAtEdges"
    static let toolbarPlacementKey = "toolbarEdge"
    static let threeFingerSwipesKey = "threeFingerSwipes"

    /// `UserDefaults` used for session settings. The debug build lets UI tests isolate it via `RFB_DEFAULTS_SUITE=<name>`, so the quality
    /// mode one test picks does not leak into another (each test uses its own name).
    static func environmentDefaults() -> UserDefaults {
        #if DEBUG
        if let suite = ProcessInfo.processInfo.environment["RFB_DEFAULTS_SUITE"], let defaults = UserDefaults(suiteName: suite) {
            return defaults
        }
        #endif
        return .standard
    }

    private var request: Request?
    @ObservationIgnored private var session: RFBSession?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private weak var screenView: ScreonView?
    @ObservationIgnored private let motionSource = AirMotion.source()
    /// The latest cursor image, because the server only sends it when the image changes: a view created later must still have it.
    @ObservationIgnored private var latestCursor: CursorImage?

    @ObservationIgnored private var wakeRequested = false
    @ObservationIgnored private var backgroundedAt: Date?
    @ObservationIgnored private var networkWatch: NetworkWatch?
    /// Reconnecting is paused because the device is offline; attempts are not used up meanwhile.
    private(set) var isWaitingForNetwork = false

    /// DEBUG BUILD ONLY: drop all mouse and key events before sending, letting only the clipboard through. For testing the clipboard against a real Mac
    /// without any chance of controlling it by mistake (even ⌘V only sends the clipboard and does not actually paste). Enabled with `RFB_DROP_INPUT=1`.
    @ObservationIgnored private var dropsInputForTesting = false
    /// DEBUG BUILD ONLY: open the stream statistics panel at the start of every session (`RFB_STATS=1`), to measure on an iPad when the menu cannot be tapped.
    @ObservationIgnored private var showsStatsByDefault = false

    init(clipboard: ClipboardBridge = ClipboardBridge(pasteboard: SystemPasteboard()), defaults: UserDefaults = .standard) {
        self.clipboard = clipboard
        self.console = ConsoleController(defaults: defaults)
        toolbarPlacement = FloatingPlacement(stored: defaults.array(forKey: Self.toolbarPlacementKey) as? [Double]) ?? .top
        self.defaults = defaults
        deviceProfile = .current
        touchMode = defaults.string(forKey: Self.touchModeKey).flatMap(TouchMode.init(storedValue:)) ?? deviceProfile.defaultTouchMode
        airSpeed = defaults.string(forKey: Self.airSpeedKey).flatMap(AirSpeed.init(rawValue:)) ?? .normal
        tapToDrag = defaults.object(forKey: Self.tapToDragKey) as? Bool ?? true
        followsPointerAtEdges = defaults.object(forKey: Self.followPointerKey) as? Bool ?? true
        qualityMode = defaults.string(forKey: Self.qualityModeKey).flatMap(QualityMode.init(rawValue:)) ?? .default
        displayMode = defaults.string(forKey: Self.displayModeKey).flatMap(DisplayMode.init(rawValue:)) ?? .default
        cursorStyle = defaults.string(forKey: CursorStylePreference.key).flatMap(CursorStyle.init(rawValue:)) ?? .default
        sidebarPosition = defaults.string(forKey: Self.sidebarPositionKey).flatMap(SidebarPosition.init(rawValue:))
            ?? .default(for: deviceProfile)
        smoothScroll = defaults.object(forKey: Self.smoothScrollKey) as? Bool ?? true
        pinchSendsToMac = defaults.bool(forKey: Self.pinchToMacKey)
        pencilDoubleTapAction = defaults.string(forKey: Self.pencilDoubleTapKey).flatMap(PencilDoubleTapAction.init(rawValue:))
            ?? .secondaryClick
        fingersOnlyScrollWithPencil = defaults.object(forKey: Self.pencilFingersKey) as? Bool
            ?? UIPencilInteraction.prefersPencilOnlyDrawing
        threeFingerSwipes = defaults.object(forKey: Self.threeFingerSwipesKey) as? Bool ?? (deviceProfile.kind == .pad)
        currentMaxFramesPerSecond = qualityMode.initialMaxFramesPerSecond
        console.onIntents = { [weak self] intents in
            self?.sendUserInput(intents)
            self?.screenView?.pointerMovedElsewhere(intents)
        }
        video.onChange = { [weak self] in self?.videoChanged(isShowing: $0) }
        video.onCursor = { [weak self] cursor in
            self?.latestCursor = cursor
            self?.screenView?.setCursor(cursor)
        }
        console.remoteSizeProvider = { [weak self] in self?.screenView?.remoteScreenSize ?? .zero }
        console.pointerProvider = { [weak self] in self?.screenView?.currentRemotePointer }
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        dropsInputForTesting = environment["RFB_DROP_INPUT"] == "1"
        isKeyBarVisible = environment["RFB_KEYBAR"] == "1"
        showsStatsByDefault = environment["RFB_STATS"] == "1"
        if let value = environment["RFB_SMOOTH_SCROLL"] { smoothScroll = value == "1" }
        if environment["RFB_PINCH_TO_MAC"] == "1" { pinchSendsToMac = true }
        if let position = environment["RFB_SIDEBAR"].flatMap(SidebarPosition.init(rawValue:)) { sidebarPosition = position }
        if environment["RFB_CONSOLE"] == "1" { console.setConsoleModeActive(true) }
        if let preset = environment["RFB_CONSOLE_PRESET"].flatMap(ConsolePreset.init(rawValue:)) { console.selectPreset(preset) }
        // UI tests tap at coordinates and expect direct touch whatever the device's default.
        if let mode = environment["RFB_TOUCH_MODE"].flatMap(TouchMode.init(storedValue:)) { touchMode = mode }
        if let mode = environment["RFB_QUALITY"].flatMap(QualityMode.init(rawValue:)) {
            qualityMode = mode
            currentMaxFramesPerSecond = mode.initialMaxFramesPerSecond
        }
        isStatsVisible = showsStatsByDefault
        #endif
        // Settings moved here from another device, which can do more than this one.
        if touchMode == .air, !supportsAirPointer { touchMode = deviceProfile.defaultTouchMode }
    }

    /// Attach the display view. If a frame already exists, show it immediately.
    func attach(_ view: ScreonView) {
        screenView = view
        video.attach(view)
        // User input goes through the session's ordered queue, so a "press" always reaches the Mac before its "release".
        view.onIntents = { [weak self] intents in self?.sendUserInput(intents) }
        view.motionSource = supportsAirPointer ? motionSource : nil
        view.airSensitivity = airSpeed.sensitivity
        view.touchPolicy = touchPolicy
        view.pinchSendsToMac = pinchSendsToMac && isAppleServer
        view.showsRemoteCursor = isRemoteCursorVisible
        view.cursorStyle = cursorStyle
        view.displayMode = displayMode
        view.acceptsRemoteInput = !isViewOnly
        view.onPixelSizeChange = { [weak self] size in self?.viewPixelSizeChanged(size) }
        view.drawsLocalCursor = sessionDepth != .reduced // 16-bit: the server draws the cursor itself, drawing another would give two cursors
        view.onContentPresented = { [weak self] time, merged in self?.pacing.recordPresent(at: time, mergedUpdates: merged) }
        view.onModifierStatesChange = { [weak self] states in self?.modifierStates = states }
        view.fingersOnlyScrollWithPencil = fingersOnlyScrollWithPencil
        view.threeFingerSwipesEnabled = threeFingerSwipes && !console.isConsoleModeActive
        view.onPencilDoubleTap = { [weak self] in self?.pencilDoubleTapped() }
        view.tapToDrag = tapToDrag
        view.followsPointerAtEdges = followsPointerAtEdges
        view.edgeFollowMargin = deviceProfile.edgeFollowMargin
        view.onDragLockChange = { [weak self] locked in self?.isDragLocked = locked }
        view.onKeyHoldChange = { [weak self] state in self?.keyHold = state }
        #if DEBUG
        // UI tests: XCUITest needs more than 0.3 s between two touches, so it can widen the tap-then-drag window.
        if let window = ProcessInfo.processInfo.environment["RFB_TAP_DRAG_WINDOW"].flatMap(Double.init) { view.tapToDragWindow = window }
        #endif
        if let latestCursor { view.setCursor(latestCursor) }
        // The view was created after a frame arrived (SwiftUI builds views later than data arrives): take the current frame from the session.
        // Do NOT keep a copy of the frame in the controller: the copy shares memory with the session, so every later update would force the
        // session to copy the whole 14.7 MB (2560x1440 screen) even if only a few pixels changed, for example while typing.
        if let session {
            Task { @MainActor [weak view] in
                let frame = await session.framebuffer
                view?.display(frame)
            }
        }
    }

    private let inputEncoder = RFBInputEncoder()

    /// User input. While reconnecting there is no session to send to: drop it instead of writing to a dead connection.
    private func sendUserInput(_ intents: [InputIntent]) {
        guard let session, !isViewOnly else { return }
        var outgoing = clipboard.prepareOutgoing(inputEncoder.encode(intents))
        #if DEBUG
        if dropsInputForTesting {
            outgoing = outgoing.filter {
                switch $0 {
                case .pointerEvent, .keyEvent: false
                default: true
                }
            }
        }
        #endif
        session.post(outgoing)
    }

    // MARK: - Connecting

    func connect(host: String, port: UInt16, username: String, password: String, onConnected: (@MainActor () -> Void)? = nil) {
        connect(target: .host(host, port: port), username: username, password: password, onConnected: onConnected)
    }

    /// - Parameter onConnected: runs on the main actor as soon as the first connection succeeds (for example to save the computer to the list).
    ///   Not run again on automatic reconnects.
    func connect(target: SavedConnection.Target, username: String, password: String, onConnected: (@MainActor () -> Void)? = nil) {
        switch state {
        case .connecting, .reconnecting: return
        default: break
        }
        // Say at once why it cannot work (offline, Tailscale address without Tailscale) instead of failing after a timeout.
        if let problem = NetworkPrecheck.problem(
            host: Self.host(of: target), network: NetworkMonitor.shared.snapshot, useTailscale: NetworkPreferences.useTailscale
        ) {
            state = .failed(NetworkPrecheck.message(for: problem))
            return
        }
        request = Request(target: target, username: username, password: password, onConnected: onConnected)
        resetSessionControls()
        state = .connecting
        task?.cancel()
        startNetworkWatch()
        task = Task { [weak self] in await self?.connectionLoop() }
    }

    func disconnect() {
        console.releaseAll()
        microphone.stop()
        screenView?.releaseAllInput() // release keys and mouse buttons before closing, so the Mac is not left with a stuck key
        task?.cancel()
        stopNetworkWatch()
        request = nil
        let closing = session
        session = nil
        securityWarning = nil
        clipboard.sessionEnded()
        latestCursor = nil
        reconnectingForQuality = false
        isApplyingQuality = false
        serverScaleSent = nil
        scalingTask?.cancel()
        resetSessionControls()
        state = .idle
        Task { await closing?.close() }
    }

    /// A live session exists to receive input (not while connecting or reconnecting).
    var isLive: Bool {
        if case .connected = state { return true }
        return false
    }

    /// The app window lost focus (switched to another window of the same app, Stage Manager): the key and button releases would not reach
    /// this view, so release right now. The per-scene deactivate notification in `ScreonView` covers system focus changes; this covers SwiftUI scene phase.
    func sceneDidDeactivate() {
        console.releaseAll()
        screenView?.releaseAllInput()
    }

    /// Dismiss the connection error and return to the idle state. Only has an effect while in `.failed`.
    func dismissFailure() {
        if case .failed = state { state = .idle }
    }

    /// Every session starts from the default configuration: a new view is always in fit mode, with the keyboard off, and in control mode.
    /// Without resetting, the toolbar buttons would show "on" while the new view has not followed.
    private func resetSessionControls() {
        isViewOnly = false
        updateWatch()
        isStatsVisible = showsStatsByDefault
        streamStats = nil
        isRemoteCursorVisible = true
        isKeyboardVisible = false
        isKeyBarVisible = false
        modifierStates = [:]
        isDragLocked = false
        keyHold = .off
        #if DEBUG
        let startsInConsole = ProcessInfo.processInfo.environment["RFB_CONSOLE"] == "1"
        console.setConsoleModeActive(startsInConsole)
        #else
        console.setConsoleModeActive(false)
        #endif
        console.setViewOnly(false)
    }

    /// Open a session; when a session that was alive drops, wait and reopen according to `reconnectPolicy`.
    /// If the very first open fails, report immediately (a wrong address or password should not be silently repeated).
    private func connectionLoop() async {
        guard let request else { return }
        let hasUsername = !request.username.isEmpty
        var retriesMade = 0
        var everConnected = false
        var name = ""

        while !Task.isCancelled {
            var current: RFBSession?
            var connectedAt: ContinuousClock.Instant?
            do {
                let depth = qualityMode.colorDepth
                let credentials = RFBCredentials(username: request.username, password: request.password)
                let opened: RFBSession
                var isLinked = false
                if case .helper(let publicKey, let helperName) = request.target {
                    // Through the paired Mac's helper: the tunnel authenticates the Mac and encrypts everything, RFB runs inside it.
                    let tunnel = try await LinkedMac.open(publicKey: publicKey, name: helperName)
                    opened = try await RFBConnection.open(over: tunnel, credentials: credentials, pixelFormat: depth.pixelFormat)
                    isLinked = true
                } else if let endpoint = request.target.endpoint {
                    opened = try await RFBConnection.open(endpoint: endpoint, credentials: credentials, pixelFormat: depth.pixelFormat)
                } else {
                    throw RFBError.malformed("connection target has no endpoint")
                }
                sessionDepth = depth
                current = opened
                guard !Task.isCancelled else {
                    await opened.close()
                    return
                }
                session = opened
                name = opened.serverInfo.name
                state = .connected(name: name)
                wakeRequested = false // a wake meant for an earlier wait must not cut the next backoff short
                securityWarning = ConnectionSecurityNotice.sessionWarning(for: opened.securityType, encrypted: isLinked)
                isApplyingQuality = false
                connectedAt = .now
                clipboard.sessionStarted(flavor: opened.flavor) { [weak self] messages in self?.session?.post(messages) }
                isAppleServer = opened.flavor == .apple
                applyServerFeatures()
                // The user changed the quality mode while this connection was in progress: the color depth just opened is stale. Reconnect right away.
                if qualityMode.colorDepth != depth {
                    isApplyingQuality = true
                    reconnectingForQuality = true
                    forceReconnect()
                }
                if !everConnected {
                    everConnected = true
                    request.onConnected?()
                }
                try await run(opened)
            } catch {
                // A deliberate disconnect closes the stream and throws; that is not an error to report.
                if Task.isCancelled { return }
                session = nil
                clipboard.sessionEnded()
                console.releaseAll()
                screenView?.releaseAllInput() // clear old key/touch state (input was dropped because there is no session)
                await current?.close()
                // The user pressed Disconnect while closing: `disconnect()` already set the state, do not overwrite it.
                if Task.isCancelled { return }

                guard everConnected else {
                    let offline = networkWatch?.isOnline == false
                    stopNetworkWatch()
                    microphone.stop()
                    self.request = nil // do not keep the password in memory after failing
                    state = .failed(offline
                        ? NetworkPrecheck.message(for: .offline)
                        : LinkedMac.failureMessage(for: error) ?? ConnectionFailureMessage.text(for: error, hasUsername: hasUsername))
                    return
                }
                if let networkWatch, !networkWatch.isOnline {
                    // No network: an attempt now can only fail and use up the allowance. Wait for it to come back, then retry at once.
                    state = .reconnecting(name: name, attempt: max(retriesMade, 1), of: reconnectPolicy.maxAttempts)
                    isWaitingForNetwork = true
                    await networkWatch.waitUntilOnline()
                    isWaitingForNetwork = false
                    if Task.isCancelled { return }
                    continue
                }
                if reconnectingForQuality {
                    // We closed the session ourselves to change the color depth: reconnect immediately, do not wait, and do not count it as a retry due to lost connection.
                    reconnectingForQuality = false
                    retriesMade = 0
                    state = .reconnecting(name: name, attempt: 1, of: reconnectPolicy.maxAttempts)
                    continue
                }
                isApplyingQuality = false
                if let connectedAt, ContinuousClock.now - connectedAt > Self.stableSessionDuration { retriesMade = 0 }

                switch reconnectPolicy.decision(after: error, attemptsMade: retriesMade) {
                case .retry(let delay, let attempt):
                    retriesMade = attempt
                    state = .reconnecting(name: name, attempt: attempt, of: reconnectPolicy.maxAttempts)
                    await wait(delay)
                case .giveUp(let reason):
                    stopNetworkWatch()
                    microphone.stop()
                    self.request = nil
                    latestCursor = nil
                    state = .failed(ConnectionFailureMessage.giveUp(
                        reason, error: error, name: name, hasUsername: hasUsername
                    ))
                    return
                }
            }
        }
    }

    /// Wait `delay`, or less if signaled: the network just came back, or the app just returned from the background.
    /// The flag is cleared when consumed, not on entry: a wake that arrived while the previous attempt was still failing (that can take
    /// 20–30 s) used to be wiped here, so the full backoff ran even though the user had just come back or the network had just returned.
    private func wait(_ delay: Duration) async {
        let end = ContinuousClock.now + delay
        while ContinuousClock.now < end, !wakeRequested, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(100))
        }
        wakeRequested = false
    }

    // MARK: - Background and network

    func appDidEnterBackground() {
        console.releaseAll()
        screenView?.releaseAllInput()
        microphone.stop() // nobody should be heard from an app that is not on screen
        video.stop() // iOS takes the hardware decoder away from an app that is not on screen
        backgroundedAt = Date()
    }

    func appDidBecomeActive() {
        defer { backgroundedAt = nil }
        switch state {
        case .reconnecting:
            wakeRequested = true // the user is back: retry now, do not wait out the backoff
        case .connected:
            if let backgroundedAt, Date().timeIntervalSince(backgroundedAt) > Self.staleAfterBackground {
                forceReconnect()
            } else {
                if backgroundedAt != nil { startVideo() }
                session?.checkIsAlive() // iOS may have closed the connection while the app was away
            }
        default:
            break
        }
    }

    /// Close the current session so the connection loop treats it as dropped and reconnects. Used when the connection is suspected dead but the OS has not reported it.
    func forceReconnect() {
        guard let old = session else { return }
        // Release keys, buttons and sticky keys BEFORE closing (the session is still alive, so the releases still reach the Mac). After closing they would be dropped
        // while the UI already considers them released, and ⌘ could get stuck on the Mac.
        console.releaseAll()
        screenView?.releaseAllInput()
        Task { await old.close() }
    }

    private func startNetworkWatch() {
        stopNetworkWatch()
        networkWatch = NetworkWatch { [weak self] before, after, outage in
            self?.networkChanged(before: before, after: after, outage: outage)
        }
    }

    private func stopNetworkWatch() {
        networkWatch?.stop()
        networkWatch = nil
        isWaitingForNetwork = false
    }

    /// The host part of a target, for the network checks; a Bonjour service has none (it is always on the local network).
    private static func host(of target: SavedConnection.Target) -> String {
        if case .host(let host, _) = target { return host }
        return ""
    }

    /// The network changed under the session (see `NetworkRecovery`): a live connection that cannot survive the change is
    /// reconnected now rather than left frozen until the transport notices (35 s or more); a waiting reconnect retries at once.
    private func networkChanged(before: NetworkSnapshot, after: NetworkSnapshot, outage: Duration?) {
        let sessionState: NetworkRecovery.Session = switch state {
        case .connected: .live
        case .reconnecting: .waitingToRetry
        default: .inactive
        }
        let viaTailscale = request.map { TailscaleNetwork.isTailscaleHost(Self.host(of: $0.target)) } ?? false
        switch NetworkRecovery.action(before: before, after: after, outage: outage, session: sessionState, viaTailscale: viaTailscale) {
        case .none: break
        case .retryNow: wakeRequested = true
        case .reconnect: forceReconnect()
        }
    }

    // MARK: - UI controls

    /// The phone can be turned to move the pointer: it is held in one hand and has the sensors.
    var supportsAirPointer: Bool { deviceProfile.supportsAirPointer && motionSource != nil }

    var supportsMicrophone: Bool {
        if case .helper = request?.target { true } else { false }
    }

    func setMicrophone(_ isOn: Bool) {
        guard isOn else { return microphone.stop() }
        guard case .helper(let publicKey, let name) = request?.target else { return }
        microphone.start(publicKey: publicKey, name: name)
    }

    // MARK: Apple Watch

    /// Input from the Watch, as an air mouse for the session on this iPhone.
    func receive(_ message: WatchMessage) { screenView?.receive(message) }

    private func updateWatch() {
        let isLive = if case .connected = state { !isViewOnly } else { false }
        WatchRemote.shared.update(self, isLive: isLive)
    }

    func setAirSpeed(_ speed: AirSpeed) {
        airSpeed = speed
        defaults.set(speed.rawValue, forKey: Self.airSpeedKey)
        screenView?.airSensitivity = speed.sensitivity
    }

    func setTapToDrag(_ enabled: Bool) {
        tapToDrag = enabled
        defaults.set(enabled, forKey: Self.tapToDragKey)
        screenView?.tapToDrag = enabled
    }

    func setFollowsPointerAtEdges(_ enabled: Bool) {
        followsPointerAtEdges = enabled
        defaults.set(enabled, forKey: Self.followPointerKey)
        screenView?.followsPointerAtEdges = enabled
    }

    /// "Click to drag": hold the left button down (the next swipes drag), or drop.
    func toggleDragLock() {
        screenView?.setDragLocked(!isDragLocked)
    }

    /// The Hold button: hold the next key down on the Mac, or release the held key.
    func toggleKeyHold() {
        screenView?.toggleKeyHold()
    }

    /// The current touch style, plus smooth scrolling when the server is Apple and the user enabled it.
    private var touchPolicy: TouchPolicy {
        var policy = TouchPolicy(mode: touchMode)
        policy.appleSmoothScroll = smoothScroll && isAppleServer
        return policy
    }

    /// The server just changed (new connection, reconnect): re-apply whatever depends on an Apple server.
    private func applyServerFeatures() {
        screenView?.touchPolicy = touchPolicy
        screenView?.pinchSendsToMac = pinchSendsToMac && isAppleServer
    }

    func setSmoothScroll(_ enabled: Bool) {
        smoothScroll = enabled
        defaults.set(enabled, forKey: Self.smoothScrollKey)
        applyServerFeatures()
    }

    func setPinchSendsToMac(_ enabled: Bool) {
        pinchSendsToMac = enabled
        defaults.set(enabled, forKey: Self.pinchToMacKey)
        applyServerFeatures()
    }

    func toggleKeyboard() {
        isKeyboardVisible.toggle()
        screenView?.isSoftwareKeyboardVisible = isKeyboardVisible
    }

    func toggleKeyBar() {
        isKeyBarVisible.toggle()
    }

    func toggleModifier(_ modifier: StickyModifier) {
        screenView?.toggleModifier(modifier)
    }

    func press(_ key: VirtualKey) {
        screenView?.press(key)
    }

    func modifierTouchDown(_ modifier: StickyModifier) {
        screenView?.modifierTouchDown(modifier)
    }

    func modifierTouchUp(_ modifier: StickyModifier) {
        screenView?.modifierTouchUp(modifier)
    }

    func mouseButtonDown(_ button: PointerButtons) {
        screenView?.externalMouseButtonDown(button)
    }

    func mouseButtonUp(_ button: PointerButtons) {
        screenView?.externalMouseButtonUp(button)
    }

    func setThreeFingerSwipes(_ enabled: Bool) {
        threeFingerSwipes = enabled
        defaults.set(enabled, forKey: Self.threeFingerSwipesKey)
        screenView?.threeFingerSwipesEnabled = enabled && !console.isConsoleModeActive
    }

    func syncConsoleGestureState() {
        screenView?.threeFingerSwipesEnabled = threeFingerSwipes && !console.isConsoleModeActive
    }

    /// The sidebar Undo button: ⌘Z on the Mac (with ⇧ sticky it becomes ⌘⇧Z, redo).
    func undo() {
        screenView?.pressCommandChord("z")
    }

    func setPencilDoubleTapAction(_ action: PencilDoubleTapAction) {
        pencilDoubleTapAction = action
        defaults.set(action.rawValue, forKey: Self.pencilDoubleTapKey)
    }

    func setFingersOnlyScrollWithPencil(_ enabled: Bool) {
        fingersOnlyScrollWithPencil = enabled
        defaults.set(enabled, forKey: Self.pencilFingersKey)
        screenView?.fingersOnlyScrollWithPencil = enabled
    }

    private func pencilDoubleTapped() {
        switch pencilDoubleTapAction {
        case .secondaryClick: screenView?.secondaryClickAtPointer()
        case .toggleKeyboard: toggleKeyboard()
        case .nothing: break
        }
    }

    func setSidebarPosition(_ position: SidebarPosition) {
        guard position != sidebarPosition else { return }
        // Hiding the sidebar releases sticky or locked modifier keys: there would be nowhere left to see or cancel them.
        if position == .hidden, !isKeyBarVisible { screenView?.releaseModifiers() }
        sidebarPosition = position
        defaults.set(position.rawValue, forKey: Self.sidebarPositionKey)
    }

    /// Switch between control and view only. Release every held key and button **before** blocking, so the Mac is not left with a stuck key.
    func setViewOnly(_ viewOnly: Bool) {
        guard viewOnly != isViewOnly else { return }
        if viewOnly {
            console.setViewOnly(true)
            screenView?.releaseAllInput()
            if isKeyboardVisible { toggleKeyboard() }
            isKeyBarVisible = false
        } else {
            console.setViewOnly(false)
        }
        isViewOnly = viewOnly
        updateWatch()
        screenView?.acceptsRemoteInput = !viewOnly
    }

    /// Change the quality mode. The frame rate changes immediately; the color depth cannot change mid-session (see `ColorDepth`), so if needed
    /// briefly reconnect (about one second, the last screen stays visible) to apply it.
    func setQualityMode(_ mode: QualityMode) {
        guard mode != qualityMode else { return }
        qualityMode = mode
        defaults.set(mode.rawValue, forKey: Self.qualityModeKey)
        governor = AdaptiveGovernor()
        currentMaxFramesPerSecond = mode.initialMaxFramesPerSecond
        guard let session else { return } // no session yet: applies on the next connection
        if sessionDepth != mode.colorDepth {
            isApplyingQuality = true
            reconnectingForQuality = true
            forceReconnect()
        } else {
            let interval = currentMaxFramesPerSecond.minimumUpdateInterval
            Task { await session.setMinimumUpdateInterval(interval) }
            startVideo()
            applyServerScaling() // "best performance" enables server-side downscaling, the other modes disable it
        }
    }

    /// The statistics line with the applied configuration, for example "20 fps · 12.3 Mbit/s · decode 1.9 ms · draw 0.7 ms · 16-bit · ≤20 fps".
    var statsLine: String {
        var line = streamStats?.summary ?? String(localized: "Measuring…")
        if isVideoShowing { line += " · video" }
        if sessionDepth == .reduced { line += " · 16 bit" }
        if let cap = currentMaxFramesPerSecond { line += " · " + String(localized: "≤\(cap) fps") }
        return line
    }

    func setStatsVisible(_ visible: Bool) {
        isStatsVisible = visible
        if !visible { streamStats = nil }
    }

    func setRemoteCursorVisible(_ visible: Bool) {
        isRemoteCursorVisible = visible
        screenView?.showsRemoteCursor = visible
    }

    func setCursorStyle(_ style: CursorStyle) {
        guard style != cursorStyle else { return }
        cursorStyle = style
        defaults.set(style.rawValue, forKey: CursorStylePreference.key)
        CursorStylePreference.current = style
        screenView?.cursorStyle = style
    }

    /// `false` in "Best performance" (16-bit): the Mac draws its cursor into the picture, so no cursor style applies.
    var drawsCursorLocally: Bool { sessionDepth != .reduced }

    func setDisplayMode(_ mode: DisplayMode) {
        guard mode != displayMode else { return }
        displayMode = mode
        defaults.set(mode.rawValue, forKey: Self.displayModeKey)
        screenView?.displayMode = mode
        applyServerScaling()
    }

    // MARK: - Server-side downscaling (match-device-resolution mode)

    private func viewPixelSizeChanged(_ size: CGSize) {
        viewPixelSize = size
        // Rotating the device or dragging Split View changes the size many times in a row: wait for the layout to settle and send once.
        scalingTask?.cancel()
        scalingTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            self?.applyServerScaling()
        }
    }

    /// Ask the Apple server to downscale the picture to exactly the view's pixel size (message type 8), or return to the original size when leaving that mode.
    /// Other servers: do nothing (`.device` mode then behaves like fit).
    private func applyServerScaling() {
        guard let session, session.flavor == .apple else { return }
        let remote = CGSize(width: Double(session.serverInfo.width), height: Double(session.serverInfo.height))
        let wanted = isVideoShowing ? 1 : displayMode.serverScale(remote: remote, viewPixels: viewPixelSize)
            ?? (qualityMode.prefersServerScaling ? DisplayMode.device.serverScale(remote: remote, viewPixels: viewPixelSize) : nil)
            ?? 1
        if let sent = serverScaleSent, abs(sent - wanted) < 0.002 { return }
        if serverScaleSent == nil, wanted == 1 { return } // a new session is already at the original size
        serverScaleSent = wanted
        session.post([.appleServerScaling(wanted)])
    }

    func setTouchMode(_ mode: TouchMode) {
        guard mode != touchMode, mode != .air || supportsAirPointer else { return }
        screenView?.releaseAllInput() // a drag begun in one mode must not go on in another
        touchMode = mode
        defaults.set(mode.storedValue, forKey: Self.touchModeKey)
        screenView?.touchPolicy = touchPolicy
    }

    // MARK: - Video

    /// A Mac with Screon on it sends its screen as video, except in "Best quality": only Screen Sharing's own pictures are free of loss.
    private func startVideo() {
        guard case .helper(let publicKey, let name) = request?.target, let session, qualityMode != .bestQuality else { return video.stop() }
        video.start(
            publicKey: publicKey, name: name, maxLongSide: qualityMode == .bestPerformance ? 1920 : 2880,
            displaySize: CGSize(width: Double(session.serverInfo.width), height: Double(session.serverInfo.height)), on: screenView)
    }

    private func videoChanged(isShowing: Bool) {
        isVideoShowing = isShowing
        applyServerScaling()
        guard let session else { return }
        Task { await session.setPictureElsewhere(isShowing) }
    }

    func setToolbarPlacement(_ placement: FloatingPlacement) {
        toolbarPlacement = placement
        defaults.set(placement.stored, forKey: Self.toolbarPlacementKey)
    }

    // MARK: - Receive loop

    private func run(_ session: RFBSession) async throws {
        // The session requests the next update itself as soon as it receives the header of the current one (`pipelinesUpdateRequests`),
        // so this loop does not call `requestUpdate`: it only receives, decodes and draws.
        //
        // At 16-bit we do NOT request a separate cursor image: the RFC says cursor pixels use the client format, but we have not measured which format the Apple server
        // sends it in (it only sends the cursor after the viewer has controlled the mouse). Without it the server draws the cursor into the
        // frame: worst case the cursor lags slightly, but the stream never goes out of sync and the session never drops.
        let encodings: [RFBEncoding] = sessionDepth == .reduced
            ? [.zrle, .copyRect, .desktopSize]
            : [.zrle, .copyRect, .cursor, .desktopSize]
        try await session.start(encodings: encodings)
        startVideo()
        defer { video.stop() }
        screenView?.drawsLocalCursor = sessionDepth != .reduced
        pacing = FramePacing()
        // New session: the adaptive controller starts again from the full tier, unless the mode has a fixed cap.
        governor = AdaptiveGovernor()
        currentMaxFramesPerSecond = qualityMode.initialMaxFramesPerSecond
        await session.setMinimumUpdateInterval(currentMaxFramesPerSecond.minimumUpdateInterval)
        serverScaleSent = nil
        applyServerScaling()

        windowUpdates = 0
        windowDraw = .zero
        // Statistics and the adaptive controller run on their own clock: an idle screen produces no events, but it must still
        // report 0 frames/s and still count as "light" so the full rate is restored.
        let statsTask = Task { [weak self] in await self?.measureStats(of: session) }
        defer { statsTask.cancel() }

        while !Task.isCancelled {
            switch try await session.nextEvent() {
            case .framebufferUpdate(let dirty, let cursor):
                if let cursor {
                    latestCursor = cursor
                    screenView?.setCursor(cursor)
                }
                // A copy-on-write copy, released right after drawing (not kept) so the session does not have to copy the whole buffer.
                let drawStart = ContinuousClock.now
                let frame = await session.framebuffer
                screenView?.display(frame, dirty: dirty.isEmpty ? nil : dirty)
                windowDraw += ContinuousClock.now - drawStart
                windowUpdates += 1
            case .clipboard(let transfer):
                clipboard.receive(transfer)
            case .serverCutText(let text):
                clipboard.receive(cutText: text)
            case .clipboardSkipped(let bytes):
                clipboard.noteSkipped(bytes: bytes)
            case .bell, .colourMapIgnored:
                break
            }
        }
    }

    /// Every second: compute figures from the delta of `session.statistics` and the receive loop's counters, then let the adaptive controller look.
    private func measureStats(of session: RFBSession) async {
        var baseline = await session.statistics
        var windowStart = ContinuousClock.now
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            let now = ContinuousClock.now
            let snapshot = await session.statistics
            var measured = StreamStats.measure(
                updates: windowUpdates,
                wireBytes: snapshot.payloadBytes.values.reduce(0, +) - baseline.payloadBytes.values.reduce(0, +),
                decode: snapshot.decodeTime - baseline.decodeTime,
                draw: windowDraw,
                over: now - windowStart
            )
            let received = video.drainCounters()
            if isVideoShowing {
                measured = StreamStats.measure(
                    updates: received.frames, wireBytes: received.bytes, decode: received.decode, draw: .zero, over: now - windowStart)
            }
            if windowUpdates == 0, received.frames == 0 { pacing.resetBaseline() } // an idle screen is not stutter
            measured?.pacing = pacing.drain()
            windowUpdates = 0
            windowDraw = .zero
            baseline = snapshot
            windowStart = now
            if isStatsVisible {
                streamStats = measured
                #if DEBUG
                // To the device console (devicectl --console) to read exact figures when the mirrored image is too small.
                if measured != nil { print("RS_STATS \(statsLine)") }
                #endif
            }
            if qualityMode == .adaptive, !isVideoShowing, let measured, let change = governor.observe(measured) {
                currentMaxFramesPerSecond = change.maxFramesPerSecond
                await session.setMinimumUpdateInterval(change.maxFramesPerSecond.minimumUpdateInterval)
            }
        }
    }
}
