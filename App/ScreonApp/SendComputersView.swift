import ConnectionKit
import DesignKit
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

    private var sendable: [SavedConnection] { model.saved.filter { !$0.isLinked } }
    private var linkedCount: Int { model.saved.count - sendable.count }

    var body: some View {
        VStack(spacing: 0) {
            ScreenHeader(Text("Send computers"), style: .title) {
                Button { dismiss() } label: { IconView(.close) }.buttonStyle(RoundStyle()).accessibilityLabel(isOver ? "Done" : "Cancel")
            } trailing: { EmptyView() }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            // One branch for all three moments: the same view keeps its particles from the code to the check mark.
            switch stage {
            case .choosing: chooser
            case .showing, .engaged, .sent: orbScreen
            case .failed(let reason): failure(reason)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Paint.night.color.ignoresSafeArea())
        .alwaysDark()
        .preferredColorScheme(.dark)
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
        ScrollView {
            VStack(spacing: 24) {
                Panel {
                    ForEach(sendable) { computer in Row(Text(verbatim: computer.name), icon: .computer, detail: Text(verbatim: computer.detail)) { EmptyView() } }
                }
                .arrives(0)
                Panel { SwitchRow("Include passwords", icon: .key, isOn: $includePasswords) }.arrives(1)
                if linkedCount > 0 {
                    // Otherwise someone would look for them on the other device.
                    Text("Macs paired by orb stay on this device.").type(.caption, .inkSoft)
                }
                Button("Show orb") { Task { await begin() } }.buttonStyle(ActionStyle(isWide: true)).disabled(sendable.isEmpty).arrives(2)
            }
            .padding(20)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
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
                case .waiting: Text("Scan this orb with the other device")
                case .engaged: Text("Sending…")
                case .completed: Text("\(count) computers sent")
                }
            }
            .type(.title)
            .multilineTextAlignment(.center)
            Spacer(minLength: 0)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func failure(_ reason: String) -> some View {
        EmptyState("Couldn't send", icon: .alert, message: Text(verbatim: reason)) {
            Button("Try again") { stage = .choosing }.buttonStyle(ActionStyle())
        }
        .frame(maxHeight: .infinity)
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
