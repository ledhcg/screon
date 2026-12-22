import ConnectionKit
import DesignKit
import SessionKit
import SwiftUI
import UIKit

/// The computers: saved ones first, then those found on the network and on the user's tailnet. A phone shows cards; from 760 pt on the list is
/// a sidebar and the chosen computer fills the rest.
struct ConnectionView: View {
    let controller: SessionController
    let model: ConnectionsModel
    /// Shown over App Mode on an iPhone: closes the cover.
    var onClose: (() -> Void)?

    @State private var browser = ServiceBrowser()
    /// The login dialog currently open, if any.
    @State private var login: LoginRequest?
    /// Name of the computer being connected to, shown on the waiting screen.
    @State private var connectingName = ""
    /// Saved computer just connected with its saved password, so on failure we can offer to re-enter the password.
    @State private var lastSaved: SavedConnection?
    @State private var isAdding = false
    @State private var isScanning = false
    @State private var isSending = false
    @State private var showsSettings = false
    @Environment(\.openWindow) private var openWindow
    /// The computer whose App Mode pairing sheet is open.
    @State private var pairingFor: SavedConnection?
    /// The computer whose App Mode streaming settings are open.
    @State private var streamingFor: SavedConnection?
    /// iPhone: the computer whose App Mode is open in this scene (iPhone has one scene, so windows cannot open beside it).
    @State private var phoneAppMode: SavedConnection?
    @State private var editing: SavedConnection?
    /// The saved computer the user asked to delete: nothing is deleted until the question is answered.
    @State private var deleting: SavedConnection?
    /// The computer shown beside the list on a wide screen.
    @State private var chosenID: ComputerRow.ID?
    /// Which computers answer on their Screen Sharing port (and so are available even when Bonjour cannot see them, as over Tailscale).
    @State private var reachability = ReachabilityMonitor()
    @State private var overlays: Overlays?
    @AppStorage(ThemeChoice.key) private var theme = ThemeChoice.system.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let tailnet = TailnetDirectory.shared
    private let network = NetworkMonitor.shared

    private var sections: ComputerList.Sections {
        ComputerList.sections(
            saved: model.saved, discovered: browser.hosts, tailnet: tailnet.devices, reachable: reachability.reachable)
    }

    /// Everything that is probed while this screen is on: the saved computers' addresses and the tailnet Macs not saved yet.
    private var probeTargets: Set<ProbeTarget> {
        ComputerList.probeTargets(saved: model.saved, tailnet: tailnet.devices)
    }

    private var failureMessage: String? {
        if case .failed(let message) = controller.state { return message }
        return nil
    }

    private var isConnecting: Bool { controller.state == .connecting }

    var body: some View {
        GeometryReader { proxy in
            let isWide = proxy.size.width >= 760 && !sections.isEmpty // nothing to choose from: one screen, not two
            HStack(spacing: 0) {
                list(isWide: isWide).frame(width: isWide ? 348 : nil)
                if isWide {
                    Rectangle().fill(.paint(.line)).frame(width: 1).ignoresSafeArea()
                    detail
                }
            }
        }
        .background(Paint.canvas.color.ignoresSafeArea())
        .overlay { if isConnecting, login == nil { connecting } }
        .animation(Motion.when(reduceMotion, Motion.surface), value: isConnecting)
        .panel(isPresented: $isAdding, title: Text("Add a computer")) {
            AddComputerView(
                onScan: { isAdding = false; isScanning = true }, onAddress: { isAdding = false; connect(to: $0) },
                onSend: model.saved.isEmpty ? nil : { isAdding = false; isSending = true })
        }
        .panel(isPresented: $showsSettings, title: Text("Settings")) { SettingsView() }
        .panel(item: $editing, title: { _ in Text("Edit computer") }) { computer in EditComputerView(computer: computer, model: model) { editing = nil } }
        .panel(item: $streamingFor, title: { _ in Text("Streaming") }) { computer in AppModeSettingsView(computer: computer, model: model) }
        .modifier(AppModePairingSheet(computer: $pairingFor, model: model))
        .panel(item: $login, title: { Text(verbatim: $0.name) }, canDismiss: !isConnecting, onDismiss: { controller.dismissFailure() }) { request in
            LoginView(request: request, controller: controller) { username, password, remember in
                connect(request, username: username, password: password, remember: remember)
            } onCancel: {
                controller.disconnect()
                login = nil
            }
        }
        .dialog(
            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), icon: .trash, paint: .danger,
            title: Text("Delete “\(deleting?.name ?? "")”?"), message: deleting.map { Text(deleteMessage(for: $0)) },
            actions: [DialogAction("Delete", .danger) { [deleting] in if let deleting { delete(deleting) } }, DialogAction("Cancel", .quiet)])
        .dialog(
            isPresented: Binding(get: { login == nil && failureMessage != nil }, set: { if !$0 { controller.dismissFailure() } }),
            icon: .weakSignal, paint: .danger, title: Text("Couldn't connect"), message: failureMessage.map { Text(verbatim: $0) }, actions: failureActions)
        .dialog(
            isPresented: Binding(get: { model.lastError != nil }, set: { if !$0 { model.lastError = nil } }),
            icon: .alert, paint: .danger, title: Text("Couldn't save"), message: model.lastError.map { Text(verbatim: $0) }, actions: [DialogAction("OK")])
        .modifier(KeepsOverlays(overlays: $overlays))
        .hostsOverlays()
        .preferredColorScheme(ThemeChoice(rawValue: theme)?.scheme)
        .fullScreenCover(isPresented: $isScanning) {
            ScanView(model: model) { outcome in
                isScanning = false
                switch outcome {
                case .pairedMac(let publicKey, let name)?:
                    // Paired, but Screen Sharing still wants a Mac account: ask for it now, through the new tunnel.
                    lastSaved = nil
                    login = LoginRequest(target: .helper(publicKey: publicKey, name: name), name: name, username: "")
                case .withoutCamera?:
                    isAdding = true
                case .received(let count)? where count > 0:
                    overlays?.say(String(localized: "\(count) computers added"))
                default:
                    break
                }
            }
        }
        .fullScreenCover(isPresented: $isSending) { SendComputersView(model: model) }
        .modifier(PhoneAppModeCover(computer: $phoneAppMode))
        .onAppear {
            #if DEBUG
            if ProcessInfo.processInfo.environment["SCREON_NO_BROWSER"] != nil { return } // UI tests of the empty screen
            #endif
            browser.start()
            // Tailscale addresses are probed only while Tailscale is connected here and allowed: otherwise they could not answer.
            reachability.isProbeAllowed = { target in
                let snapshot = NetworkMonitor.shared.snapshot
                guard snapshot.isOnline else { return false }
                return !TailscaleNetwork.isTailscaleHost(target.host) || (NetworkPreferences.useTailscale && snapshot.usesTailscale)
            }
            reachability.setTargets(probeTargets)
            reachability.start()
            tailnet.refresh()
        }
        .onDisappear {
            browser.stop()
            reachability.stop()
        }
        .onChange(of: probeTargets) { _, targets in reachability.setTargets(targets) }
        .onChange(of: network.snapshot) { _, _ in
            // The network changed (Wi-Fi, mobile data, Tailscale up or down): look again now, not at the next tick.
            tailnet.refresh(force: true)
            Task { await reachability.refresh() }
        }
    }

    // MARK: - List

    private func list(isWide: Bool) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                if sections.isEmpty {
                    empty
                } else {
                    if !sections.saved.isEmpty { group(nil, sections.saved, isWide: isWide, offset: 0) }
                    if !sections.nearby.isEmpty { group("Nearby", sections.nearby, isWide: isWide, offset: sections.saved.count) }
                    tailnetGroup(isWide: isWide)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 32)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    private var header: some View {
        ScreenHeader(Text(verbatim: "Screon")) {
            if let onClose {
                Button(action: onClose) { IconView(.close) }
                    .buttonStyle(RoundStyle())
                    .accessibilityLabel("Done")
                    .accessibilityIdentifier("desktop-done")
            }
        } trailing: {
            Button { showsSettings = true } label: { IconView(.settings) }
                .buttonStyle(RoundStyle())
                .accessibilityLabel("Settings")
                .accessibilityIdentifier("settings")
            Button { isAdding = true } label: { IconView(.add) }
                .buttonStyle(RoundStyle(isSelected: !sections.isEmpty)) // on the empty screen the button in the middle leads
                .accessibilityLabel("Add a computer")
                .accessibilityIdentifier("add-computer")
        }
    }

    private func group(_ title: LocalizedStringKey?, _ rows: [ComputerRow], isWide: Bool, offset: Int) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title { SectionTitle(title) }
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                Group {
                    if !isWide, !row.isSaved {
                        // Not one of ours yet: a line is enough.
                        Button { open(row) } label: {
                            Row(Text(verbatim: row.name), icon: .computer) { IconView(.add, size: 20).foregroundStyle(.paint(.inkSoft)) }
                        }
                        .buttonStyle(PressableStyle())
                        .card()
                        .disabled(isConnecting)
                        .accessibilityLabel(accessibilityDescription(of: row))
                        .accessibilityIdentifier("computer.\(row.name)")
                    } else if isWide {
                        ComputerListItem(row: row, status: status(of: row), isChosen: row.id == chosenRow?.id, label: accessibilityDescription(of: row)) {
                            withAnimation(Motion.when(reduceMotion, Motion.change)) { chosenID = row.id }
                        }
                    } else {
                        ComputerCard(
                            row: row, status: status(of: row), label: accessibilityDescription(of: row), appMode: appModeAction(for: row), menu: menu(for: row),
                            isEnabled: !isConnecting
                        ) { open(row) }
                    }
                }
                .arrives(offset + index)
            }
        }
        .animation(Motion.when(reduceMotion, Motion.surface), value: rows.map(\.id))
    }

    /// Macs of the user's tailnet, when Tailscale is connected here and a token is saved (see Settings).
    @ViewBuilder
    private func tailnetGroup(isWide: Bool) -> some View {
        let usable = tailnet.hasToken && NetworkPreferences.useTailscale && network.snapshot.usesTailscale
        if !sections.tailnet.isEmpty { group("Tailscale", sections.tailnet, isWide: isWide, offset: sections.saved.count + sections.nearby.count) }
        if usable, case .failed(let failure) = tailnet.status {
            Button { showsSettings = true } label: {
                Row(Text(tailnetFailureText(failure)), icon: .alert, paint: .warning) { IconView(.chevronRight, size: 18).foregroundStyle(.paint(.inkSoft)) }
            }
            .buttonStyle(PressableStyle())
            .card()
        }
    }

    private func tailnetFailureText(_ failure: TailscaleAPI.Failure) -> String {
        switch failure {
        case .unauthorized: String(localized: "Tailscale token not accepted")
        case .unexpectedResponse, .network: String(localized: "Couldn't reach Tailscale")
        }
    }

    @ViewBuilder private var empty: some View {
        if browser.denied {
            EmptyState("Local network is off", icon: .network, message: Text("Screon needs it to find your Mac.")) {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(ActionStyle())
                Button("Enter an address") { isAdding = true }.buttonStyle(ActionStyle(.plain))
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 48)
            .arrives()
        } else {
            EmptyState("No computers yet", icon: .computer) {
                Button("Add a computer") { isAdding = true }.buttonStyle(ActionStyle())
                HStack(spacing: 10) {
                    Spinner(size: 16)
                    Text("Looking for Macs nearby")
                }
                .type(.caption, .inkSoft)
                .padding(.top, 18)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 48)
            .arrives()
        }
    }

    // MARK: - One computer

    private var allRows: [ComputerRow] { sections.saved + sections.nearby + sections.tailnet }
    private var chosenRow: ComputerRow? { allRows.first { $0.id == chosenID } ?? allRows.first }

    @ViewBuilder private var detail: some View {
        if let row = chosenRow {
            ComputerDetail(
                row: row, status: status(of: row), appMode: appModeAction(for: row), isEnabled: !isConnecting, onOpen: { open(row) },
                onEdit: { editing = saved(row) }, onPassword: { login = saved(row).map(LoginRequest.init(saved:)) },
                onStreaming: saved(row)?.helper == nil ? nil : { streamingFor = saved(row) }, onPairAgain: pairAgain(row), onDelete: { deleting = saved(row) }
            )
            .id(row.id)
            .transition(.opacity)
        } else {
            Color.clear.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func saved(_ row: ComputerRow) -> SavedConnection? {
        if case .saved(let connection) = row.source { return connection }
        return nil
    }

    private func pairAgain(_ row: ComputerRow) -> (() -> Void)? {
        guard #available(iOS 26, *), let connection = saved(row), connection.helper != nil else { return nil }
        return { pairingFor = connection }
    }

    /// How the computer is, in words: a computer that does not answer over Tailscale says so when Tailscale is what is missing.
    private func status(of row: ComputerRow) -> ComputerStatus {
        if row.isOnline { return .available }
        return row.network == .tailscale && !network.snapshot.usesTailscale ? .noTailscale : .notSeen
    }

    private func accessibilityDescription(of row: ComputerRow) -> String {
        [row.name, row.network.title, row.subtitle, status(of: row).spoken].joined(separator: ", ")
    }

    /// App Mode of a saved computer: its windows when it is set up, else the setup.
    private func appModeAction(for row: ComputerRow) -> AppModeAction? {
        guard #available(iOS 26, *), let connection = saved(row) else { return nil }
        return AppModeAction(isSetUp: connection.helper != nil) { openAppMode(of: connection) }
    }

    @available(iOS 26, *)
    private func openAppMode(of connection: SavedConnection) {
        guard connection.helper != nil else {
            pairingFor = connection
            return
        }
        if AppModeOpener.canOpenSeveralScenes {
            openWindow(id: AppModeScene.id, value: SceneRole.launcher(computerID: connection.id))
        } else {
            phoneAppMode = connection
        }
    }

    private func menu(for row: ComputerRow) -> [MenuItem] {
        guard let connection = saved(row) else { return [] }
        var items = [
            MenuItem("Edit", icon: .edit) { editing = connection },
            MenuItem("Change password", icon: .key) { login = LoginRequest(saved: connection) },
        ]
        if #available(iOS 26, *), connection.helper != nil {
            items.append(MenuItem("Streaming", icon: .sliders) { streamingFor = connection })
            items.append(MenuItem("Pair App Mode again", icon: .refresh) { pairingFor = connection })
        }
        items.append(MenuItem("Delete", icon: .trash, isDanger: true) { deleting = connection })
        return items
    }

    /// What deleting really does, so it is not taken for "disconnect": the computer, its password and its App Mode pairing go from
    /// this device, and the Mac keeps listing this device as paired until it is removed there.
    private func deleteMessage(for connection: SavedConnection) -> LocalizedStringKey {
        connection.helper == nil
            ? "Its saved password is deleted too."
            : "Its password and pairing are deleted too. The Mac still lists this device as paired until you remove it there."
    }

    // MARK: - Connecting

    private var connecting: some View {
        ZStack {
            Paint.canvas.color.opacity(0.8).ignoresSafeArea()
            VStack(spacing: 18) {
                Spinner(size: 40).foregroundStyle(.paint(.accent))
                Text("Connecting to \(connectingName)…").type(.heading).multilineTextAlignment(.center)
                Button("Cancel") { controller.disconnect() }.buttonStyle(ActionStyle(.quiet, isWide: true))
            }
            .padding(24)
            .frame(maxWidth: 300)
            .floating(Metrics.Radius.sheet)
            .padding(20)
        }
        .transition(.opacity)
        .accessibilityAddTraits(.isModal)
    }

    private var failureActions: [DialogAction] {
        guard let lastSaved else { return [DialogAction("OK")] }
        return [
            DialogAction("Try again") { reconnect(lastSaved) }, DialogAction("Change password", .quiet) { login = LoginRequest(saved: lastSaved) },
            DialogAction("Cancel", .plain),
        ]
    }

    private func reconnect(_ connection: SavedConnection) {
        guard let row = allRows.first(where: { saved($0)?.id == connection.id }) else { return }
        open(row)
    }

    // MARK: - Actions

    private func open(_ row: ComputerRow) {
        switch row.source {
        case .saved(let connection):
            if let stored = model.password(for: connection) {
                connectingName = connection.name
                lastSaved = connection
                controller.connect(target: connection.target, username: connection.username, password: stored) {
                    model.markUsed(connection)
                }
            } else {
                login = LoginRequest(saved: connection)
            }
        case .discovered(let host):
            lastSaved = nil
            login = LoginRequest(target: host.target, name: host.name, username: "", network: .lan)
        case .tailnet(let device):
            lastSaved = nil
            login = LoginRequest(target: row.target, name: device.hostname, username: "", network: .tailscale)
        }
    }

    private func connect(to valid: ConnectionDraft.Validated) {
        let target = SavedConnection.Target.host(valid.host, port: valid.port)
        let known = model.connection(for: target)
        lastSaved = nil
        login = LoginRequest(target: target, name: valid.host, username: valid.username ?? known?.username ?? "")
    }

    /// Connect from the login dialog. Only saves AFTER a successful connection: a mistyped address or password leaves no junk in the list.
    private func connect(_ request: LoginRequest, username: String, password: String, remember: Bool) {
        connectingName = request.name
        lastSaved = nil
        let target = request.target
        let name = request.name
        let network = request.network
        controller.connect(target: target, username: username, password: password) {
            guard remember else { return }
            model.remember(target: target, username: username, password: password, name: name, network: network)
        }
    }

    private func delete(_ connection: SavedConnection) {
        do { try model.delete(connection) } catch { model.lastError = error.localizedDescription }
    }
}

/// The overlays of the screen, for what happens outside its body (a cover that closed).
private struct KeepsOverlays: ViewModifier {
    @Binding var overlays: Overlays?
    @Environment(\.overlays) private var current

    func body(content: Content) -> some View { content.onAppear { overlays = current } }
}

/// A computer currently being asked for name and password in the dialog.
struct LoginRequest: Identifiable {
    let id = UUID()
    let target: SavedConnection.Target
    let name: String
    /// Prefilled account name (saved computer, or typed as `account@host`).
    let username: String
    /// The network the computer was found on; `nil` reads it off the address.
    let network: NetworkSource?

    init(target: SavedConnection.Target, name: String, username: String, network: NetworkSource? = nil) {
        self.target = target
        self.name = name
        self.username = username
        self.network = network
    }

    init(saved: SavedConnection) {
        self.init(target: saved.target, name: saved.name, username: saved.username)
    }
}
