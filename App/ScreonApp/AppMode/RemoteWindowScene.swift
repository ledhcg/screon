import ConnectionKit
import DesignKit
import InputKit
import LinkProtocol
import RemoteDisplay
import SessionKit
import SwiftUI
import UIKit
import WindowKit

/// Type of the `NSUserActivity` each remote-window scene publishes (declared in `NSUserActivityTypes`).
enum AppModeActivity {
    static let windowType = "com.ledinhcuong.screon.window"
}

/// State of one remote-window scene: which window it shows, its input encoder, the debounced stream size, the size of the Mac window,
/// and the menus and key commands of the Mac app in it.
@available(iOS 26, *)
@MainActor
@Observable
final class RemoteWindowSceneModel {
    let computerID: UUID
    let ref: WindowRef
    let sceneID = SceneID(UUID().uuidString)

    private(set) var connection: AppModeConnection?
    var fitMode: WindowFitMode = .fit
    var isKeyboardVisible = false

    @ObservationIgnored weak var view: AppWindowView?
    @ObservationIgnored private(set) weak var windowScene: UIWindowScene?
    @ObservationIgnored private weak var keyCommandHost: UIViewController?
    @ObservationIgnored private var encoder: LinkInputEncoder?
    @ObservationIgnored private var subscribedWindow: WindowID?
    @ObservationIgnored private var pixelSize: CGSize = .zero
    @ObservationIgnored private var resizeTask: Task<Void, Never>?
    @ObservationIgnored private var isPaused = false
    @ObservationIgnored private var debouncer = ResizeDebouncer()
    @ObservationIgnored private var frameTask: Task<Void, Never>?
    @ObservationIgnored private var contentSize: CGSize = .zero
    @ObservationIgnored private var installedKeyCommands: [UIKeyCommand] = []
    @ObservationIgnored private var appliedTitle: String?
    /// Set by the view: closes this scene.
    @ObservationIgnored var closeHandler: (() -> Void)?

    init(computerID: UUID, windowRef: String) {
        self.computerID = computerID
        ref = WindowRef(encoded: windowRef) ?? WindowRef(windowID: nil, query: nil)
    }

    // MARK: Lifecycle

    func start(registry: LinkSessionRegistry) {
        guard connection == nil, let connection = registry.acquireConnection(computerID: computerID) else { return }
        self.connection = connection
        connection.attach(scene: sceneID, ref: ref)
    }

    func stop(registry: LinkSessionRegistry) {
        guard let connection else { return }
        resizeTask?.cancel()
        frameTask?.cancel()
        removeKeyCommands()
        FocusedRemoteMenu.shared.blur(self)
        SceneRegistry.shared.unregister(sceneID)
        connection.detach(scene: sceneID)
        self.connection = nil
        subscribedWindow = nil
        registry.release(computerID: computerID)
    }

    /// The window this scene shows now, once the Mac's snapshot has told which it is.
    var boundWindow: WindowID? { connection?.bindingState(of: sceneID)?.windowID }

    var boundState: WindowState? { boundWindow.flatMap { connection?.workspace.window($0) } }

    /// The Mac app of the window this scene shows.
    var focusedBundleID: String? { boundState?.bundleID }

    /// Keeps the subscription in line with the bound window and the view size. Call whenever either changes.
    func syncSubscription() {
        guard let connection else { return }
        let window = boundWindow
        if let old = subscribedWindow, old != window {
            connection.unsubscribe(old)
            subscribedWindow = nil
            encoder = nil
        }
        guard let window, pixelSize.width > 0, !isPaused else { return }
        subscribedWindow = window
        let rate = windowScene?.screen.maximumFramesPerSecond ?? 60
        connection.subscribe(window: window, pixelSize: pixelSize, maxFramesPerSecond: rate)
    }

    /// The view was resized (Stage Manager, rotation): ask for a stream of the new size once it stops changing.
    func viewPixelSizeChanged(_ size: CGSize) {
        pixelSize = size
        resizeTask?.cancel()
        resizeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            self?.syncSubscription()
        }
    }

    // MARK: Scene and geometry

    /// The scene the view lives in is known.
    func sceneAvailable(_ scene: UIWindowScene?) {
        guard let scene else { return }
        windowScene = scene
        SceneRegistry.shared.register(sceneID, scene: scene)
        applyWindowMetadata()
    }

    /// The view controller above the window view: key commands added to it reach the Mac app while this scene has the focus.
    func keyCommandHostAvailable(_ controller: UIViewController?) {
        guard let controller, controller !== keyCommandHost else { return }
        keyCommandHost = controller
        installKeyCommands()
    }

    /// Title of the scene and its size limits follow the Mac window (call when its title or limits change).
    func applyWindowMetadata() {
        guard let scene = windowScene, let state = boundState else { return }
        if appliedTitle != state.title, !state.title.isEmpty {
            appliedTitle = state.title
            scene.title = state.title
        }
        guard let restrictions = scene.sizeRestrictions else { return }
        let info = state.info
        let actions = WindowActionAvailability(window: state)
        if actions.canResize {
            let limits = SceneSizeLimits(minSize: info.minSize, maxSize: info.maxSize)
            restrictions.minimumSize = CGSize(width: limits.minimum.width, height: limits.minimum.height)
            restrictions.maximumSize = limits.maximum.map { CGSize(width: $0.width, height: $0.height) } ?? Self.noMaximum
        } else {
            // A window the Mac cannot resize keeps its size on the iPad too.
            let fixed = SceneSizeLimits(minSize: info.frame.size, maxSize: info.frame.size).clamp(info.frame.size)
            restrictions.minimumSize = CGSize(width: fixed.width, height: fixed.height)
            restrictions.maximumSize = CGSize(width: fixed.width, height: fixed.height)
        }
    }

    private static let noMaximum = CGSize(width: 10_000, height: 10_000)

    /// The area the window fills changed (points). A drag sends many of these; one `window.setFrame` leaves once it settles.
    func sceneSizeChanged(_ size: CGSize) {
        contentSize = size
        // The one scene of an iPhone is a fixed screen, not a window the person drags: rotating it or showing a keyboard must not resize
        // the Mac window (most Mac windows cannot be that narrow, and the picture would be rebuilt each time). "Resize the Mac window to
        // fit" stays available by hand.
        guard UIDevice.current.userInterfaceIdiom != .phone else { return }
        debouncer.observe(LinkSize(width: Double(size.width), height: Double(size.height)), at: Self.now)
        scheduleFrameSend()
    }

    /// "Resize the Mac window to fit this window", sent right away.
    func resizeMacWindowToScene() {
        sendFrame(LinkSize(width: Double(contentSize.width), height: Double(contentSize.height)))
    }

    private static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    private func scheduleFrameSend() {
        guard frameTask == nil else { return }
        frameTask = Task { [weak self] in
            while !Task.isCancelled, let self, let deadline = self.debouncer.deadline {
                try? await Task.sleep(for: .seconds(max(0.05, deadline - Self.now)))
                guard !Task.isCancelled else { break }
                let resizing = self.windowScene?.effectiveGeometry.isInteractivelyResizing ?? false
                if let size = self.debouncer.poll(at: Self.now, isInteractivelyResizing: resizing) { self.sendFrame(size) }
            }
            self?.frameTask = nil
        }
    }

    private func sendFrame(_ size: LinkSize) {
        guard let connection, let state = boundState, WindowActionAvailability(window: state).canResize, size.width >= 1, size.height >= 1 else { return }
        let limits = SceneSizeLimits(minSize: state.info.minSize, maxSize: state.info.maxSize)
        connection.setFrame(window: state.id, size: limits.clamp(size))
    }

    // MARK: Focus

    func scenePhaseChanged(_ phase: ScenePhase) {
        guard let connection else { return }
        switch phase {
        case .background:
            isPaused = true
            view?.releaseAllInput()
            FocusedRemoteMenu.shared.blur(self)
            if let window = subscribedWindow { connection.pause(window: window) }
        case .inactive:
            view?.releaseAllInput()
            FocusedRemoteMenu.shared.blur(self)
        case .active:
            connection.appDidBecomeActive()
            FocusedRemoteMenu.shared.focus(self)
            if isPaused {
                isPaused = false
                if let window = subscribedWindow { connection.resume(window: window) } else { syncSubscription() }
            }
        @unknown default:
            break
        }
    }

    // MARK: Menus and key commands

    /// This scene has the focus: fetch its app's menu and take over the shortcuts.
    func focusGained() {
        if let bundleID = focusedBundleID { connection?.requestMenu(bundleID: bundleID) }
        installKeyCommands()
    }

    func pressMenu(bundleID: String, path: [UInt16]) {
        connection?.pressMenu(bundleID: bundleID, path: path)
    }

    /// The menu to show now. Waits a moment when nothing is cached yet; a cached tree is shown at once and refreshed behind it.
    func menuEntriesWaiting(bundleID: String) async -> [RemoteMenuEntry] {
        guard let connection else { return [] }
        let cached = connection.menuEntries(bundleID: bundleID)
        connection.requestMenu(bundleID: bundleID, force: true)
        if !cached.isEmpty { return cached }
        for _ in 0..<12 {
            try? await Task.sleep(for: .milliseconds(50))
            let entries = connection.menuEntries(bundleID: bundleID)
            if !entries.isEmpty { return entries }
        }
        return []
    }

    /// Mac key equivalents become key commands of this scene with priority over the system, so ⌘-shortcuts reach the Mac app. Shortcuts of
    /// iPadOS and Screon are left out, and ⌘W stays with Screon when it closes the iPad window.
    func installKeyCommands() {
        removeKeyCommands()
        guard let host = keyCommandHost, let connection, let bundleID = focusedBundleID else { return }
        let policy = AppModePreferences.closeShortcut
        let entries = connection.menuEntries(bundleID: bundleID)
        for command in RemoteMenuMapper.keyCommands(from: entries, closePolicy: policy) {
            let key = UIKeyCommand(
                title: command.title, image: nil, action: #selector(UIResponder.screonRemoteMenuItem(_:)), input: command.shortcut.input,
                modifierFlags: command.shortcut.modifiers.uiKit,
                propertyList: RemoteMenuBar.propertyList(bundleID: bundleID, path: command.path), alternates: [],
                discoverabilityTitle: nil, attributes: [], state: .off)
            key.wantsPriorityOverSystemBehavior = true
            host.addKeyCommand(key)
            installedKeyCommands.append(key)
        }
        if policy == .closeIPadWindow {
            let close = UIKeyCommand(
                title: String(localized: "Close window"), image: nil, action: #selector(UIResponder.screonCloseRemoteWindow(_:)),
                input: "w", modifierFlags: .command, propertyList: nil, alternates: [], discoverabilityTitle: nil, attributes: [], state: .off)
            close.wantsPriorityOverSystemBehavior = true
            host.addKeyCommand(close)
            installedKeyCommands.append(close)
        }
    }

    private func removeKeyCommands() {
        for command in installedKeyCommands { keyCommandHost?.removeKeyCommand(command) }
        installedKeyCommands = []
    }

    // MARK: Window actions

    func macCommand(_ command: LinkWindowCommand) {
        guard let window = boundWindow else { return }
        connection?.command(command, on: window)
    }

    func requestCloseScene() { closeHandler?() }

    /// Shows another window of the app in this scene (tabs, iPhone). A window that another scene shows comes forward there.
    func switchTo(_ window: WindowID) {
        guard let connection else { return }
        if case .focusExisting(let scene) = connection.switchScene(sceneID, to: window) { SceneRegistry.shared.activate(scene) }
    }

    // MARK: Input

    func send(_ intents: [InputIntent]) {
        guard let connection, let window = boundWindow else { return }
        if encoder?.window != window { encoder = LinkInputEncoder(window: window) }
        connection.sendInput(encoder?.encode(intents) ?? [])
    }
}

/// The scene of one Mac window.
@available(iOS 26, *)
struct RemoteWindowSceneView: View {
    let role: SceneRole
    let computerID: UUID
    @Environment(LinkSessionRegistry.self) private var registry
    @Environment(ConnectionsModel.self) private var computers
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @Environment(PhoneNavigation.self) private var phone: PhoneNavigation?
    @State private var model: RemoteWindowSceneModel
    @State private var pairing: SavedConnection?
    @State private var showsSettings = false
    @State private var showsMenus = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppModePreferences.openStyleKey) private var openStyle = AppOpenStyle.separateWindows.rawValue

    init(role: SceneRole, computerID: UUID, windowRef: String) {
        self.role = role
        self.computerID = computerID
        _model = State(initialValue: RemoteWindowSceneModel(computerID: computerID, windowRef: windowRef))
    }

    private var presentation: RemoteWindowPresentation {
        guard let connection = model.connection else { return RemoteWindowPresentation(overlay: .connecting) }
        let binding = connection.bindingState(of: model.sceneID)
        let hasFrame = binding?.windowID.map { connection.framesShown.contains($0) } ?? false
        return RemoteWindowStatus.present(
            connection: connection.phase, binding: binding, workspace: connection.workspace, helper: connection.helper, hasFrame: hasFrame
        )
    }

    private var opener: AppModeOpener {
        AppModeOpener(computerID: computerID, openWindow: openWindow, showHere: phone.map { phone in
            { window in if let connection = model.connection { phone.show(window, in: connection, computerID: computerID) } }
        })
    }

    /// Windows to offer in the tab bar: the app's windows with tabs, or every window on iPhone is offered by the switcher sheet instead.
    private var tabItems: [WindowSwitcherItem] {
        guard phone == nil, openStyle == AppOpenStyle.tabs.rawValue, let connection = model.connection, let bundleID = model.focusedBundleID else { return [] }
        let items = WindowSwitcher.items(
            workspace: connection.workspace, current: model.boundWindow, bindings: connection.bindings, thisScene: model.sceneID, onlyApp: bundleID)
        return items.count > 1 ? items : []
    }

    private var activityReference: String? {
        guard let connection = model.connection, let window = model.boundWindow else { return nil }
        return WindowRef(window: window, in: connection.workspace)?.encoded
    }

    private var showsSwitcher: Binding<Bool> { Binding(get: { phone?.showsSwitcher ?? false }, set: { phone?.showsSwitcher = $0 }) }

    /// One of this scene's sheets is over the window: the keyboard belongs to the sheet then (Escape closes it), not to the Mac.
    private var hasSheet: Bool { showsSettings || showsMenus || showsSwitcher.wrappedValue }

    var body: some View {
        let shown = presentation
        ZStack {
            AppWindowRepresentable(model: model, acceptsInput: shown.overlay?.coversWindow != true, isCovered: hasSheet)
                .ignoresSafeArea()
            if let overlay = shown.overlay {
                RemoteWindowOverlayView(overlay: overlay, perform: perform).transition(.opacity)
            }
            VStack {
                if let banner = shown.banner {
                    Banner(Text(verbatim: banner.text), icon: banner == .secureInput ? .lock : .alert, paint: .warning)
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                        .accessibilityIdentifier("secure-input-banner")
                }
                Spacer()
            }
            .padding(.top, 8)
            .allowsHitTesting(false)
            topBar
        }
        .animation(Motion.when(reduceMotion, Motion.surface), value: shown.banner)
        .animation(Motion.fade, value: shown.overlay == nil)
        .background { Paint.canvas.color.ignoresSafeArea() }
        .background {
            SceneBridge(
                onScene: { scene in model.sceneAvailable(scene) },
                onSize: { size in model.sceneSizeChanged(size) },
                onController: { controller in model.keyCommandHostAvailable(controller) })
        }
        .onAppear {
            model.closeHandler = { closeScene() }
            model.start(registry: registry)
        }
        .onDisappear { model.stop(registry: registry) }
        .onChange(of: model.boundWindow) { _, _ in
            model.syncSubscription()
            model.applyWindowMetadata()
            if scenePhase == .active { model.focusGained() }
        }
        .onChange(of: model.boundState?.info.title) { _, _ in model.applyWindowMetadata() }
        .onChange(of: model.boundState?.capabilities) { _, _ in model.applyWindowMetadata() }
        .onChange(of: model.connection?.isConnected) { _, connected in
            // The menu asked for before the link was up was never sent: ask again as soon as it is.
            if connected == true, scenePhase == .active { model.focusGained() }
        }
        .onChange(of: model.connection?.menuRevision) { _, _ in
            model.installKeyCommands()
            FocusedRemoteMenu.shared.menusChanged()
        }
        .onChange(of: model.connection?.newWindows.toOpen) { _, _ in
            if let connection = model.connection { opener.openNewWindows(of: connection) }
        }
        .onChange(of: scenePhase) { _, phase in model.scenePhaseChanged(phase) }
        .userActivity(AppModeActivity.windowType, isActive: activityReference != nil) { activity in
            activity.targetContentIdentifier = activityReference
            activity.title = model.boundState?.title
            activity.userInfo = ["computer": computerID.uuidString, "ref": activityReference ?? ""]
            activity.isEligibleForHandoff = false
        }
        .fullScreenCover(item: $pairing) { computer in
            AppModePairingView(computer: computer, model: computers) {
                pairing = nil
                model.connection?.retry()
            }
        }
        .panel(isPresented: $showsSettings, title: Text("Options")) {
            WindowSettingsSheet(
                model: model, isPhone: phone != nil, close: { showsSettings = false }, openDesktop: { perform(.openDesktop) }, closeScene: { closeScene() })
        }
        .panel(isPresented: $showsMenus, title: Text("Menus")) {
            RemoteMenuSheet(model: model) { showsMenus = false }
        }
        .panel(isPresented: showsSwitcher, title: Text("Windows")) {
            if let connection = model.connection, let phone {
                WindowSwitcherSheet(connection: connection, computerID: computerID, current: model.boundWindow, phone: phone)
            }
        }
        .hostsOverlays()
        // Everything over a Mac window is dark in any theme.
        .alwaysDark()
        .preferredColorScheme(.dark)
    }

    // MARK: Top bar

    private var topBar: some View {
        VStack(spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                if let phone {
                    Button {
                        phone.showsSwitcher = true
                    } label: {
                        IconView(.stack, size: 20)
                    }
                    .buttonStyle(RoundStyle())
                    .accessibilityLabel("Windows")
                    .accessibilityIdentifier("window-switcher-button")
                }
                Spacer()
                menusButton
                windowMenu
            }
            let items = tabItems
            if !items.isEmpty { tabBar(items) }
            Spacer()
        }
        .padding(8)
    }

    private func tabBar(_ items: [WindowSwitcherItem]) -> some View {
        DockTabs(
            items.map { DockTabs.Item($0.id, title: $0.title.isEmpty ? $0.appName : $0.title, identifier: "tab-\($0.id.rawValue)") },
            selection: items.first(where: \.isCurrent)?.id
        ) { model.switchTo($0) }
        .frame(maxWidth: 520)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("window-tabs")
    }

    /// The Mac app's menu bar: a button that opens the menus as a bottom sheet (also the way to them where the system menu bar is not shown).
    private var menusButton: some View {
        Button { showsMenus = true } label: { IconView(.menu, size: 20) }
            .buttonStyle(RoundStyle())
            .accessibilityLabel("Menus")
            .accessibilityIdentifier("menus-button")
    }

    /// The options button: opens the window's settings sheet.
    private var windowMenu: some View {
        Button { showsSettings = true } label: { IconView(.more, size: 20) }
            .buttonStyle(RoundStyle())
            .accessibilityLabel("Window options")
            .accessibilityIdentifier("window-menu")
    }

    // MARK: Actions

    /// Closes the iPad window (destroying its scene), or on iPhone goes back to the launcher.
    private func closeScene() {
        if let phone {
            phone.showLauncher()
        } else if !SceneRegistry.shared.destroy(model.sceneID) {
            dismissWindow(id: AppModeScene.id, value: role)
        }
    }

    private func perform(_ action: RemoteWindowAction) {
        switch action {
        case .close:
            closeScene()
        case .reopen:
            model.connection?.reopen(scene: model.sceneID)
        case .openDesktop:
            if phone == nil {
                openWindow(id: AppModeScene.id, value: SceneRole.computerDesktop(computerID: computerID))
            } else {
                phone?.desktopComputerID = computerID
            }
        case .pairAgain:
            pairing = computers.saved.first { $0.id == computerID }
        case .retry:
            model.connection?.retry()
        }
    }
}

extension RemoteWindowOverlay {
    /// The sign of what is wrong.
    var icon: Icon {
        switch self {
        case .connecting, .reconnecting, .lookingForWindow, .waitingForFirstFrame: .refresh
        case .windowClosed, .appQuit: .closeWindow
        case .macLocked: .lock
        case .permissionMissing: .shieldAlert
        case .versionMismatch: .download
        case .deviceRevoked, .identityChanged, .denied: .shieldAlert
        case .replaced, .connectionLost: .weakSignal
        case .waitingForNetwork: .offline
        case .tailscaleNotConnected, .tailscaleTurnedOff: .network
        }
    }
}

/// The message over (or instead of) a window, with its buttons.
@available(iOS 26, *)
struct RemoteWindowOverlayView: View {
    let overlay: RemoteWindowOverlay
    let perform: (RemoteWindowAction) -> Void

    private var isBusy: Bool {
        switch overlay {
        case .connecting, .reconnecting, .lookingForWindow, .waitingForFirstFrame: true
        default: false
        }
    }

    var body: some View {
        ZStack {
            Paint.canvas.color.opacity(overlay.coversWindow ? 0.78 : 0.25).ignoresSafeArea()
            VStack(spacing: 14) {
                if isBusy {
                    Spinner(size: 36).foregroundStyle(Paint.accent.color).padding(.bottom, 2)
                } else {
                    DrawnIcon(overlay.icon, size: 40).foregroundStyle(Paint.accent.color)
                }
                Group {
                    Text(verbatim: overlay.title).type(.heading)
                    if let message = overlay.message { Text(verbatim: message).type(.body, .inkSoft) }
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true) // never cut short: some of it is a warning about who the Mac is
                if !overlay.actions.isEmpty {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) { buttons(isWide: false) }
                        VStack(spacing: 8) { buttons(isWide: true) }
                    }
                    .padding(.top, 4)
                }
            }
            .padding(24)
            .frame(maxWidth: 380)
            .dock(.rounded(Metrics.Radius.card))
            .arrives()
            .padding(16)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("window-status")
        }
    }

    private func buttons(isWide: Bool) -> some View {
        ForEach(overlay.actions, id: \.self) { action in
            Button { perform(action) } label: { Text(verbatim: action.title) }
                .buttonStyle(ActionStyle(action == overlay.actions.first && !isBusy ? .primary : .quiet, isWide: isWide))
        }
    }
}

/// Bridges `AppWindowView` into SwiftUI.
@available(iOS 26, *)
struct AppWindowRepresentable: UIViewRepresentable {
    let model: RemoteWindowSceneModel
    let acceptsInput: Bool
    let isCovered: Bool

    final class Coordinator { var wasCovered = false }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> AppWindowView {
        let view = AppWindowView(frame: .zero, device: nil)
        view.onIntents = { [model] intents in model.send(intents) }
        view.onViewPixelSize = { [model] size in model.viewPixelSizeChanged(size) }
        model.view = view
        return view
    }

    func updateUIView(_ view: AppWindowView, context: Context) {
        view.fitMode = model.fitMode
        view.acceptsRemoteInput = acceptsInput && !isCovered
        let isKeyboardVisible = model.isKeyboardVisible
        // The sheets are views of the same window, so nothing takes the keyboard from this view when one opens: it lets go by itself, or
        // Escape and typing would still reach the Mac and the on-screen keyboard would stay under the sheet.
        if isCovered {
            if view.isFirstResponder { _ = view.resignFirstResponder() }
        } else {
            view.isSoftwareKeyboardVisible = isKeyboardVisible
            if context.coordinator.wasCovered, !view.isFirstResponder { _ = view.becomeFirstResponder() }
        }
        context.coordinator.wasCovered = isCovered
        let window = model.boundWindow
        view.stream = window.flatMap { model.connection?.stream(for: $0) }
    }
}
