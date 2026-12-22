import ConnectionKit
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
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var connection: AppModeConnection?
    @State private var query = ""
    @State private var showsSettings = false

    private var opener: AppModeOpener {
        AppModeOpener(computerID: computerID, openWindow: openWindow, showHere: phone.map { phone in
            { window in if let connection { phone.show(window, in: connection, computerID: computerID) } }
        })
    }

    var body: some View {
        NavigationStack {
            Group {
                if let connection {
                    content(connection)
                } else {
                    ProgressView()
                }
            }
            .navigationTitle(connection?.macName ?? String(localized: "App Mode"))
            .toolbar {
                if let leave = leaveAppMode {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Computers", systemImage: "chevron.backward") { leave() }
                            .accessibilityIdentifier("launcher-leave")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Settings", systemImage: "gearshape") { showsSettings = true }
                        .accessibilityIdentifier("launcher-settings")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Show on full desktop", systemImage: "display") { showDesktop() }
                        .accessibilityIdentifier("launcher-desktop")
                }
            }
        }
        .accessibilityIdentifier("launcher")
        .sheet(isPresented: $showsSettings) { AppModePreferencesView().presentationSizing(.form) }
        .onAppear {
            if connection == nil { connection = registry.acquireConnection(computerID: computerID) }
        }
        .onDisappear {
            guard connection != nil else { return }
            connection = nil
            registry.release(computerID: computerID)
        }
    }

    @ViewBuilder
    private func content(_ connection: AppModeConnection) -> some View {
        let status = RemoteWindowStatus.present(
            connection: connection.phase, binding: nil, workspace: connection.workspace, helper: connection.helper, hasFrame: false
        )
        if connection.phase != .connected, let overlay = status.overlay {
            VStack(spacing: 12) {
                // A spinner only while something is under way: a failure that needs the user (pair again, turn Tailscale on,
                // update an app) must not look like it is still loading.
                if case .failed = connection.phase {
                    Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }
                Text(overlay.title).font(.headline).multilineTextAlignment(.center)
                if let message = overlay.message { Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center) }
                if overlay.actions.contains(.retry) || connection.phase == .connecting || Self.isReconnecting(connection.phase) {
                    Button("Try again") { connection.retry() }
                }
            }
            .padding()
            .accessibilityIdentifier("launcher-status")
        } else {
            list(connection)
        }
    }

    private static func isReconnecting(_ phase: ConnectionPhase) -> Bool {
        if case .reconnecting = phase { return true }
        return false
    }

    private func list(_ connection: AppModeConnection) -> some View {
        let listing = LauncherListing.build(
            directory: connection.directory, workspace: connection.workspace, badges: connection.newWindows.badges, query: query)
        let permissionHints = RemoteWindowOverlay.permissionHints(connection.helper)
        return Group {
            // A wide window (iPad) shows the apps as a grid of icons, a narrow one (iPhone, a small Stage Manager window) as a list.
            if sizeClass == .regular {
                grid(listing, permissionHints: permissionHints, connection: connection)
            } else {
                List {
                    if !permissionHints.isEmpty { Section { permissionBanner(permissionHints) } }
                    ForEach(listing.sections, id: \.section) { section in
                        Section(section.section.title) {
                            ForEach(section.entries) { entry in
                                row(entry, connection: connection)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: Text("Search apps"))
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .overlay {
            if listing.isEmpty {
                if query.isEmpty {
                    ContentUnavailableView("No apps", systemImage: "square.grid.2x2", description: Text("Open an app on the Mac to see it here."))
                } else {
                    ContentUnavailableView.search(text: query)
                }
            }
        }
        .task(id: connection.phase) {
            guard connection.phase == .connected else { return }
            connection.requestApps(.recent)
            connection.requestApps(.installed)
        }
        .onChange(of: connection.newWindows.toOpen) { _, _ in opener.openNewWindows(of: connection) }
        .accessibilityIdentifier("launcher-list")
    }

    /// Without these permissions the Mac's windows can be neither listed nor streamed; say so instead of showing "0 windows".
    private func permissionBanner(_ hints: [String]) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 4) {
                Text("Screon Helper needs permission on the Mac").font(.headline)
                ForEach(hints, id: \.self) { Text($0).font(.subheadline).foregroundStyle(.secondary) }
            }
        } icon: {
            Image(systemName: "hand.raised.fill").foregroundStyle(.orange)
        }
        .accessibilityIdentifier("launcher-permissions")
    }

    private func grid(_ listing: LauncherListing, permissionHints: [String], connection: AppModeConnection) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                if !permissionHints.isEmpty {
                    permissionBanner(permissionHints)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
                }
                ForEach(listing.sections, id: \.section) { section in
                    VStack(alignment: .leading, spacing: 12) {
                        Text(section.section.title).font(.title3.weight(.semibold))
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 120, maximum: 160), spacing: 12)], spacing: 12) {
                            ForEach(section.entries) { entry in tile(entry, connection: connection) }
                        }
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: 1100)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemGroupedBackground))
    }

    private func tile(_ entry: LauncherEntry, connection: AppModeConnection) -> some View {
        Button {
            opener.open(app: entry.app.bundleID, in: connection)
        } label: {
            VStack(spacing: 8) {
                AppIconView(app: entry.app, store: connection.icons, scale: displayScale, points: 64)
                    .overlay(alignment: .topTrailing) {
                        if entry.badge > 0 {
                            Text("\(entry.badge)")
                                .font(.caption2.bold())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Theme.accent, in: Capsule())
                                .offset(x: 8, y: -6)
                                .accessibilityLabel(Text("\(entry.badge) new windows"))
                        }
                    }
                Text(entry.app.name).font(.subheadline).lineLimit(1).foregroundStyle(.primary)
                Text(entry.isRunning ? windowCountText(entry.windowCount) : " ")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 14)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: Theme.Radius.card, style: .continuous))
        }
        .buttonStyle(HapticPlainStyle())
        .accessibilityIdentifier("app-row-\(entry.app.bundleID)")
        .contextMenu { appMenu(entry, connection: connection) }
    }

    @ViewBuilder
    private func appMenu(_ entry: LauncherEntry, connection: AppModeConnection) -> some View {
        Button("Open", systemImage: "macwindow") { opener.open(app: entry.app.bundleID, in: connection) }
        if entry.isRunning {
            Button("Quit", systemImage: "power", role: .destructive) { connection.quitApp(bundleID: entry.app.bundleID) }
        } else {
            Button("Launch", systemImage: "play") { opener.open(app: entry.app.bundleID, in: connection) }
        }
    }

    private func row(_ entry: LauncherEntry, connection: AppModeConnection) -> some View {
        Button {
            opener.open(app: entry.app.bundleID, in: connection)
        } label: {
            HStack(spacing: 12) {
                AppIconView(app: entry.app, store: connection.icons, scale: displayScale)
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.app.name).font(.body)
                    if entry.isRunning {
                        Text(windowCountText(entry.windowCount)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if entry.badge > 0 {
                    Text("\(entry.badge)")
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Color.accentColor, in: Capsule())
                        .accessibilityLabel(Text("\(entry.badge) new windows"))
                }
            }
        }
        .accessibilityIdentifier("app-row-\(entry.app.bundleID)")
        .contextMenu { appMenu(entry, connection: connection) }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if entry.isRunning {
                Button(role: .destructive) { connection.quitApp(bundleID: entry.app.bundleID) } label: { Label("Quit", systemImage: "power") }
            }
        }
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
        Group {
            if let image = store.image(for: app, points: points, scale: scale) {
                Image(uiImage: image).resizable().interpolation(.high)
            } else {
                RoundedRectangle(cornerRadius: points * Theme.Radius.tileRatio, style: .continuous).fill(.quaternary)
            }
        }
        .frame(width: points, height: points)
        .clipShape(RoundedRectangle(cornerRadius: points * Theme.Radius.tileRatio, style: .continuous))
        .accessibilityHidden(true)
    }
}

/// Settings of App Mode: how windows open, what new windows do, and what ⌘W does.
@available(iOS 26, *)
struct AppModePreferencesView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(AppModePreferences.openStyleKey) private var openStyle = AppOpenStyle.separateWindows.rawValue
    @AppStorage(AppModePreferences.newWindowPolicyKey) private var newWindowPolicy = NewWindowPolicy.autoOpen.rawValue
    @AppStorage(AppModePreferences.closeShortcutKey) private var closeShortcut = CloseShortcutPolicy.closeIPadWindow.rawValue

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Opening an app shows its windows as", selection: $openStyle) {
                        ForEach(AppOpenStyle.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                    }
                    .accessibilityIdentifier("setting-open-style")
                }
                Section("New windows on the Mac") {
                    Picker("A new window", selection: $newWindowPolicy) {
                        ForEach(NewWindowPolicy.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                    }
                    .accessibilityIdentifier("setting-new-window")
                }
                Section {
                    Picker("⌘W", selection: $closeShortcut) {
                        ForEach(CloseShortcutPolicy.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                    }
                    .accessibilityIdentifier("setting-close-shortcut")
                } footer: {
                    Text("Other shortcuts of the Mac app are sent to the Mac. ⌘H, ⌘Space and ⌘Tab stay with the iPad.")
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

/// iPhone: the list of windows to switch to, and the way back to the apps.
@available(iOS 26, *)
struct WindowSwitcherSheet: View {
    let connection: AppModeConnection
    let computerID: UUID
    let current: WindowID?
    let phone: PhoneNavigation
    @Environment(\.dismiss) private var dismiss
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let items = WindowSwitcher.items(workspace: connection.workspace, current: current, bindings: connection.bindings, thisScene: nil)
        NavigationStack {
            List {
                Section {
                    Button { phone.showLauncher() } label: { Label("Apps", systemImage: "square.grid.2x2") }
                        .foregroundStyle(Theme.onChrome)
                        .accessibilityIdentifier("switcher-apps")
                }
                Section("Windows") {
                    ForEach(items) { item in
                        Button {
                            phone.show(item.id, in: connection, computerID: computerID)
                        } label: {
                            HStack(spacing: 12) {
                                switcherIcon(for: item)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.title.isEmpty ? item.appName : item.title).foregroundStyle(Theme.onChrome).lineLimit(1)
                                    if !item.title.isEmpty {
                                        Text(item.appName).font(.caption).foregroundStyle(Theme.onChromeSecondary).lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 8)
                                if item.isCurrent { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                            }
                            .contentShape(Rectangle())
                        }
                        // A swipe never closes on its own: the button has to be tapped (a Mac window may hold unsaved work).
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button(role: .destructive) { close(item) } label: { Label("Close", systemImage: "xmark") }
                                .accessibilityIdentifier("switcher-close-\(item.id.rawValue)")
                        }
                        .accessibilityIdentifier("switcher-window-\(item.id.rawValue)")
                    }
                }
            }
            .chromeList()
            .navigationTitle("Windows")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .chromeSheet()
        .presentationDetents([.medium, .large])
        .accessibilityIdentifier("window-switcher")
    }

    /// The icon of the window's app, from the same cache as the launcher (a placeholder until it arrives).
    @ViewBuilder
    private func switcherIcon(for item: WindowSwitcherItem) -> some View {
        if let app = connection.workspace.app(bundleID: item.bundleID) {
            AppIconView(app: app, store: connection.icons, scale: displayScale, points: 36)
        } else {
            RoundedRectangle(cornerRadius: 36 * Theme.Radius.tileRatio, style: .continuous).fill(.quaternary).frame(width: 36, height: 36)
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
