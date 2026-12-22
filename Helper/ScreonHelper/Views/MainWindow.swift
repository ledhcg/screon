import AppKit
import HaloDisplay
import HelperCore
import OpticalLink
import SwiftUI

/// The app's window: a sidebar with four pages.
struct MainWindow: View {
    @Bindable var model: HelperModel

    var body: some View {
        NavigationSplitView {
            List(selection: Binding(get: { model.section }, set: { if let next = $0 { model.section = next } })) {
                row(.overview, "Overview", "circle.hexagongrid.circle")
                row(.devices, "Devices", "ipad.and.iphone", count: model.devices.count)
                row(.permissions, "Permissions", "hand.raised", count: model.permissions.missingCount)
                row(.settings, "Settings", "gearshape")
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 185, max: 240)
        } detail: {
            Group {
                switch model.section {
                case .overview: OverviewPage(model: model)
                case .devices: DevicesPage(model: model)
                case .permissions: PermissionsPage(model: model)
                case .settings: SettingsPage(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { model.beginPairing() } label: { Label("Pair a Device", systemImage: "plus") }
                    .help("Pair a Device")
                    .keyboardShortcut("n")
            }
        }
        .frame(minWidth: 680, minHeight: 460)
        .background { pageShortcuts }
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

    private func row(_ section: MainSection, _ title: LocalizedStringKey, _ symbol: String, count: Int = 0) -> some View {
        // The tag goes last: with the badge outside it, the list no longer sees the tag and the row cannot be selected.
        Label(title, systemImage: symbol).badge(count).tag(section)
    }
}

// MARK: - Overview

private struct OverviewPage: View {
    let model: HelperModel

    var body: some View {
        Form {
            Section { hero }
            Section("This Mac") {
                StatusRow(
                    state: model.link.screenSharing == .on ? "On" : model.link.screenSharing == .off ? "Off" : nil,
                    level: model.link.screenSharing == .on ? .good : model.link.screenSharing == .off ? .warning : .idle,
                    title: "Screen Sharing",
                    detail: model.link.screenSharing == .off
                        ? "Turn it on to see and control the whole screen." : "Shows and controls the whole screen, through an encrypted tunnel."
                ) {
                    if model.link.screenSharing == .off { Button("Turn On…") { model.openSettings(.sharing) } }
                }
                StatusRow(
                    state: model.startError == nil && model.permissions.allGranted ? "Ready" : nil,
                    level: model.startError != nil ? .warning : model.permissions.allGranted ? .good : .warning,
                    title: "App Mode",
                    detail: model.startError != nil ? "Not running."
                        : model.permissions.allGranted ? "Opens single apps and windows on your device." : "Needs permissions before it can show windows."
                ) {
                    if model.startError != nil {
                        Button("Try Again") { Task { await model.restartService() } }
                    } else if !model.permissions.allGranted {
                        Button("Review…") { model.section = .permissions }
                    }
                }
                if !model.link.isListening, !model.link.isStarting {
                    StatusRow(level: .warning, title: "Pairing", detail: "Screon could not start listening on the local network.") {
                        Button("Try Again") { Task { await model.link.start() } }
                    }
                }
                ForEach(Array(model.blockingIssues.enumerated()), id: \.offset) { _, issue in
                    Label(issue.message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                if model.restartPending {
                    Label("Some changes apply after the device disconnects.", systemImage: "clock").foregroundStyle(.secondary)
                }
            }
            let connected = model.devices.filter(\.isConnected)
            if connected.isEmpty, !model.devices.isEmpty {
                Section {
                    LabeledContent("Paired devices: \(model.devices.count)") { Button("Manage…") { model.section = .devices } }
                }
            }
            if !connected.isEmpty {
                Section("Connected now") {
                    ForEach(connected) { DeviceRow(model: model, device: $0) }
                    if !model.status.sessions.isEmpty {
                        LabeledContent("Windows moved by App Mode") { Button("Restore Windows") { model.restoreWindows() } }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Overview")
    }

    private var hero: some View {
        HStack(spacing: 18) {
            HaloView(message: nil, transmitting: false, animated: false, resting: model.orbPalette ?? .glacierGold)
                .frame(width: 128, height: 128)
                .background(Style.night, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    StatusDot(level: model.summary.level)
                    Text(model.summary.text).font(.title3.weight(.semibold))
                }
                Text(model.devices.isEmpty
                    ? "Pair an iPhone or iPad by scanning an orb with Screon. It takes a few seconds."
                    : "Paired devices find this Mac by themselves on the same network.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Pair a Device…") { model.beginPairing() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
    }
}

private struct StatusRow<Actions: View>: View {
    /// The state in a word, for those who cannot tell it from the dot.
    var state: LocalizedStringKey?
    let level: StatusDot.Level
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            StatusDot(level: level).padding(.top, 5)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if let state { Text(state).foregroundStyle(.secondary) }
            actions
        }
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Devices

private struct DevicesPage: View {
    let model: HelperModel

    var body: some View {
        if model.devices.isEmpty {
            ContentUnavailableView {
                Label("No paired devices", systemImage: "ipad.and.iphone")
            } description: {
                Text("Open Screon on your iPhone or iPad and scan the orb this Mac shows.")
            } actions: {
                Button("Pair a Device…") { model.beginPairing() }.buttonStyle(.borderedProminent)
            }
            .navigationTitle("Devices")
        } else {
            Form {
                Section {
                    ForEach(model.devices) { DeviceRow(model: model, device: $0) }
                } footer: {
                    Text("Removing a device ends its session at once. It has to scan a new orb to come back.")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Devices")
        }
    }
}

private struct DeviceRow: View {
    let model: HelperModel
    let device: DeviceEntry
    @State private var editing = false
    @State private var draft = ""
    @State private var confirming = false
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: device.symbol)
                .font(.title3)
                .foregroundStyle(device.isConnected ? .green : .secondary)
                .frame(width: 26)
                .accessibilityHidden(true)
            if editing {
                TextField("Name", text: $draft)
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .onAppear { focused = true } // not from the menu action: the field does not exist yet there
                    .onSubmit(commit)
                    .onExitCommand { editing = false }
                Button("Cancel") { editing = false }
                Button("Save", action: commit)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    Text(device.displayName).lineLimit(1)
                    Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if device.isConnected { Button("Disconnect") { model.disconnect(device) } }
                Menu { actions } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Options for \(device.displayName)")
            }
        }
        .contentShape(Rectangle())
        .contextMenu { actions }
        .confirmationDialog("Remove “\(device.displayName)”?", isPresented: $confirming) {
            Button("Remove", role: .destructive) { model.remove(device) }
        } message: {
            Text("Its session ends at once. It has to scan a new orb before it can reach this Mac again.")
        }
    }

    @ViewBuilder private var actions: some View {
        Button("Rename…") {
            draft = device.name
            editing = true
        }
        Button("Remove…", role: .destructive) { confirming = true }
    }

    private var detail: String {
        let kinds = [
            device.tunnel == nil ? nil : String(localized: "Screen Sharing"), device.appMode == nil ? nil : String(localized: "App Mode"),
        ].compactMap { $0 }.joined(separator: " + ")
        let state = device.isConnected
            ? String(localized: "Connected") : String(localized: "Paired \(device.addedAt.formatted(date: .abbreviated, time: .omitted))")
        return "\(kinds) · \(state)"
    }

    private func commit() {
        model.rename(device, to: draft)
        editing = false
    }
}

// MARK: - Permissions

/// Live checklist of what App Mode needs from macOS. The model checks again every two seconds while this is on screen, so a row turns
/// green by itself when the person flips the switch in System Settings.
private struct PermissionsPage: View {
    let model: HelperModel

    var body: some View {
        Form {
            Section {
                row(
                    .accessibility, "Accessibility", "Finds windows and moves the pointer and keys you send from your device.", pane: .accessibility)
                row(
                    .postEvents, "Control input", "Posts mouse and keyboard events. Usually granted together with Accessibility.",
                    pane: .accessibility)
                row(
                    .screenRecording, "Screen Recording",
                    "Captures the windows you open. If they stay black after you allow it, also check Remote Desktop in the same list.",
                    pane: .screenRecording)
            } header: {
                Text("App Mode")
            } footer: {
                Text("Screen Sharing through Screon needs none of these.").foregroundStyle(.secondary)
            }
            Section {
                StatusRow(
                    level: .idle, title: "Local Network",
                    detail: "macOS gives apps no way to check this one. If your device cannot find this Mac, make sure Screon is allowed here."
                ) { Button("Open Settings") { model.openSettings(.localNetwork) } }
            }
            if !model.permissions.allGranted {
                Section {
                    LabeledContent("Some permissions only take effect after a restart.") {
                        Button("Restart Screon") { model.relaunch() }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Permissions")
    }

    private func row(
        _ kind: PermissionKind, _ title: LocalizedStringKey, _ detail: LocalizedStringKey, pane: HelperModel.SettingsPane
    ) -> some View {
        let granted = model.permissions.isGranted(kind)
        return StatusRow(level: granted ? .good : .warning, title: title, detail: detail) {
            if granted {
                Text("Allowed").foregroundStyle(.secondary)
            } else {
                Button("Settings") { model.openSettings(pane) }
                Button("Allow…") { model.request(kind) }.buttonStyle(.borderedProminent)
            }
        }
    }
}

// MARK: - Settings

private struct SettingsPage: View {
    @Bindable var model: HelperModel

    var body: some View {
        Form {
            Section("General") {
                Toggle("Open at login", isOn: Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) }))
                if model.loginItemStatus == .requiresApproval {
                    LabeledContent("Approve Screon in Login Items.") {
                        Button("Open Settings") { model.openLoginItemsSettings() }
                    }
                } else if model.loginItemError {
                    LabeledContent {
                        Button("Open Settings") { model.openLoginItemsSettings() }
                    } label: {
                        Label("Could not change the login item.", systemImage: "exclamationmark.triangle.fill")
                    }
                }
            }
            Section("Orb") {
                Picker("Colour", selection: $model.orbPalette) {
                    Text(OrbPalette?.none.title).tag(OrbPalette?.none)
                    Divider()
                    ForEach(OrbPalette.allCases, id: \.self) { Text(Optional($0).title).tag(Optional($0)) }
                }
            }
            Section {
                Toggle("Ask before each session", isOn: $model.askBeforeEachSession)
                Toggle(isOn: $model.useVirtualStage) {
                    Text("Use a virtual display for windows")
                    Text("Windows move off this Mac's screen while a device shows them.")
                }
                Toggle("Stream app audio", isOn: $model.audioEnabled)
            } header: {
                Text("App Mode")
            } footer: {
                if model.restartPending { Text("Some changes apply after the device disconnects.").foregroundStyle(.secondary) }
            }
            Section("Updates") {
                Toggle("Check for updates automatically", isOn: $model.checkUpdatesAutomatically)
                LabeledContent {
                    Button("Check Now") { Task { await model.checkForUpdates() } }.disabled(model.update == .checking)
                } label: {
                    Text("Version \(model.versionString)")
                    updateState
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
    }

    @ViewBuilder private var updateState: some View {
        switch model.update {
        case .idle: EmptyView()
        case .checking: Text("Checking for updates…")
        case .upToDate: Text("Screon is up to date.")
        case .available(let version, let url): Link("Version \(version) is available", destination: url)
        case .needsNewerMacOS(let version): Text("Version \(version) needs a newer macOS.")
        case .notConfigured: Text("Update checks are not set up in this build.")
        case .failed: Text("Could not check for updates.")
        }
    }
}
