import ConnectionKit
import DesignKit
import InputKit
import RemoteDisplay
import SessionKit
import SwiftUI

#if DEBUG
/// Hands the environment auto-connect to exactly one scene per launch.
@MainActor
enum DebugAutoConnect {
    private static var claimed = false

    static func claim() -> Bool {
        defer { claimed = true }
        return !claimed
    }
}
#endif

struct RootView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(LinkSessionRegistry.self) private var linkSessions
    @Environment(\.openWindow) private var openWindow
    @State private var controller = SessionController(defaults: SessionController.environmentDefaults())
    let model: ConnectionsModel
    /// Connect to this computer with its saved password as soon as the view appears (opened from an App Mode window to unlock the Mac).
    var autoConnect: SavedConnection?
    /// Shown full screen over App Mode (iPhone): closes the cover. Offered as a Done button while not in a session, and called when the user
    /// disconnects from the session. Inside a session the toolbar's Disconnect does the job: a separate button floating over the Mac screen
    /// sat on the toolbar and its taps also reached the Mac.
    var onClose: (() -> Void)?

    private static func isInSession(_ state: SessionController.State) -> Bool {
        switch state {
        case .connected, .reconnecting: true
        default: false
        }
    }

    var body: some View {
        Group {
            switch controller.state {
            // Both states share one branch so SessionView (and the last frame) is not rebuilt when the connection drops and comes back.
            case .connected(let name), .reconnecting(let name, _, _):
                SessionView(controller: controller, name: name)
            default:
                ConnectionView(controller: controller, model: model, onClose: onClose)
            }
        }
        .onChange(of: controller.state) { old, new in
            if let onClose, Self.isInSession(old), new == .idle { onClose() } // disconnected from the toolbar: leave the cover
        }
        // Closing this window (app switcher, Stage Manager) releases the view but not the connection loop, which holds the controller:
        // without this the session kept running, decoding frames for nothing and reconnecting on its own.
        .onDisappear { controller.disconnect() }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background: controller.appDidEnterBackground()
            case .active: controller.appDidBecomeActive()
            case .inactive: controller.sceneDidDeactivate()
            @unknown default: break
            }
        }
        .task {
            if let saved = autoConnect, let password = model.password(for: saved), controller.state == .idle {
                controller.connect(target: saved.target, username: saved.username, password: password) { model.markUsed(saved) }
            }
            #if DEBUG
            // App Mode test hooks: LINK_HOST, LINK_PORT, LINK_PAIRING. First scene only.
            if #available(iOS 26, *), DebugLinkHooks.claim() {
                await DebugLinkHooks.run(model: model, registry: linkSessions) { role in
                    openWindow(id: AppModeScene.id, value: role)
                }
            }
            #endif
            #if DEBUG
            // Auto-connect for test runs: environment variables RFB_HOST, RFB_PORT, RFB_USER, RFB_PASSWORD.
            let environment = ProcessInfo.processInfo.environment
            // Only the first scene connects: a window opened later must not start a second session.
            if let host = environment["RFB_HOST"], DebugAutoConnect.claim() {
                let port = UInt16(environment["RFB_PORT"] ?? "") ?? 5900
                let username = environment["RFB_USER"] ?? ""
                let password = environment["RFB_PASSWORD"] ?? ""
                let shouldSave = environment["RFB_SAVE"] == "1" // exercise the save-connection flow without typing into the form
                controller.connect(host: host, port: port, username: username, password: password) {
                    guard shouldSave else { return }
                    model.remember(target: .host(host, port: port), username: username, password: password, name: host)
                }
            }
            #endif
        }
    }
}

struct SessionView: View {
    let controller: SessionController
    let name: String
    /// Frames of the floating controls in window coordinates. The remote-screen view ignores touches landing here, so the button
    /// receives the touch instead of it being sent to the Mac.
    @State private var toolbarFrame = CGRect.zero
    @State private var toolbarSize = CGSize.zero
    /// The toolbar while it is held, and whether a finger is on it: the gesture state also ends when the system takes the touch away.
    @State private var toolbarDrag: FloatingDrag?
    @GestureState private var isToolbarHeld = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var keyBarFrame = CGRect.zero
    @State private var bannerFrame = CGRect.zero
    @State private var thumbPadFrame = CGRect.zero
    @State private var consoleFrames: [CGRect] = []
    @State private var microphoneFrame = CGRect.zero
    /// The toolbar collapses into a small pill to make room for the Mac screen. Starts collapsed on a phone (`DeviceProfile`).
    @State private var isToolbarCollapsed: Bool
    @State private var showsSettings = false
    @State private var showsConsoleSettings = false
    /// Width of the window (points): an iPad app in Slide Over or a narrow Split View gets the phone layout.
    @State private var windowWidth = 0.0

    init(controller: SessionController, name: String) {
        self.controller = controller
        self.name = name
        var collapsed = controller.deviceProfile.startsWithCollapsedToolbar
        #if DEBUG
        if let value = ProcessInfo.processInfo.environment["RFB_TOOLBAR_COLLAPSED"] { collapsed = value == "1" }
        #endif
        _isToolbarCollapsed = State(initialValue: collapsed)
    }

    private var excludedRegions: [CGRect] {
        ([toolbarFrame, keyBarFrame, bannerFrame, microphoneFrame, thumbPadFrame] + consoleFrames)
            .filter { $0 != .zero }
            .map { $0.insetBy(dx: -12, dy: -12) }
    }

    /// Where the toolbar is: DEBUG UI tests can put it at the right with `SCREON_TOOLBAR_ALIGN=trailing`: XCUITest's `twoFingerTap()`
    /// puts its two fingers on the vertical centre line at the very top and bottom of the screen view, and on an iPad the top finger
    /// lands on the centred toolbar, so the view never sees a second touch.
    private var toolbarPlacement: FloatingPlacement {
        #if DEBUG
        if ProcessInfo.processInfo.environment["SCREON_TOOLBAR_ALIGN"] == "trailing" { return FloatingPlacement(edge: .top, along: 1) }
        #endif
        return controller.toolbarPlacement
    }

    /// How the toolbar is laid out: along the top and bottom in a row, along the sides upright.
    private struct ToolbarShape: Equatable {
        var edge: FloatingPlacement.Edge
        var isUpright: Bool
        var spacing = 8.0
    }

    private func toolbarShape(in room: CGSize) -> ToolbarShape {
        let edge = toolbarDrag?.edge ?? toolbarPlacement.edge
        guard edge.isSide else { return ToolbarShape(edge: edge, isUpright: false) }
        if isToolbarCollapsed { return ToolbarShape(edge: edge, isUpright: true) }
        // Upright it is a column of round buttons. A phone on its side has less height, and with the keyboard up not enough: then it stays a row.
        let count = showsSidebar ? 3.0 : 7.0
        let spacing = [8.0, 2.0].first { count * Metrics.hit + (count - 1) * $0 + 12 <= room.height }
        return ToolbarShape(edge: edge, isUpright: spacing != nil, spacing: spacing ?? 8)
    }

    /// The toolbar can be dragged to any edge, open or collapsed, and always rests against one.
    private var floatingToolbar: some View {
        GeometryReader { room in
            let shape = toolbarShape(in: room.size)
            toolbar(shape)
                .fixedSize(horizontal: isToolbarCollapsed || shape.isUpright, vertical: true)
                .onGeometryChange(for: CGSize.self) { $0.size } action: { toolbarSize = $0 }
                .claimingTouches(frame: $toolbarFrame)
                // Before the buttons inside: a drag that begins on one moves the toolbar and presses nothing.
                .highPriorityGesture(
                    DragGesture(minimumDistance: 8, coordinateSpace: .named(Self.toolbarRoom))
                        .updating($isToolbarHeld) { _, held, _ in held = true }
                        .onChanged { value in
                            var drag = toolbarDrag
                                ?? FloatingDrag(from: toolbarPlacement, at: value.startLocation, size: toolbarSize, in: room.size)
                            drag.move(to: value.location, headingFor: value.predictedEndLocation, in: room.size)
                            toolbarDrag = drag
                        }
                        .onEnded { _ in settleToolbar(in: room.size) }
                )
                .onChange(of: isToolbarHeld) { _, held in
                    if !held { settleToolbar(in: room.size) }
                }
                .accessibilityAction(named: "Move to top") { moveToolbar(to: .top) }
                .accessibilityAction(named: "Move to bottom") { moveToolbar(to: .bottom) }
                .accessibilityAction(named: "Move to left") { moveToolbar(to: .left) }
                .accessibilityAction(named: "Move to right") { moveToolbar(to: .right) }
                .position(toolbarDrag?.center(of: toolbarSize, in: room.size) ?? toolbarPlacement.center(of: toolbarSize, in: room.size))
                .animation(Motion.when(reduceMotion, Motion.surface), value: shape)
                .onChange(of: shape.edge) { Haptics.selection() }
        }
        .coordinateSpace(.named(Self.toolbarRoom))
        .padding(8)
        // Beside the keys at the bottom, not over them. At the bottom itself the keys make room (`screenArea`).
        .padding(.bottom, toolbarPlacement.edge.isSide ? bottomKeysHeight : 0)
    }

    private static let toolbarRoom = "toolbar-room"

    private var bottomKeysHeight: CGFloat {
        controller.isKeyBarVisible ? keyBarFrame.height : showsWideThumbPad ? thumbPadFrame.height : 0
    }

    private func settleToolbar(in room: CGSize) {
        guard let drag = toolbarDrag else { return }
        withAnimation(Motion.when(reduceMotion, Motion.surface)) {
            controller.setToolbarPlacement(drag.settled(size: toolbarSize, in: room))
            toolbarDrag = nil
        }
    }

    private func moveToolbar(to edge: FloatingPlacement.Edge) {
        controller.setToolbarPlacement(FloatingPlacement(edge: edge, along: 0.5))
    }

    private var isCompactWindow: Bool { DeviceProfile.isCompact(windowWidth: windowWidth) }
    private var isWideWindow: Bool { DeviceProfile.isWide(windowWidth: windowWidth) }

    /// The sidebar the user chose, unless the window is phone-sized: then its keys move to the extra-keys bar.
    private var sidebarPosition: SidebarPosition { isCompactWindow ? .hidden : controller.sidebarPosition }

    private var showsSidebar: Bool { sidebarPosition != .hidden }
    private var showsWideThumbPad: Bool {
        isWideWindow && acceptsInput && !controller.console.isConsoleModeActive && !controller.isKeyBarVisible
    }

    var body: some View {
        // The sidebar sits beside the Mac screen (not on top of it): the Mac screen shrinks to fit the rest, like Sidecar.
        HStack(spacing: 0) {
            if sidebarPosition == .leading { Sidebar(controller: controller, name: name, isWide: isWideWindow) }
            screenArea
            if sidebarPosition == .trailing { Sidebar(controller: controller, name: name, isWide: isWideWindow) }
        }
        .background(.black)
        .onGeometryChange(for: Double.self) { $0.size.width } action: { windowWidth = $0 }
        // The Mac screen gets the status bar's room (it used to sit over the Mac menu bar); the home indicator fades while idle.
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
        // The floating toolbar starts at the top, where iPadOS would drag the whole window instead of it.
        .defersSystemGestures(on: .top)
        // The controls float over a black letterbox: the whole window is dark for the session, so the system's menus and alerts are too
        // (`.environment(\.colorScheme)` would only darken SwiftUI views, and a menu would open light over the dark bar).
        .preferredColorScheme(.dark)
        .onChange(of: controller.isKeyBarVisible) { _, visible in
            if !visible { keyBarFrame = .zero } // the old frame must not block touches to the remote screen
        }
        .onChange(of: showsWideThumbPad) { _, visible in
            if !visible { thumbPadFrame = .zero }
        }
        .onChange(of: controller.console.isConsoleModeActive) { _, active in
            controller.syncConsoleGestureState()
            if !active { consoleFrames = [] }
        }
        .panel(isPresented: $showsSettings, title: Text("Options")) {
            SessionSettingsView(
                controller: controller,
                hasSidebar: !isCompactWindow,
                onOpenConsoleSettings: {
                    showsSettings = false
                    showsConsoleSettings = true
                }
            ) { showsSettings = false }
        }
        .panel(isPresented: $showsConsoleSettings, title: Text("Console")) {
            ConsoleSettingsView(console: controller.console) { showsConsoleSettings = false }
        }
        .alwaysDark()
        .hostsOverlays()
        // A screen that is watched is not touched: without this it goes dark in the middle of the work.
        .onAppear { UIApplication.shared.isIdleTimerDisabled = true }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var screenArea: some View {
        ZStack {
            ScreonRepresentable(
                controller: controller, excludedRegions: excludedRegions,
                keyboardAccessoryFrames: keyBarFrame == .zero ? [] : [keyBarFrame]
            )
                .ignoresSafeArea()
            if case .reconnecting = controller.state {
                // Dim and block touches: there is no session left to receive input.
                Color.black.opacity(0.45)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture {}
            }
            VStack(spacing: 8) {
                // Room for the toolbar while it is up here, so that banners appear under it.
                if toolbarPlacement.edge == .top { Color.clear.frame(height: toolbarSize.height + 8).allowsHitTesting(false) }
                if controller.isStatsVisible {
                    Text(controller.statsLine)
                        .type(.caption)
                        .monospacedDigit()
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .dock(Capsule())
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("stream-stats")
                }
                if !NetworkMonitor.shared.snapshot.isOnline, controller.isLive {
                    // The session cannot work without a network; say so before the connection itself notices.
                    Banner(Text("No internet connection"), icon: .offline, paint: .warning)
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("offline-banner")
                }
                switch controller.microphone.state {
                case .connecting, .on:
                    Banner(Text("Microphone on"), icon: .microphone, isBusy: controller.microphone.state == .connecting) {
                        Button("Turn off") { controller.setMicrophone(false) }.buttonStyle(ActionStyle(.plain))
                    }
                    .claimingTouches(frame: $microphoneFrame)
                    .accessibilityIdentifier("microphone-banner")
                case .off, .failed: EmptyView()
                }
                if let warning = controller.securityWarning {
                    Banner(Text(verbatim: warning), icon: .shieldAlert, paint: .warning)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("security-warning")
                }
                if case .reconnecting(let reconnectName, let attempt, let total) = controller.state {
                    reconnectBanner(name: reconnectName, attempt: attempt, total: total)
                } else if let notice = controller.clipboard.notice {
                    Banner(Text(verbatim: notice), icon: .clipboard)
                        .transition(.scale(scale: 0.92, anchor: .top).combined(with: .opacity))
                        .allowsHitTesting(false)
                }
                Spacer()
                if controller.isKeyBarVisible {
                    KeyBar(controller: controller, showsModifiers: !showsSidebar)
                        .claimingTouches(frame: $keyBarFrame)
                        .padding(.bottom, 4)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if showsWideThumbPad {
                    WideThumbPad(controller: controller)
                        .claimingTouches(frame: $thumbPadFrame)
                        .frame(maxWidth: .infinity, alignment: sidebarPosition == .trailing ? .leading : .trailing)
                        .padding(.bottom, 10)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if toolbarPlacement.edge == .bottom { Color.clear.frame(height: toolbarSize.height + 8).allowsHitTesting(false) }
            }
            .padding(.horizontal, 12)
            .animation(Motion.surface, value: controller.clipboard.notice)
            .animation(Motion.surface, value: controller.isKeyBarVisible)
            .animation(Motion.surface, value: showsWideThumbPad)
            floatingToolbar
            if controller.console.isConsoleModeActive, acceptsInput {
                ConsoleOverlayView(
                    console: controller.console,
                    onOpenSettings: { showsConsoleSettings = true },
                    onClose: { controller.console.setConsoleModeActive(false) },
                    onFramesChange: { consoleFrames = $0 }
                )
                .transition(.opacity)
            }
        }
    }

    private func reconnectBanner(name: String, attempt: Int, total: Int) -> some View {
        Banner(
            Text(controller.isApplyingQuality
                ? String(localized: "Changing picture quality…")
                : controller.isWaitingForNetwork
                ? String(localized: "No internet connection")
                : String(localized: "Reconnecting to \(name) (\(attempt)/\(total))…")),
            isBusy: true
        ) {
            Button("Cancel") { controller.disconnect() }.buttonStyle(ActionStyle(.plain))
        }
        .claimingTouches(frame: $bannerFrame)
        // When the banner disappears its frame must disappear too: `onGeometryChange` does not report when the view is removed, so
        // previously a strip under the toolbar (usually the Mac menu bar) stayed touch-blocked for the rest of the session after each reconnect.
        .onDisappear { bannerFrame = .zero }
    }

    // MARK: - Toolbar

    private var isReconnecting: Bool {
        if case .reconnecting = controller.state { return true }
        return false
    }

    private var statusPaint: Paint {
        if isReconnecting { return .warning }
        return controller.isViewOnly ? .accent : .success
    }

    private var statusText: String {
        if isReconnecting { return String(localized: "Reconnecting…") }
        return controller.isViewOnly ? String(localized: "View only") : String(localized: "Controlling")
    }

    /// What the dot says, for the upright toolbar that has no room for words.
    private var statusIcon: Icon { isReconnecting ? .refresh : controller.isViewOnly ? .eye : .pointer }

    @ViewBuilder
    private func toolbar(_ shape: ToolbarShape) -> some View {
        if isToolbarCollapsed { collapsedToolbar(shape) } else { fullToolbar(shape) }
    }

    /// The collapsed pill: tap to bring back the full toolbar. Its arrow points away from the edge, to where the toolbar opens.
    private func collapsedToolbar(_ shape: ToolbarShape) -> some View {
        let layout = shape.isUpright ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
        let arrow: Icon = switch shape.edge {
        case .top: .chevronDown
        case .bottom: .chevronUp
        case .left: .chevronRight
        case .right: .chevronLeft
        }
        return Button {
            withAnimation(Motion.surface) { isToolbarCollapsed = false }
        } label: {
            layout {
                LiveDot(statusPaint, isPulsing: isReconnecting)
                if shape.isUpright {
                    IconView(statusIcon, size: 20)
                } else {
                    Text(name).type(.caption).fontWeight(.semibold).lineLimit(1)
                }
                IconView(arrow, size: 16, isBold: true)
            }
            .foregroundStyle(.paint(.ink))
            .padding(shape.isUpright ? .vertical : .horizontal, 14)
            .frame(minWidth: Metrics.hit, minHeight: Metrics.hit)
            .dock(Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("Show toolbar")
        .accessibilityValue("\(name), \(statusText)")
    }

    /// The floating toolbar, laid out like Screen Sharing's: disconnect, computer name and status, common buttons, then the options menu.
    /// The keyboard and extra-keys buttons fill with the accent while they are on.
    private func fullToolbar(_ shape: ToolbarShape) -> some View {
        // One layout that changes, not two views: a drag that began on a button goes on while the toolbar turns.
        let layout = shape.isUpright ? AnyLayout(VStackLayout(spacing: shape.spacing)) : AnyLayout(HStackLayout(spacing: shape.spacing))
        return layout {
            // When the sidebar is showing it already has disconnect, keyboard and extra-keys: the toolbar stays compact and covers less of the Mac menu bar.
            if !showsSidebar {
                Button { controller.disconnect() } label: { IconView(.close, isBold: true) }
                    .buttonStyle(RoundStyle(isDanger: true))
                    .accessibilityLabel("Disconnect from \(name)")
            }

            Button {
                withAnimation(Motion.surface) { isToolbarCollapsed = true }
            } label: {
                Group {
                    if shape.isUpright {
                        VStack(spacing: 4) {
                            LiveDot(statusPaint, isPulsing: isReconnecting)
                            IconView(statusIcon, size: 20)
                        }
                        .foregroundStyle(.paint(.ink))
                        .frame(width: Metrics.hit, height: Metrics.hit)
                    } else {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(name).type(.label).lineLimit(1)
                            Status(Text(statusText), statusPaint, isLive: isReconnecting).lineLimit(1)
                        }
                        .frame(maxWidth: 120, alignment: .leading)
                        .padding(.leading, showsSidebar ? 10 : 2)
                        .frame(minHeight: Metrics.hit)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .accessibilityLabel(String(localized: "\(name), \(statusText). Tap to collapse the toolbar"))

            if !showsSidebar {
                Button { controller.toggleKeyboard() } label: { IconView(.keyboard) }
                    .buttonStyle(RoundStyle(isSelected: controller.isKeyboardVisible))
                    .disabled(!acceptsInput)
                    .accessibilityLabel("Keyboard")
                    .accessibilityAddTraits(controller.isKeyboardVisible ? .isSelected : [])
                Button { controller.toggleKeyBar() } label: { IconView(.extraKeys) }
                    .buttonStyle(RoundStyle(isSelected: controller.isKeyBarVisible))
                    .disabled(!acceptsInput)
                    .accessibilityLabel("Extra keys")
                    .accessibilityAddTraits(controller.isKeyBarVisible ? .isSelected : [])
            }
            // "Click to drag": the left button stays down until a tap drops (or this button is tapped again).
            Button { controller.toggleDragLock() } label: { IconView(.dragLock) }
                .buttonStyle(RoundStyle(isSelected: controller.isDragLocked))
                .disabled(!acceptsInput)
                .accessibilityLabel("Drag lock")
                .accessibilityAddTraits(controller.isDragLocked ? .isSelected : [])
            if !showsSidebar {
                Button { controller.console.toggleConsoleMode() } label: { IconView(.gamepad) }
                    .buttonStyle(RoundStyle(isSelected: controller.console.isConsoleModeActive))
                    .disabled(!acceptsInput)
                    .accessibilityLabel("Console mode")
                    .accessibilityAddTraits(controller.console.isConsoleModeActive ? .isSelected : [])
                    .accessibilityIdentifier("toolbar-console-button")
            }
            optionsButton
        }
        .padding(shape.isUpright ? .vertical : .horizontal, 6)
        .padding(shape.isUpright ? .horizontal : .vertical, 5)
        .dock(Capsule())
        .contentShape(Capsule()) // the whole pill receives the touch, not just the icon
    }

    private var acceptsInput: Bool { controller.isLive && !controller.isViewOnly }

    /// The options button: opens the settings sheet (icon and title, current value, a menu of the others; Disconnect at the foot).
    private var optionsButton: some View {
        Button { showsSettings = true } label: { IconView(.more) }
            .buttonStyle(RoundStyle())
            .accessibilityLabel("Options")
            .accessibilityIdentifier("options-button")
    }
}

/// The extra-keys bar: keys iOS lacks on the on-screen keyboard. Modifier keys (⌃ ⌥ ⌘ ⇧) are sticky: tap once to hold down,
/// it releases itself after the next key or click, so tapping ⌘ then typing `c` is Cmd+C. Double-tap quickly to lock, tap again to release.
/// When the sidebar is showing, the modifier keys live only on the sidebar.
struct KeyBar: View {
    let controller: SessionController
    var showsModifiers = true

    private static let modifiers: [(StickyModifier, String, String)] = [
        (.control, "⌃", "Control"), (.option, "⌥", "Option"), (.command, "⌘", "Command"), (.shift, "⇧", "Shift"),
    ]
    private static let keys: [(VirtualKey, String, String)] = [
        (.escape, "esc", "Escape"), (.tab, "tab", "Tab"),
        (.left, "←", String(localized: "Left arrow")), (.down, "↓", String(localized: "Down arrow")), (.up, "↑", String(localized: "Up arrow")), (.right, "→", String(localized: "Right arrow")),
        (.home, "home", "Home"), (.end, "end", "End"), (.pageUp, "pg↑", "Page Up"), (.pageDown, "pg↓", "Page Down"),
        (.forwardDelete, "del", String(localized: "Forward Delete")),
    ]

    /// Clipboard: choose the mode, fetch from the Mac, and the system Paste button to send to the Mac (this button reads the device
    /// clipboard without showing the permission prompt, unlike the app reading it itself).
    private var clipboardControls: some View {
        HStack(spacing: 6) {
            MenuButton(items: [
                MenuItem("Manual", isSelected: controller.clipboard.mode == .manual) { controller.clipboard.mode = .manual },
                MenuItem("Automatic", isSelected: controller.clipboard.mode == .shared) { controller.clipboard.mode = .shared },
            ]) { IconView(.clipboard, size: 20) }
                .buttonStyle(KeyStyle())
                .accessibilityLabel("Clipboard mode")
                .accessibilityValue(controller.clipboard.mode == .shared ? Text("Automatic") : Text("Manual"))

            Button { controller.clipboard.requestFromMac() } label: { IconView(.download, size: 20) }
                .buttonStyle(KeyStyle())
                .accessibilityLabel("Get clipboard from Mac")

            // The system's own paste control (it reads the clipboard without the permission prompt): dressed like the other keys. Its
            // icon is the system's, so the cap around it is cut to the key size and filled with the key colour.
            PasteButton(payloadType: String.self) { strings in
                controller.clipboard.send(text: strings.first ?? "")
            }
            .labelStyle(.iconOnly)
            .controlSize(.large)
            .buttonBorderShape(.roundedRectangle(radius: Metrics.Radius.control - 2))
            .tint(Paint.raised.color)
            .foregroundStyle(.paint(.ink))
            .scaleEffect(1.3) // the system draws its icon small; scaled up it matches the other keys' icons, and the clip cuts the cap to size
            .frame(width: Metrics.key.width, height: Metrics.key.height)
            .clipShape(.rounded(Metrics.Radius.control - 2))

            .accessibilityLabel("Send clipboard to Mac")
        }
    }

    /// Hold: tap, then any key, and that key stays down on the Mac until Hold is tapped again (Space-drag on a canvas, a game key, ...).
    private var holdButton: some View {
        Button { controller.toggleKeyHold() } label: {
            switch controller.keyHold {
            case .off: KeyText(String(localized: "Hold"))
            case .armed: KeyText(String(localized: "Hold…"))
            case .holding(_, let label): KeyText(String(localized: "Hold \(label)"))
            }
        }
        .buttonStyle(KeyStyle(isSelected: controller.keyHold != .off))
        .accessibilityLabel("Hold key")
        .accessibilityValue(holdAccessibilityValue)
        .accessibilityAddTraits(controller.keyHold == .off ? [] : .isSelected)
    }

    private var holdAccessibilityValue: String {
        switch controller.keyHold {
        case .off: ""
        case .armed: String(localized: "Press the key to hold")
        case .holding(_, let label): String(localized: "Holding \(label)")
        }
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                if showsModifiers {
                    ForEach(Self.modifiers, id: \.0) { modifier, symbol, name in
                        let state = controller.modifierStates[modifier] ?? .up
                        Button { controller.toggleModifier(modifier) } label: {
                            ZStack(alignment: .bottomTrailing) {
                                KeyText(symbol).frame(maxWidth: .infinity, maxHeight: .infinity)
                                if state == .locked { IconView(.lock, size: 12, isBold: true).padding(3) }
                            }
                        }
                        .buttonStyle(KeyStyle(isSelected: state != .up))
                        .accessibilityLabel(name)
                        .accessibilityValue(state == .locked ? String(localized: "Locked") : "")
                        .accessibilityAddTraits(state == .up ? [] : .isSelected)
                    }
                    Rectangle().fill(.paint(.line)).frame(width: 1, height: 22)
                }
                holdButton
                Rectangle().fill(.paint(.line)).frame(width: 1, height: 22)
                clipboardControls
                Rectangle().fill(.paint(.line)).frame(width: 1, height: 22)
                ForEach(Self.keys, id: \.0) { key, symbol, name in
                    Button { controller.press(key) } label: { KeyText(symbol) }
                        .buttonStyle(KeyStyle())
                    .accessibilityLabel(name)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .fixedSize(horizontal: false, vertical: true)
        // While reconnecting, a tapped sticky key would be dropped (no session) yet still show as sticky: disable the whole bar until reconnected.
        .disabled(!controller.isLive)
        .clipShape(.rounded(Metrics.Radius.card)) // keys scrolled to the ends must not stick out past the corners
        .dock(.rounded(Metrics.Radius.card))
        .contentShape(.rounded(Metrics.Radius.card))
    }
}

private extension View {
    /// Lets this floating control receive its own touches and reports its frame outward (so the remote-screen view ignores that region).
    ///
    /// Do not remove `simultaneousGesture`: a SwiftUI button overlaid on a UIViewRepresentable (the remote-screen view) does not
    /// receive touches unless that region has some SwiftUI gesture. Measured on a real iPad (iPadOS 27.0.1): without it, pressing
    /// the button does nothing, even with the touch region excluded from the view underneath. This empty gesture does nothing; it only
    /// makes SwiftUI claim the region.
    func claimingTouches(frame: Binding<CGRect>) -> some View {
        simultaneousGesture(TapGesture().onEnded {})
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame.wrappedValue = $0 }
    }
}

struct ScreonRepresentable: UIViewRepresentable {
    let controller: SessionController
    var excludedRegions: [CGRect] = []
    var keyboardAccessoryFrames: [CGRect] = []

    func makeUIView(context: Context) -> ScreonView {
        let view = ScreonView(frame: .zero, device: nil)
        controller.attach(view)
        return view
    }

    func updateUIView(_ uiView: ScreonView, context: Context) {
        uiView.excludedRegions = excludedRegions
        uiView.keyboardAccessoryFrames = keyboardAccessoryFrames
    }
}
