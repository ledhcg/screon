import ConnectionKit
import DesignKit
import SessionKit
import SwiftUI

/// How a computer is, in words.
enum ComputerStatus {
    case available, notSeen, noTailscale

    var title: LocalizedStringKey {
        switch self {
        case .available: "Available"
        case .notSeen: "Not seen"
        case .noTailscale: "Tailscale is off"
        }
    }

    var spoken: String {
        switch self {
        case .available: String(localized: "available")
        case .notSeen: String(localized: "not seen")
        case .noTailscale: String(localized: "Tailscale is off")
        }
    }

    var paint: Paint { self == .available ? .success : .inkFaint }
}

/// Single windows of the Mac: open them, or set this up first.
struct AppModeAction {
    let isSetUp: Bool
    let run: () -> Void
}

private extension ComputerRow {
    var place: Text {
        network == .tailscale ? Text(verbatim: "\(subtitle) · Tailscale") : Text(verbatim: subtitle)
    }
}

/// A computer on a phone. The card connects; the two buttons say which way.
struct ComputerCard: View {
    let row: ComputerRow
    let status: ComputerStatus
    let label: String
    let appMode: AppModeAction?
    let menu: [MenuItem]
    let isEnabled: Bool
    let onOpen: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 4) {
                Button(action: onOpen) {
                    HStack(spacing: 12) {
                        ComputerTile(size: 44, isOnline: status == .available)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: row.name).type(.heading).lineLimit(2)
                            Status(Text(status.title), status.paint)
                            row.place.type(.caption, .inkSoft).lineLimit(1).truncationMode(.middle)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .buttonStyle(PressableStyle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label)
                .accessibilityAddTraits(.isButton)
                .accessibilityIdentifier("computer.\(row.name)")
                if !menu.isEmpty {
                    MenuButton(items: menu) { IconView(.more).foregroundStyle(.paint(.ink)).frame(width: Metrics.hit, height: Metrics.hit) }
                        .buttonStyle(PressableStyle())
                        .accessibilityLabel(String(localized: "More for \(row.name)"))
                        .accessibilityIdentifier("more.\(row.name)")
                }
            }
            ComputerActions(row: row, appMode: appMode, isMain: false, onOpen: onOpen)
        }
        .padding(16)
        .card()
        .disabled(!isEnabled)
    }
}

/// The two ways to use a computer.
struct ComputerActions: View {
    let row: ComputerRow
    let appMode: AppModeAction?
    /// On the page of one computer the first way is the primary button.
    let isMain: Bool
    let onOpen: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { buttons }
            VStack(spacing: 8) { buttons }
        }
    }

    @ViewBuilder private var buttons: some View {
        Button(action: onOpen) { label("Screen", .screen) }
            .buttonStyle(ActionStyle(isMain ? .primary : .quiet, isWide: true))
            .accessibilityLabel(String(localized: "Share the screen of \(row.name)"))
            .accessibilityIdentifier("screen.\(row.name)")
        if let appMode {
            Button(action: appMode.run) { appMode.isSetUp ? label("App Mode", .windows) : label("Set up App Mode", .windowAdd) }
                .buttonStyle(ActionStyle(.quiet, isWide: true))
                .accessibilityLabel(appMode.isSetUp
                    ? String(localized: "Open App Mode windows of \(row.name)")
                    : String(localized: "Set up App Mode for \(row.name)"))
                .accessibilityIdentifier("app-mode.\(row.name)")
        }
    }

    private func label(_ title: LocalizedStringKey, _ icon: Icon) -> some View {
        HStack(spacing: 8) {
            IconView(icon, size: 20)
            Text(title).lineLimit(1).fixedSize()
        }
    }
}

/// A computer in the sidebar of a wide screen.
struct ComputerListItem: View {
    let row: ComputerRow
    let status: ComputerStatus
    let isChosen: Bool
    let label: String
    let onChoose: () -> Void

    var body: some View {
        Button(action: onChoose) {
            HStack(spacing: 12) {
                ComputerTile(size: 44, isOnline: status == .available)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: row.name).type(.heading).lineLimit(1)
                    Status(Text(status.title), status.paint)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(12)
            .background(isChosen ? Paint.selected.color : .clear, in: .rounded(Metrics.Radius.control))
        }
        .buttonStyle(PressableStyle())
        .hoverEffect(.highlight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isChosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("computer.\(row.name)")
    }
}

/// The page of one computer beside the list.
struct ComputerDetail: View {
    let row: ComputerRow
    let status: ComputerStatus
    let appMode: AppModeAction?
    let isEnabled: Bool
    let onOpen: () -> Void
    let onEdit: () -> Void
    let onPassword: () -> Void
    let onStreaming: (() -> Void)?
    let onPairAgain: (() -> Void)?
    let onDelete: () -> Void

    private var saved: SavedConnection? {
        if case .saved(let connection) = row.source { return connection }
        return nil
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 28) {
                VStack(spacing: 14) {
                    ComputerTile(size: 104, isOnline: status == .available)
                    Text(verbatim: row.name).type(.display).multilineTextAlignment(.center).accessibilityAddTraits(.isHeader)
                    Status(Text(status.title), status.paint)
                }
                .arrives(0)
                ComputerActions(row: row, appMode: appMode, isMain: true, onOpen: onOpen).frame(maxWidth: 440).disabled(!isEnabled).arrives(1)
                Panel {
                    ValueRow("Address", icon: .network, value: saved?.detail ?? row.subtitle)
                    if let saved, !saved.username.isEmpty { ValueRow("Account", icon: .person, value: saved.username) }
                    if let used = saved?.lastUsed { ValueRow("Last used", icon: .clock, value: used.formatted(.relative(presentation: .named))) }
                }
                .arrives(2)
                if saved != nil {
                    Panel {
                        ActionRow("Edit", icon: .edit, showsChevron: true, action: onEdit)
                        ActionRow("Change password", icon: .key, showsChevron: true, action: onPassword)
                        if let onStreaming { ActionRow("Streaming", icon: .sliders, showsChevron: true, action: onStreaming) }
                        if let onPairAgain { ActionRow("Pair App Mode again", icon: .refresh, showsChevron: true, action: onPairAgain) }
                        ActionRow("Delete", icon: .trash, isDanger: true, action: onDelete)
                    }
                    .arrives(3)
                }
            }
            .padding(.horizontal, 32)
            .padding(.vertical, 48)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }
}

// MARK: - Sheets

/// The ways to add a computer.
struct AddComputerView: View {
    let onScan: () -> Void
    let onAddress: (ConnectionDraft.Validated) -> Void
    let onSend: (() -> Void)?

    @State private var address = ""
    @State private var error: String?

    private var isTyping: Bool { !address.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        VStack(spacing: 20) {
            Button(action: onScan) {
                HStack(spacing: 8) {
                    IconView(.scan)
                    Text("Scan an orb")
                }
            }
            .buttonStyle(ActionStyle(isTyping ? .quiet : .primary, isWide: true)) // one of the two ways leads, never both
            .accessibilityIdentifier("scan-orb")
            VStack(spacing: 12) {
                Field("Address", text: $address, prompt: "mac-mini.local", icon: .network, error: error)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .submitLabel(.go)
                    .onSubmit(submit)
                    .accessibilityIdentifier("address-field")
                Button("Continue", action: submit)
                    .buttonStyle(ActionStyle(isTyping ? .primary : .quiet, isWide: true))
                    .disabled(!isTyping)
                    .accessibilityIdentifier("address-continue")
            }
            if let onSend {
                Panel { ActionRow("Send computers to another device", icon: .send, showsChevron: true, action: onSend) }
            }
        }
        .onChange(of: address) { error = nil }
    }

    private func submit() {
        switch ConnectionDraft(host: address).validated() {
        case .failure(.emptyHost): error = String(localized: "Enter a computer name or address.")
        case .failure(.invalidPort): error = String(localized: "The port must be a number from 1 to 65535.")
        case .success(let valid): onAddress(valid)
        }
    }
}

/// Name, address and account of a saved computer.
struct EditComputerView: View {
    let computer: SavedConnection
    let model: ConnectionsModel
    let onDone: () -> Void

    @State private var name: String
    @State private var address: String
    @State private var username: String
    @State private var error: String?

    init(computer: SavedConnection, model: ConnectionsModel, onDone: @escaping () -> Void) {
        self.computer = computer
        self.model = model
        self.onDone = onDone
        _name = State(initialValue: computer.name)
        _username = State(initialValue: computer.username)
        _address = State(initialValue: computer.detail)
    }

    /// A Mac found by name or by its pairing has no address to type.
    private var hasAddress: Bool {
        if case .host = computer.target { return true }
        return false
    }

    var body: some View {
        VStack(spacing: 16) {
            Field("Name", text: $name, icon: .computer).accessibilityIdentifier("edit-name")
            if hasAddress {
                Field("Address", text: $address, icon: .network, error: error)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .accessibilityIdentifier("edit-address")
            }
            Field("Mac account", text: $username, icon: .person)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("edit-account")
            Button("Save", action: save)
                .buttonStyle(ActionStyle(isWide: true))
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                .padding(.top, 4)
                .accessibilityIdentifier("edit-save")
        }
        .onChange(of: address) { error = nil }
    }

    private func save() {
        var changed = computer
        changed.name = name.trimmingCharacters(in: .whitespaces)
        changed.username = username.trimmingCharacters(in: .whitespaces)
        if hasAddress {
            switch ConnectionDraft(host: address).validated() {
            case .failure(.emptyHost):
                error = String(localized: "Enter a computer name or address.")
                return
            case .failure(.invalidPort):
                error = String(localized: "The port must be a number from 1 to 65535.")
                return
            case .success(let valid):
                let target = SavedConnection.Target.host(valid.host, port: valid.port)
                if target != computer.target {
                    changed.target = target
                    changed.networkSource = NetworkSource(target: target)
                }
            }
        }
        // A saved password belongs to the account and the computer it was typed for: it must not be sent to another one.
        let isSameLogin = changed.target == computer.target && changed.username == computer.username
        do {
            try model.save(changed, password: isSameLogin ? nil : "")
            Haptics.success()
            onDone()
        } catch {
            self.error = String(localized: "Couldn't save: \(error.localizedDescription)")
        }
    }
}

/// Name and password of a Mac account. What goes wrong is said here, and the fields stay as they are for another try. When it works, the
/// session takes the place of the whole screen.
struct LoginView: View {
    let request: LoginRequest
    let controller: SessionController
    let onConnect: (_ username: String, _ password: String, _ remember: Bool) -> Void
    let onCancel: () -> Void

    @State private var username: String
    @State private var password = ""
    @State private var remember = true
    @FocusState private var focus: Place?

    private enum Place { case username, password }

    init(
        request: LoginRequest, controller: SessionController, onConnect: @escaping (String, String, Bool) -> Void, onCancel: @escaping () -> Void
    ) {
        self.request = request
        self.controller = controller
        self.onConnect = onConnect
        self.onCancel = onCancel
        _username = State(initialValue: request.username)
    }

    private var isConnecting: Bool { controller.state == .connecting }
    private var isLinked: Bool {
        if case .helper = request.target { return true }
        return false
    }

    private var canConnect: Bool { !password.isEmpty && !isConnecting }

    private var failure: String? {
        if case .failed(let message) = controller.state { return message }
        return nil
    }

    var body: some View {
        VStack(spacing: 16) {
            Group {
                Field("Mac account", text: $username, icon: .person)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textContentType(.username)
                    .submitLabel(.next)
                    .focused($focus, equals: .username)
                    .onSubmit { focus = .password }
                    .accessibilityIdentifier("login-username")
                Field("Password", text: $password, icon: .key, isSecret: true, error: failure)
                    .textContentType(.password)
                    .submitLabel(.go)
                    .focused($focus, equals: .password)
                    .onSubmit(submit)
                    .accessibilityIdentifier("login-password")
                SwitchRow("Remember password", isOn: $remember).padding(.horizontal, -16)
            }
            .disabled(isConnecting)
            // Before a password goes out: is this connection protected?
            HStack(alignment: .top, spacing: 10) {
                IconView(isLinked ? .shield : .shieldAlert, size: 18)
                    .foregroundStyle((isLinked ? Paint.successDot : .warningDot).color)
                Text(verbatim: isLinked ? ConnectionSecurityNotice.linkedLoginFooter : ConnectionSecurityNotice.loginFooter)
                    .type(.caption, .inkSoft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if isConnecting {
                Button(action: onCancel) {
                    HStack(spacing: 10) {
                        Spinner(size: 18)
                        Text("Cancel")
                    }
                }
                .buttonStyle(ActionStyle(.quiet, isWide: true))
            } else {
                Button("Connect", action: submit)
                    .buttonStyle(ActionStyle(isWide: true))
                    .disabled(!canConnect)
                    .accessibilityIdentifier("login-connect")
            }
        }
        .animation(Motion.change, value: isConnecting)
        .task { focus = username.isEmpty ? .username : .password }
    }

    private func submit() {
        guard canConnect else { return }
        onConnect(username.trimmingCharacters(in: .whitespaces), password, remember)
    }
}
