import ConnectionKit
import DesignKit
import LinkProtocol
import SessionKit
import SwiftUI
import WindowKit

/// The launcher scene of one Mac: its running apps (with window counts), recent apps and all installed apps, with search. Tapping an
/// app launches or activates it and shows its windows, one iPad scene per window (or tabs in one scene, see the settings).
@available(iOS 26, *)
struct LauncherView: View {
    let computerID: UUID
    @Environment(LinkSessionRegistry.self) private var registry
    @Environment(\.openWindow) private var openWindow
    @Environment(\.displayScale) private var displayScale
    @Environment(PhoneNavigation.self) private var phone: PhoneNavigation?
    @Environment(\.leaveAppMode) private var leaveAppMode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(ThemeChoice.key) private var theme = ThemeChoice.system.rawValue
    @ScaledMetric(relativeTo: .footnote) private var cardWidth: CGFloat = 104
    @State private var connection: AppModeConnection?
    @State private var query = ""
    @State private var showsSettings = false

    /// With this many apps or fewer everything is in sight and there is nothing to search.
    private static let fewApps = 12

    private var opener: AppModeOpener {
        AppModeOpener(computerID: computerID, openWindow: openWindow, showHere: phone.map { phone in
            { window in if let connection { phone.show(window, in: connection, computerID: computerID) } }
        })
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Group {
                if let connection {
                    content(connection)
                } else {
                    Spinner(size: 36).foregroundStyle(Paint.accent.color)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background { Paint.canvas.color.ignoresSafeArea() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("launcher")
        .onAppear {
            if connection == nil { connection = registry.acquireConnection(computerID: computerID) }
        }
        .onDisappear {
            guard connection != nil else { return }
            connection = nil
            registry.release(computerID: computerID)
        }
        .panel(isPresented: $showsSettings, title: Text("Settings")) { AppModePreferencesView(isPhone: leaveAppMode != nil) }
        .hostsOverlays()
        .preferredColorScheme(ThemeChoice(rawValue: theme)?.scheme)
    }

    private var header: some View {
        ScreenHeader(connection?.macName.map { Text(verbatim: $0) } ?? Text("App Mode")) {
            // Also on an iPad: the system may bring back this window alone, and then nothing else leads to the computers.
            Button { if let leaveAppMode { leaveAppMode() } else { openWindow(id: AppModeScene.id, value: SceneRole.desktop) } } label: { IconView(.chevronLeft, size: 20) }
                .buttonStyle(RoundStyle())
                .accessibilityLabel("Computers")
                .accessibilityIdentifier("launcher-leave")
        } trailing: {
            Button { showDesktop() } label: { IconView(.screen, size: 20) }
                .buttonStyle(RoundStyle())
                .accessibilityLabel("Show on full desktop")
                .accessibilityIdentifier("launcher-desktop")
            Button { showsSettings = true } label: { IconView(.settings, size: 20) }
                .buttonStyle(RoundStyle())
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("launcher-settings")
        }
        // A window of iPadOS has its own buttons in the top corner: the title starts beside them.
        .containerCornerOffset(.leading, sizeToFit: true)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .frame(maxWidth: 640)
    }

    @ViewBuilder
    private func content(_ connection: AppModeConnection) -> some View {
        let status = RemoteWindowStatus.present(
            connection: connection.phase, binding: nil, workspace: connection.workspace, helper: connection.helper, hasFrame: false
        )
        if connection.phase != .connected, let overlay = status.overlay {
            statusView(overlay, connection: connection)
        } else {
            list(connection)
        }
    }

    @ViewBuilder
    private func statusView(_ overlay: RemoteWindowOverlay, connection: AppModeConnection) -> some View {
        let canRetry = overlay.actions.contains(.retry) || connection.phase == .connecting || Self.isReconnecting(connection.phase)
        Group {
            // A spinner only while something is under way: a failure that needs the user (pair again, turn Tailscale on,
            // update an app) must not look like it is still loading.
            if case .failed = connection.phase {
                EmptyState(LocalizedStringKey(overlay.title), icon: overlay.icon, message: overlay.message.map { Text(verbatim: $0) }) {
                    if canRetry { Button("Try again") { connection.retry() }.buttonStyle(ActionStyle()) }
                }
            } else {
                VStack(spacing: 16) {
                    Spinner(size: 40).foregroundStyle(Paint.accent.color)
                    Text(verbatim: overlay.title).type(.title).multilineTextAlignment(.center)
                    if let message = overlay.message { Text(verbatim: message).type(.body, .inkSoft).multilineTextAlignment(.center) }
                    if canRetry { Button("Try again") { connection.retry() }.buttonStyle(ActionStyle(.quiet)) }
                }
                .frame(maxWidth: 380)
                .padding(24)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("launcher-status")
    }

    private static func isReconnecting(_ phase: ConnectionPhase) -> Bool {
        if case .reconnecting = phase { return true }
        return false
    }

    private func list(_ connection: AppModeConnection) -> some View {
        let listing = LauncherListing.build(
            directory: connection.directory, workspace: connection.workspace, badges: connection.newWindows.badges, query: query)
        let permissionHints = RemoteWindowOverlay.permissionHints(connection.helper)
        return ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if !permissionHints.isEmpty { permissionCard(permissionHints).arrives() }
                if !query.isEmpty || appCount(connection) > Self.fewApps {
                    Field("Search apps", text: $query, icon: .search)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.search)
                        .accessibilityAddTraits(.isSearchField)
                        .accessibilityIdentifier("launcher-search")
                }
                if listing.isEmpty {
                    empty(connection).frame(maxWidth: .infinity).padding(.top, 40)
                } else {
                    ForEach(listing.sections, id: \.section) { section in
                        VStack(alignment: .leading, spacing: 12) {
                            Text(verbatim: section.section.title).type(.label, .inkSoft).padding(.horizontal, 4).accessibilityAddTraits(.isHeader)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: cardWidth), spacing: 12)], spacing: 12) {
                                ForEach(Array(section.entries.enumerated()), id: \.element.id) { index, entry in
                                    // Only what is in sight at first rises into place: a card scrolled to is simply there.
                                    if index < Self.fewApps, section.section != .results {
                                        card(entry, connection: connection).arrives(index)
                                    } else {
                                        card(entry, connection: connection)
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 8)
            .padding(.bottom, 28)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.immediately)
        .task(id: connection.phase) {
            guard connection.phase == .connected else { return }
            connection.requestApps(.recent)
            connection.requestApps(.installed)
        }
        .onChange(of: connection.newWindows.toOpen) { _, _ in opener.openNewWindows(of: connection) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("launcher-list")
    }

    private func appCount(_ connection: AppModeConnection) -> Int {
        let directory = connection.directory
        return Set((connection.workspace.sortedApps + directory.recent + directory.installed).map(\.bundleID)).count
    }

    @ViewBuilder
    private func empty(_ connection: AppModeConnection) -> some View {
        if !query.isEmpty {
            EmptyState("No apps found", icon: .search) { EmptyView() }
        } else if connection.directory.hasLoaded(.installed) {
            EmptyState("No apps", icon: .grid) { EmptyView() }
        } else {
            Spinner(size: 36).foregroundStyle(Paint.accent.color)
        }
    }

    /// Without these permissions the Mac's windows can be neither listed nor streamed; say so instead of showing "0 windows".
    private func permissionCard(_ hints: [String]) -> some View {
        HStack(alignment: .top, spacing: 12) {
            IconView(.shieldAlert, size: 24).foregroundStyle(Paint.warning.color)
            VStack(alignment: .leading, spacing: 4) {
                Text("Screon needs permission on the Mac").type(.heading)
                ForEach(hints, id: \.self) { Text(verbatim: $0).type(.caption, .inkSoft) }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("launcher-permissions")
    }

    private func card(_ entry: LauncherEntry, connection: AppModeConnection) -> some View {
        Button {
            opener.open(app: entry.app.bundleID, in: connection)
        } label: {
            VStack(spacing: 6) {
                AppIconView(app: entry.app, store: connection.icons, scale: displayScale, points: 56).padding(.bottom, 2)
                Text(verbatim: entry.app.name).type(.caption).fontWeight(.semibold).multilineTextAlignment(.center).lineLimit(2, reservesSpace: true)
                Text(verbatim: entry.isRunning ? windowCountText(entry.windowCount) : " ").type(.caption, .inkSoft).lineLimit(1)
            }
            .padding(.horizontal, 8)
            .padding(.top, 22)
            .padding(.bottom, 12)
            .frame(maxWidth: .infinity)
            .card()
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel(Text(verbatim: entry.app.name))
        .accessibilityValue(Text(verbatim: spokenState(entry)))
        .accessibilityIdentifier("app-row-\(entry.app.bundleID)")
        .overlay(alignment: .topLeading) {
            if entry.badge > 0 {
                CountBadge(entry.badge).padding(8).allowsHitTesting(false).accessibilityHidden(true).transition(.scale.combined(with: .opacity))
            }
        }
        .overlay(alignment: .topTrailing) {
            if entry.isRunning { moreButton(entry, connection: connection) }
        }
        .animation(Motion.when(reduceMotion, Motion.delight), value: entry.badge)
    }

    /// What else can be done with a running app. An app that does not run can only be opened, which is what its card does.
    private func moreButton(_ entry: LauncherEntry, connection: AppModeConnection) -> some View {
        MenuButton(items: [
            MenuItem("Open", icon: .window) { opener.open(app: entry.app.bundleID, in: connection) },
            MenuItem("Quit", icon: .power, isDanger: true, identifier: "app-quit-\(entry.app.bundleID)") {
                Haptics.warning()
                connection.quitApp(bundleID: entry.app.bundleID)
            },
        ]) {
            // The dots sit in the corner, clear of the icon; the whole 44 points take the touch.
            IconView(.more, size: 20).foregroundStyle(Paint.ink.color)
                .padding(.top, 4)
                .padding(.trailing, 9)
                .frame(width: Metrics.hit, height: Metrics.hit, alignment: .topTrailing)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressableStyle())
        .accessibilityLabel("More for \(entry.app.name)")
        .accessibilityIdentifier("app-more-\(entry.app.bundleID)")
    }

    private func spokenState(_ entry: LauncherEntry) -> String {
        var parts: [String] = []
        if entry.isRunning { parts.append(windowCountText(entry.windowCount)) }
        if entry.badge > 0 { parts.append(String(localized: "\(entry.badge) new windows")) }
        return parts.joined(separator: ", ")
    }

    private func windowCountText(_ count: Int) -> String {
        count == 1 ? String(localized: "1 window") : String(localized: "\(count) windows")
    }

    private func showDesktop() {
        if let phone {
            phone.desktopComputerID = computerID
        } else {
            openWindow(id: AppModeScene.id, value: SceneRole.computerDesktop(computerID: computerID))
        }
    }
}

/// An app icon from the cache, with a placeholder until it arrives.
@available(iOS 26, *)
struct AppIconView: View {
    let app: LinkAppInfo
    let store: AppIconStore
    let scale: Double
    var points: Double = 40

    var body: some View {
        AppTile(store.image(for: app, points: points, scale: scale).map { Image(uiImage: $0) }, size: points)
    }
}

/// Settings of App Mode, the content of a sheet: how windows open, what new windows do, and what ⌘W does.
@available(iOS 26, *)
struct AppModePreferencesView: View {
    /// A phone shows one window at a time: how to arrange them, and the keys of an iPad window, are not its business.
    let isPhone: Bool
    @AppStorage(AppModePreferences.openStyleKey) private var openStyle = AppOpenStyle.separateWindows.rawValue
    @AppStorage(AppModePreferences.newWindowPolicyKey) private var newWindowPolicy = NewWindowPolicy.autoOpen.rawValue
    @AppStorage(AppModePreferences.closeShortcutKey) private var closeShortcut = CloseShortcutPolicy.closeIPadWindow.rawValue

    var body: some View {
        Panel {
            if !isPhone {
                ChoiceRow("App windows", icon: .windows, selection: $openStyle, options: [
                    Option(AppOpenStyle.separateWindows.rawValue, "Separate"), Option(AppOpenStyle.tabs.rawValue, "Tabs"),
                ])
                .accessibilityIdentifier("setting-open-style")
            }
            ChoiceRow("New windows", icon: .windowAdd, selection: $newWindowPolicy, options: [
                Option(NewWindowPolicy.autoOpen.rawValue, "Open"), Option(NewWindowPolicy.badge.rawValue, "Show a badge"),
            ])
            .accessibilityIdentifier("setting-new-window")
            if !isPhone {
                ChoiceRow("⌘W", icon: .closeWindow, selection: $closeShortcut, options: [
                    Option(CloseShortcutPolicy.closeIPadWindow.rawValue, "Close window"),
                    Option(CloseShortcutPolicy.sendToMac.rawValue, "Send to Mac"),
                ])
                .accessibilityIdentifier("setting-close-shortcut")
            }
        }
    }
}

/// iPhone: the windows to switch to, and the way back to the apps. The content of a sheet.
@available(iOS 26, *)
struct WindowSwitcherSheet: View {
    let connection: AppModeConnection
    let computerID: UUID
    let current: WindowID?
    let phone: PhoneNavigation
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let items = WindowSwitcher.items(workspace: connection.workspace, current: current, bindings: connection.bindings, thisScene: nil)
        VStack(spacing: 16) {
            Panel {
                ActionRow("Apps", icon: .grid) { phone.showLauncher() }.accessibilityIdentifier("switcher-apps")
            }
            if !items.isEmpty {
                Panel { ForEach(items) { item in row(item) } }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("window-switcher")
    }

    private func row(_ item: WindowSwitcherItem) -> some View {
        HStack(spacing: 0) {
            ItemRow(item.title.isEmpty ? item.appName : item.title, detail: item.title.isEmpty ? nil : item.appName) {
                phone.show(item.id, in: connection, computerID: computerID)
            } leading: {
                switcherIcon(for: item)
            } trailing: {
                if item.isCurrent { IconView(.check, size: 20, isBold: true).foregroundStyle(Paint.accent.color) }
            }
            .accessibilityAddTraits(item.isCurrent ? .isSelected : [])
            .accessibilityIdentifier("switcher-window-\(item.id.rawValue)")
            // One touch never closes a window: it is chosen from a menu (a Mac window may hold unsaved work).
            MenuButton(items: [
                MenuItem("Close Mac window", icon: .closeWindow, isDanger: true, identifier: "switcher-close-\(item.id.rawValue)") { close(item) },
            ]) {
                IconView(.more, size: 20).foregroundStyle(Paint.ink.color).frame(width: Metrics.hit, height: Metrics.hit).contentShape(Rectangle())
            }
            .buttonStyle(PressableStyle())
            .padding(.trailing, 6)
            .accessibilityLabel("More for \(item.title.isEmpty ? item.appName : item.title)")
            .accessibilityIdentifier("switcher-more-\(item.id.rawValue)")
        }
    }

    /// The icon of the window's app, from the same cache as the launcher (a placeholder until it arrives).
    @ViewBuilder
    private func switcherIcon(for item: WindowSwitcherItem) -> some View {
        if let app = connection.workspace.app(bundleID: item.bundleID) {
            AppIconView(app: app, store: connection.icons, scale: displayScale, points: 36)
        } else {
            AppTile(nil, size: 36)
        }
    }

    /// Closes the Mac window (the app keeps running). When it is the one on screen, the iPhone goes back to the apps.
    private func close(_ item: WindowSwitcherItem) {
        Haptics.warning()
        connection.command(.close, on: item.id)
        if item.isCurrent { phone.showLauncher() }
    }
}

/// iPhone: App Mode in the single scene. Shows the launcher, or one Mac window with a button for the switcher.
@available(iOS 26, *)
struct PhoneAppModeView: View {
    let computerID: UUID
    @Environment(ConnectionsModel.self) private var computers
    @State private var phone = PhoneNavigation()

    var body: some View {
        Group {
            if let ref = phone.windowRef {
                RemoteWindowSceneView(role: .remoteWindow(computerID: computerID, windowRef: ref), computerID: computerID, windowRef: ref)
                    .id(ref)
            } else {
                LauncherView(computerID: computerID)
            }
        }
        .environment(phone)
        .fullScreenCover(item: Binding(get: { phone.desktopComputerID.map(IdentifiedID.init) }, set: { phone.desktopComputerID = $0?.id })) { item in
            RootView(model: computers, autoConnect: computers.saved.first { $0.id == item.id }) { phone.desktopComputerID = nil }
        }
    }

    struct IdentifiedID: Identifiable { let id: UUID }
}

/// iPhone: shows App Mode full screen over the list of computers.
struct PhoneAppModeCover: ViewModifier {
    @Binding var computer: SavedConnection?
    @Environment(LinkSessionRegistry.self) private var registry
    @Environment(ConnectionsModel.self) private var model

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.fullScreenCover(item: $computer) { computer in
                PhoneAppModeView(computerID: computer.id)
                    .environment(model)
                    .environment(registry)
                    .environment(\.leaveAppMode, { self.computer = nil })
            }
        } else {
            content
        }
    }
}

private struct LeaveAppModeKey: EnvironmentKey {
    static let defaultValue: (@MainActor () -> Void)? = nil
}

extension EnvironmentValues {
    /// Set on iPhone, where App Mode covers the list of computers: leaves App Mode.
    var leaveAppMode: (@MainActor () -> Void)? {
        get { self[LeaveAppModeKey.self] }
        set { self[LeaveAppModeKey.self] = newValue }
    }
}
