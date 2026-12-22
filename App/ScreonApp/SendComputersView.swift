import ConnectionKit
import HaloDisplay
import LinkKit
import LocalAuthentication
import OpticalLink
import PairingKit
import SwiftUI

/// Hands this device's saved computers to another iPhone or iPad: this one shows a halo, the other scans it, and the list
/// travels over the encrypted connection the two then set up. Nothing goes through a server or an account.
struct SendComputersView: View {
    let model: ConnectionsModel
    @Environment(\.dismiss) private var dismiss

    private enum Stage: Equatable {
        case choosing
        case showing(PairingMessage)
        case engaged(PairingMessage)
        case sent(PairingMessage?, Int)
        case failed(String)
    }

    @State private var stage: Stage = .choosing
    @State private var includePasswords = false
    @State private var host: LinkHost?
    /// Raw value of the orb's palette; -1 gives every code new colours.
    @AppStorage("orbPalette") private var paletteChoice = -1

    private var sendable: [SavedConnection] { model.saved.filter { !$0.isLinked } }
    private var linkedCount: Int { model.saved.count - sendable.count }

    var body: some View {
        NavigationStack {
            Group {
                // One branch for all three moments: the same view keeps its particles from the code to the check mark.
                switch stage {
                case .choosing: chooser
                case .showing, .engaged, .sent: orbScreen
                case .failed(let reason): result(systemImage: "exclamationmark.triangle.fill", tint: .orange, title: reason)
                }
            }
            .navigationTitle("Send to Another Device")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(isOver ? "Done" : "Cancel") { dismiss() }
                }
            }
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            let host = host
            Task { await host?.stop() }
        }
    }

    private var isOver: Bool {
        switch stage {
        case .sent, .failed: true
        default: false
        }
    }

    // MARK: Screens

    private var chooser: some View {
        Form {
            Section {
                LabeledContent("Computers to send", value: "\(sendable.count)")
                Toggle("Include passwords", isOn: $includePasswords)
            } footer: {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Passwords leave this device only if you turn this on, and only over the encrypted connection to the device that scans the orb. They are stored in its Keychain.")
                    if linkedCount > 0 {
                        Text("Macs paired by orb are not sent. Scan each Mac's orb on the other device instead.")
                    }
                }
            }
            Section {
                Button("Show Orb") { Task { await begin() } }
                    .disabled(sendable.isEmpty)
            } footer: {
                if sendable.isEmpty { Text("There are no saved computers to send yet.") }
            }
        }
    }

    /// A single call, whatever the stage: a `switch` here would give each stage a view of its own and the orb would jump.
    private var orbScreen: some View {
        var phase = HaloPhase.waiting, count = 0
        if case .engaged = stage { phase = .engaged }
        if case .sent(_, let sent) = stage { (phase, count) = (.completed, sent) }
        return halo(shown, phase: phase, count: count)
    }

    /// The code on screen, if any.
    private var shown: PairingMessage? {
        switch stage {
        case .showing(let message), .engaged(let message): message
        case .sent(let message, _): message
        default: nil
        }
    }

    private func halo(_ message: PairingMessage?, phase: HaloPhase, count: Int = 0) -> some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            HaloView(message: message, phase: phase)
                .frame(maxWidth: 420)
                .padding(.horizontal, 12)
            Group {
                switch phase {
                case .waiting: Text("On the other device, open Screon and tap Scan an Orb.")
                case .engaged: Text("Sending…")
                case .completed: Text("\(count) computers sent")
                }
            }
                .font(.headline)
                .multilineTextAlignment(.center)
            Text("Keep this screen facing the other device's camera.")
                .opacity(phase == .completed ? 0 : 1)
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center)
            if phase == .waiting {
                OrbPalettePicker(selection: Binding(get: { palette }, set: { choose($0) })) { Self.title(of: $0) }
                    .sensoryFeedback(.selection, trigger: paletteChoice)
            }
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .background(Color(red: 0.008, green: 0.035, blue: 0.043).ignoresSafeArea())
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    private func result(systemImage: String, tint: Color, title: String) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage).foregroundStyle(tint, .primary)
        }
    }

    // MARK: Colour

    private var palette: OrbPalette? { OrbPalette(rawValue: paletteChoice) }

    private func choose(_ palette: OrbPalette?) {
        paletteChoice = palette?.rawValue ?? -1
        Task {
            await host?.setPalette(palette)
            await host?.refreshCode()
        }
    }

    private static func title(of palette: OrbPalette?) -> String {
        switch palette {
        case nil: String(localized: "New colour with every code")
        case .glacierGold?: String(localized: "Glacier Gold")
        case .aurora?: String(localized: "Aurora")
        case .ember?: String(localized: "Ember")
        case .moonstone?: String(localized: "Moonstone")
        case .nebula?: String(localized: "Nebula")
        case .jade?: String(localized: "Jade")
        }
    }

    // MARK: Flow

    private func begin() async {
        if includePasswords, await !confirmOwner() { return }
        let payload: Data
        let count: Int
        do {
            let items = model.transferItems(includingPasswords: includePasswords)
            count = items.count
            payload = try ConnectionTransfer.encode(items)
            let host = LinkHost(configuration: LinkHost.Configuration(
                identity: try DeviceIdentity.loadOrCreate(), name: LinkedMac.deviceName, role: .device,
                trust: MemoryTrustStore(), advertiseStableName: false
            ))
            self.host = host
            await host.setPalette(palette)
            try await host.start()
            try await host.beginPairing()
        } catch {
            stage = .failed(String(localized: "Screon could not start sharing. Try again."))
            return
        }
        UIApplication.shared.isIdleTimerDisabled = true
        guard let host else { return }
        for await event in host.events {
            switch event {
            case .codeChanged(let message):
                if !isOver { stage = .showing(message) }
            case .pairingStarted:
                if case .showing(let message) = stage { stage = .engaged(message) }
            case .pairingFailed:
                if case .engaged(let message) = stage { stage = .showing(message) }
            case .session(let session):
                guard session.request == .transfer else {
                    await session.stream.close()
                    continue
                }
                do {
                    try await LinkBlob.send(payload, over: session.stream)
                    stage = .sent(shown, count)
                } catch {
                    stage = .failed(String(localized: "The other device disconnected before everything was sent."))
                }
                await session.stream.close()
                await host.stop()
                UIApplication.shared.isIdleTimerDisabled = false
                return
            default:
                break
            }
        }
    }

    /// Passwords are about to leave the Keychain: make sure the person holding the device is its owner.
    private func confirmOwner() async -> Bool {
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // No passcode set: there is nothing to check against, and the Keychain items were readable to anyone holding the device anyway.
            return true
        }
        return (try? await context.evaluatePolicy(
            .deviceOwnerAuthentication, localizedReason: String(localized: "Confirm it's you before sending saved passwords.")
        )) ?? false
    }
}
