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
        case sent(Int)
        case failed(String)
    }

    @State private var stage: Stage = .choosing
    @State private var includePasswords = false
    @State private var host: LinkHost?

    private var sendable: [SavedConnection] { model.saved.filter { !$0.isLinked } }
    private var linkedCount: Int { model.saved.count - sendable.count }

    var body: some View {
        NavigationStack {
            Group {
                switch stage {
                case .choosing: chooser
                case .showing(let message): halo(message, phase: .waiting)
                case .engaged(let message): halo(message, phase: .engaged)
                case .sent(let count): result(systemImage: "checkmark.circle.fill", tint: .green, title: String(localized: "\(count) computers sent"))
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
                    Text("Passwords leave this device only if you turn this on, and only over the encrypted connection to the device that scans the halo. They are stored in its Keychain.")
                    if linkedCount > 0 {
                        Text("Macs paired through Screon Link are not sent. Scan each Mac's halo on the other device instead.")
                    }
                }
            }
            Section {
                Button("Show Halo") { Task { await begin() } }
                    .disabled(sendable.isEmpty)
            } footer: {
                if sendable.isEmpty { Text("There are no saved computers to send yet.") }
            }
        }
    }

    private func halo(_ message: PairingMessage, phase: HaloPhase) -> some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            HaloView(message: message, phase: phase)
                .frame(maxWidth: 420)
                .padding(.horizontal, 12)
            Text(phase == .waiting ? "On the other device, open Screon and tap Scan a Halo." : "Sending…")
                .font(.headline)
                .multilineTextAlignment(.center)
            Text("Keep this screen facing the other device's camera.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.65))
                .multilineTextAlignment(.center)
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(.white)
        .background(Color(red: 0.016, green: 0.024, blue: 0.035).ignoresSafeArea())
        .toolbarColorScheme(.dark, for: .navigationBar)
    }

    private func result(systemImage: String, tint: Color, title: String) -> some View {
        ContentUnavailableView {
            Label(title, systemImage: systemImage).foregroundStyle(tint, .primary)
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
                    stage = .sent(count)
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
