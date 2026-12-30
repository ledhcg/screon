import AppKit
import DesignKit
import HaloDisplay
import HelperCore
import OpticalLink
import SwiftUI

/// The app's window: a sidebar with four pages.
struct MainWindow: View {
    @Bindable var model: HelperModel
    @AppStorage(ThemeChoice.key) private var theme = ThemeChoice.system
    /// The colours of the resting orb: new ones each time the window opens.
    @State private var resting = OrbPalette.allCases.randomElement() ?? .glacierGold
    /// Permissions asked for since the window opened. macOS shows its question only once, so the next step is System Settings.
    @State private var asked: Set<PermissionKind> = []
    @State private var removing: DeviceEntry?
    @State private var isRemoving = false
    @State private var renaming: DeviceEntry?
    @State private var isRenaming = false

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Rectangle().fill(Paint.rim.color).frame(width: 1).ignoresSafeArea()
            page.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 680, minHeight: 460)
        .background { Paint.canvas.color.ignoresSafeArea() }
        .background { pageShortcuts.disabled(isRemoving || isRenaming) }
        .panel(isPresented: $isRenaming, title: Text("Rename")) {
            if let device = renaming {
                RenameForm(name: device.name) { name in
                    model.rename(device, to: name)
                    isRenaming = false
                }
                .id(device.id)
            }
        }
        .dialog(
            isPresented: $isRemoving, icon: .trash, paint: .danger, title: Text("Remove “\(removing?.displayName ?? "")”?"),
            message: Text("Its session ends at once. It has to scan a new orb before it can reach this Mac again."),
            actions: [
                DialogAction("Remove", .danger) { if let removing { model.remove(removing) } },
                DialogAction("Cancel", .quiet),
            ]
        )
        .hostsOverlays()
        .themed(theme)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 9) {
                IconView(.orb, size: 24).foregroundStyle(Paint.accent.color)
                Text("Screon").type(.title)
            }
            .padding(.horizontal, 8)
            .accessibilityElement(children: .combine)
            Sidebar($model.section, [
                SidebarItem(.overview, "Overview", icon: .computer),
                SidebarItem(.devices, "Devices", icon: .devices, count: model.devices.count),
                SidebarItem(.permissions, "Permissions", icon: .shield, count: model.permissions.missingCount, countPaint: .warning),
                SidebarItem(.settings, "Settings", icon: .settings),
            ])
            Spacer(minLength: 0)
            Button { model.beginPairing() } label: {
                HStack(spacing: 7) {
                    IconView(.scan, size: 17)
                    Text("Pair a device").lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .buttonStyle(ActionStyle(isWide: true))
            .keyboardShortcut("n")
        }
        .padding(.horizontal, 12)
        .padding(.top, 14)
        .padding(.bottom, 14)
        .frame(width: 196)
        .background { Paint.surface.color.ignoresSafeArea() }
    }

    @ViewBuilder private var page: some View {
        switch model.section {
        case .overview: OverviewPage(model: model, resting: resting)
        case .devices: DevicesPage(model: model, rename: rename, remove: remove)
        case .permissions: PermissionsPage(model: model, asked: $asked)
        case .settings: SettingsPage(model: model, theme: $theme)
        }
    }

    private func rename(_ device: DeviceEntry) {
        renaming = device
        isRenaming = true
    }

    private func remove(_ device: DeviceEntry) {
        removing = device
        isRemoving = true
    }

    /// ⌘1 to ⌘4 open the pages, in sidebar order.
    private var pageShortcuts: some View {
        ForEach(Array(MainSection.allCases.enumerated()), id: \.element) { index, section in
            Button("") { model.section = section }
                .keyboardShortcut(KeyEquivalent(Character(String(index + 1))), modifiers: .command)
        }
        .opacity(0)
        .accessibilityHidden(true)
    }
}

/// A title and what is under it, at a width that can be read.
private struct Page<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                ScreenHeader(Text(title)) { EmptyView() }
                content
            }
            .frame(maxWidth: 640)
            .padding(.horizontal, 28)
            .padding(.top, 12)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

/// Something that is wrong or waiting, in words, with at most one thing to do about it.
private struct NoteRow<Action: View>: View {
    let text: Text
    let icon: Icon
    var paint = Paint.warning
    @ViewBuilder let action: Action

    var body: some View {
        HStack(spacing: 12) {
            IconView(icon, size: 18).foregroundStyle(paint.color).frame(minWidth: 20)
            text.type(.body).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            action
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(minHeight: Metrics.row)
    }
}

// MARK: - Overview

private struct OverviewPage: View {
    let model: HelperModel
    let resting: OrbPalette

    var body: some View {
        let connected = model.devices.filter(\.isConnected)
        Page(title: "Overview") {
            hero(connected).arrives(0)
            Panel("This Mac") {
                screenSharing
                appMode
                if !model.link.isListening, !model.link.isStarting {
                    NoteRow(text: Text("Screon could not start listening on the local network."), icon: .alert) {
                        Button("Try again") { Task { await model.link.start() } }.buttonStyle(ActionStyle(.quiet))
                    }
                }
                ForEach(Array(model.blockingIssues.enumerated()), id: \.offset) { _, issue in
                    NoteRow(text: Text(issue.message), icon: .alert) { EmptyView() }
                }
                if model.restartPending { RestartPendingRow() }
            }
            .arrives(1)
            if !connected.isEmpty {
                Panel("Connected now") {
                    ForEach(connected) { device in
                        Row(Text(device.displayName), icon: device.icon, detail: Text(device.kinds)) {
                            if device.isSpeaking { Status(Text("Microphone on"), .success) }
                            Button("Disconnect") { model.disconnect(device) }.buttonStyle(ActionStyle(.quiet))
                        }
                    }
                    if !model.status.sessions.isEmpty {
                        Row("Windows moved by App Mode", icon: .windows) {
                            Button("Restore") { model.restoreWindows() }.buttonStyle(ActionStyle(.quiet))
                        }
                    }
                }
                .arrives(2)
            }
        }
    }

    private func hero(_ connected: [DeviceEntry]) -> some View {
        HStack(spacing: 18) {
            HaloView(message: nil, transmitting: false, animated: false, resting: resting)
                .frame(width: 128, height: 128)
                .background(Paint.night.color, in: .rounded(22))
                .clipShape(.rounded(22))
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 9) {
                    LiveDot(model.summary.paint)
                    Text(model.summary.text).type(.title).fixedSize(horizontal: false, vertical: true)
                }
                if connected.isEmpty {
                    Text(model.devices.isEmpty ? "No device is paired yet." : "No device is connected.").type(.body, .inkSoft)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
        }
        .padding(16)
        .card()
    }

    private var screenSharing: some View {
        Row("Screen Sharing", icon: .screen) {
            switch model.link.screenSharing {
            case .on: Status(Text("On"), .success)
            case .off:
                Status(Text("Off"), .warning)
                Button("Turn on") { model.openSettings(.sharing) }.buttonStyle(ActionStyle(.quiet))
            case .unknown: EmptyView()
            }
        }
    }

    private var appMode: some View {
        Row("App Mode", icon: .windows) {
            if model.startError != nil {
                Status(Text("Not running"), .warning)
                Button("Try again") { Task { await model.restartService() } }.buttonStyle(ActionStyle(.quiet))
            } else if !model.permissions.allGranted {
                Status(Text("Needs permissions"), .warning)
                Button("Review") { model.section = .permissions }.buttonStyle(ActionStyle(.quiet))
            } else {
                Status(Text("Ready"), .success)
            }
        }
    }
}

private struct RestartPendingRow: View {
    var body: some View {
        NoteRow(text: Text("Some changes apply after the device disconnects."), icon: .clock, paint: .inkSoft) { EmptyView() }
    }
}

// MARK: - Devices

private struct DevicesPage: View {
    let model: HelperModel
    let rename: (DeviceEntry) -> Void
    let remove: (DeviceEntry) -> Void

    var body: some View {
        if model.devices.isEmpty {
            EmptyState("No paired devices", icon: .devices) {
                Button("Pair a device") { model.beginPairing() }.buttonStyle(ActionStyle(.quiet))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Page(title: "Devices") {
                VStack(spacing: 10) {
                    ForEach(Array(model.devices.enumerated()), id: \.element.id) { index, device in
                        DeviceCard(device: device, disconnect: { model.disconnect(device) }, rename: { rename(device) }, remove: { remove(device) })
                            .arrives(index)
                    }
                }
            }
        }
    }
}

private struct DeviceCard: View {
    let device: DeviceEntry
    let disconnect: @MainActor () -> Void
    let rename: @MainActor () -> Void
    let remove: @MainActor () -> Void
    @Environment(\.appearsActive) private var isActive

    var body: some View {
        HStack(spacing: 14) {
            IconTile(device.icon, size: 44, paint: device.isConnected ? .accent : .inkSoft)
            VStack(alignment: .leading, spacing: 3) {
                Text(device.displayName).type(.heading).lineLimit(1)
                Status(Text(state), device.isConnected ? .success : .inkFaint, isLive: device.isConnected && isActive)
                Text(device.kinds).type(.caption, .inkSoft).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            if device.isConnected { Button("Disconnect", action: disconnect).buttonStyle(ActionStyle(.quiet)) }
            MenuButton(items: [
                MenuItem("Rename", icon: .edit, action: rename),
                MenuItem("Remove", icon: .trash, isDanger: true, action: remove),
            ]) { IconView(.more, size: 18) }
                .buttonStyle(RoundStyle(size: 32))
                .help("More")
                .accessibilityLabel("Options for \(device.displayName)")
        }
        .padding(14)
        .card()
    }

    private var state: String {
        device.isConnected
            ? String(localized: "Connected") : String(localized: "Paired \(device.addedAt.formatted(date: .abbreviated, time: .omitted))")
    }
}

private struct RenameForm: View {
    @State var name: String
    let save: (String) -> Void
    @FocusState private var isFocused: Bool

    private var isEmpty: Bool { name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 16) {
            Field("Name", text: $name)
                .focused($isFocused)
                .onSubmit { if !isEmpty { save(name) } }
            Button("Save") { save(name) }
                .buttonStyle(ActionStyle(isWide: true))
                .disabled(isEmpty)
        }
        .onAppear { isFocused = true }
    }
}

// MARK: - Permissions

/// What App Mode needs from macOS. The model checks again every two seconds while this is on screen, so a card changes by itself when
/// the person flips the switch in System Settings.
private struct PermissionsPage: View {
    let model: HelperModel
    @Binding var asked: Set<PermissionKind>

    var body: some View {
        Page(title: "Permissions") {
            VStack(spacing: 10) {
                card(.accessibility, "Accessibility", "Lets your devices move and use the windows of this Mac.", icon: .windows, pane: .accessibility)
                    .arrives(0)
                card(.postEvents, "Control input", "Lets your devices use the pointer and the keyboard.", icon: .pointer, pane: .accessibility)
                    .arrives(1)
                card(.screenRecording, "Screen Recording", "Lets your devices see the windows of this Mac.", icon: .screen, pane: .screenRecording)
                    .arrives(2)
                PermissionCard(
                    title: "Local Network", detail: "Lets your devices find this Mac.", icon: .network, state: "Cannot be checked here", paint: .inkFaint
                ) {
                    Button("Open Settings") { model.openSettings(.localNetwork) }.buttonStyle(ActionStyle(.quiet))
                }
                .arrives(3)
            }
            Panel("Microphone") { MicrophoneRows(microphone: model.link.microphone) }.arrives(4)
            if !model.permissions.allGranted {
                Panel {
                    NoteRow(text: Text("Some permissions only take effect after a restart."), icon: .refresh, paint: .inkSoft) {
                        Button("Restart Screon") { model.relaunch() }.buttonStyle(ActionStyle(.quiet))
                    }
                }
                .arrives(5)
            }
        }
    }

    private func card(
        _ kind: PermissionKind, _ title: LocalizedStringKey, _ detail: LocalizedStringKey, icon: Icon, pane: HelperModel.SettingsPane
    ) -> some View {
        let isGranted = model.permissions.isGranted(kind)
        return PermissionCard(title: title, detail: detail, icon: icon, state: isGranted ? "Allowed" : "Not allowed", paint: isGranted ? .success : .warning) {
            if !isGranted {
                if asked.contains(kind) {
                    Button("Open Settings") { model.openSettings(pane) }.buttonStyle(ActionStyle(.quiet))
                } else {
                    Button("Allow") {
                        asked.insert(kind)
                        model.request(kind)
                    }
                    .buttonStyle(ActionStyle(.quiet))
                }
            }
        }
    }
}

/// The virtual microphone devices speak into. Installing it is the only thing here that needs an administrator.
private struct MicrophoneRows: View {
    let microphone: Microphone

    var body: some View {
        Row("Virtual microphone", icon: .microphone) {
            if microphone.isWorking {
                Spinner(size: 16).foregroundStyle(Paint.inkSoft.color)
            } else {
                switch microphone.driver {
                case .missing:
                    if microphone.canInstall { Button("Install") { run(microphone.install) }.buttonStyle(ActionStyle(.quiet)) }
                case .outdated:
                    Status(Text("Update available"), .warning)
                    if microphone.canInstall { Button("Update") { run(microphone.install) }.buttonStyle(ActionStyle(.quiet)) }
                case .installed:
                    Status(Text("Installed"), .success)
                    Button("Remove") { run(microphone.remove) }.buttonStyle(ActionStyle(.quiet))
                }
            }
        }
        if microphone.driver != .installed {
            if microphone.canInstall {
                NoteRow(text: Text("Sound on this Mac stops for a moment."), icon: .alert) { EmptyView() }
            } else {
                NoteRow(text: Text("This copy of Screon is not signed, so it cannot install the microphone."), icon: .alert) { EmptyView() }
            }
        }
        if microphone.hasFailed { NoteRow(text: Text("The microphone could not be changed. Try again."), icon: .alert, paint: .danger) { EmptyView() } }
    }

    private func run(_ action: @escaping @MainActor () async -> Void) { Task { await action() } }
}

private struct PermissionCard<Action: View>: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let icon: Icon
    let state: LocalizedStringKey
    let paint: Paint
    @ViewBuilder let action: Action

    var body: some View {
        HStack(spacing: 14) {
            IconTile(icon)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).type(.heading)
                Text(detail).type(.caption, .inkSoft).fixedSize(horizontal: false, vertical: true)
                Status(Text(state), paint)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            action
        }
        .padding(14)
        .card()
    }
}

// MARK: - Settings

private struct SettingsPage: View {
    @Bindable var model: HelperModel
    @Binding var theme: ThemeChoice

    var body: some View {
        Page(title: "Settings") {
            Panel("General") {
                SwitchRow("Open at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                if model.loginItemStatus == .requiresApproval {
                    loginNote("Approve Screon in Login Items.")
                } else if model.loginItemError {
                    loginNote("Could not change the login item.")
                }
                Row("Appearance") {
                    Segments($theme, [Option(.system, "System"), Option(.light, "Light"), Option(.dark, "Dark")]).frame(width: 240)
                }
            }
            .arrives(0)
            Panel("App Mode") {
                SwitchRow("Ask before each session", isOn: $model.askBeforeEachSession)
                SwitchRow("Use a virtual display for windows", isOn: $model.useVirtualStage)
                SwitchRow("Stream app audio", isOn: $model.audioEnabled)
                if model.restartPending { RestartPendingRow() }
            }
            .arrives(1)
            Panel("Updates") {
                SwitchRow("Check for updates automatically", isOn: $model.checkUpdatesAutomatically)
                Row("Version \(model.versionString)", detail: updateState) { updateAction }
            }
            .arrives(2)
        }
    }

    private func loginNote(_ text: LocalizedStringKey) -> some View {
        NoteRow(text: Text(text), icon: .alert) {
            Button("Open Settings") { model.openLoginItemsSettings() }.buttonStyle(ActionStyle(.quiet))
        }
    }

    @ViewBuilder private var updateAction: some View {
        if case .available(_, let url) = model.update {
            Button("Download") { NSWorkspace.shared.open(url) }.buttonStyle(ActionStyle())
        } else {
            if model.update == .checking { Spinner(size: 16).foregroundStyle(Paint.inkSoft.color) }
            Button("Check now") { Task { await model.checkForUpdates() } }
                .buttonStyle(ActionStyle(.quiet))
                .disabled(model.update == .checking)
        }
    }

    private var updateState: Text? {
        switch model.update {
        case .idle: nil
        case .checking: Text("Checking for updates…")
        case .upToDate: Text("Screon is up to date.")
        case .available(let version, _): Text("Version \(version) is available")
        case .needsNewerMacOS(let version): Text("Version \(version) needs a newer macOS.")
        case .notConfigured: Text("Update checks are not set up in this build.")
        case .failed: Text("Could not check for updates.")
        }
    }
}
