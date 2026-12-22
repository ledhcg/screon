import ConnectionKit
import SwiftUI
import UIKit

/// Where a pairing stands.
@available(iOS 26, *)
enum PairingStep: Equatable {
    case choose
    /// Talking to the Mac; the person at the Mac may have to approve.
    case working
    /// Compare these six digits with the ones on the Mac.
    case confirmCode(String)
    case failed(String)
}

@available(iOS 26, *)
@MainActor
@Observable
final class PairingFlowModel {
    private(set) var step: PairingStep = .choose
    let computer: SavedConnection
    private let finish: @MainActor (PairingOutcome) -> Void
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var codeAnswer: CheckedContinuation<Bool, Never>?

    init(computer: SavedConnection, finish: @escaping @MainActor (PairingOutcome) -> Void) {
        self.computer = computer
        self.finish = finish
    }

    func pairWithCode(host: String, port: UInt16) {
        run { [computer, flow = self] in
            try await LinkPairing.pairWithCode(host: host, port: port, computerID: computer.id) { code in
                await flow.askToCompare(code)
            }
        }
    }

    /// The person says whether the Mac shows the same digits.
    func answerCode(matches: Bool) {
        codeAnswer?.resume(returning: matches)
        codeAnswer = nil
        if !matches { step = .working }
    }

    func cancel() {
        task?.cancel()
        codeAnswer?.resume(returning: false)
        codeAnswer = nil
    }

    func backToStart() { step = .choose }

    private func askToCompare(_ code: String) async -> Bool {
        step = .confirmCode(code)
        return await withCheckedContinuation { codeAnswer = $0 }
    }

    private func run(_ work: @escaping @MainActor () async throws -> PairingOutcome) {
        guard step != .working else { return }
        step = .working
        task = Task {
            do {
                let outcome = try await work()
                finish(outcome)
            } catch {
                if !Task.isCancelled { step = .failed(LinkPairing.message(for: error)) }
            }
        }
    }
}

/// Sets up App Mode for a saved computer: scan the orb the Mac shows, or compare six digits.
@available(iOS 26, *)
struct AppModePairingView: View {
    let computer: SavedConnection
    let model: ConnectionsModel
    let onDone: () -> Void

    @State private var flow: PairingFlowModel
    @State private var usesCamera = true
    @State private var host = ""
    @State private var port = ""

    init(computer: SavedConnection, model: ConnectionsModel, onDone: @escaping () -> Void) {
        self.computer = computer
        self.model = model
        self.onDone = onDone
        _flow = State(initialValue: PairingFlowModel(computer: computer) { outcome in
            Self.save(outcome, for: computer, in: model)
            onDone()
        })
    }

    private static func save(_ outcome: PairingOutcome, for computer: SavedConnection, in model: ConnectionsModel) {
        var updated = computer
        updated.helper = outcome.helperEndpoint
        do { try model.save(updated, password: nil) } catch { model.lastError = error.localizedDescription }
    }

    var body: some View {
        if usesCamera {
            ScanView(model: model, appMode: ScanView.AppModeSetup(
                computerName: computer.name,
                finish: { invitation in
                    let outcome = try await LinkPairing.pair(invitation: invitation, computerID: computer.id)
                    Self.save(outcome, for: computer, in: model)
                },
                message: { LinkPairing.message(for: $0) }
            )) { outcome in
                if case .withoutCamera? = outcome { usesCamera = false } else { onDone() }
            }
            .interactiveDismissDisabled()
        } else {
            digitsForm
        }
    }

    private var digitsForm: some View {
        NavigationStack {
            Form {
                switch flow.step {
                case .choose: chooser
                case .working: working
                case .confirmCode(let code): confirm(code)
                case .failed(let message): failure(message)
                }
            }
            .navigationTitle("Set up App Mode")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        flow.cancel()
                        onDone()
                    }
                }
            }
        }
        .interactiveDismissDisabled(flow.step == .working)
    }

    // MARK: Steps

    @ViewBuilder private var chooser: some View {
        Section {
            Text("Open Screon on “\(computer.name)”, choose Pair a Device, then No camera?. Type the address and port it shows.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
        Section {
            TextField("Mac address", text: $host)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .accessibilityIdentifier("pairing-host")
            TextField("Port", text: $port)
                .keyboardType(.numberPad)
                .accessibilityIdentifier("pairing-port")
            Button("Show code") {
                if let number = UInt16(port.trimmingCharacters(in: .whitespaces)), number > 0 {
                    flow.pairWithCode(host: host.trimmingCharacters(in: .whitespaces), port: number)
                }
            }
            .disabled(host.trimmingCharacters(in: .whitespaces).isEmpty || UInt16(port.trimmingCharacters(in: .whitespaces)) == nil)
        } footer: {
            Text("Both devices then show six digits to compare.")
        }
        Section {
            Button("Scan the orb instead", systemImage: "viewfinder") { usesCamera = true }
        }
    }

    private var working: some View {
        Section {
            HStack(spacing: 12) {
                ProgressView()
                Text("Waiting for approval on the Mac…")
            }
            .accessibilityIdentifier("pairing-working")
        } footer: {
            Text("Approve this device on the Mac with Touch ID or the account password.")
        }
    }

    private func confirm(_ code: String) -> some View {
        Section {
            Text(code)
                .font(.system(size: 44, weight: .semibold, design: .monospaced))
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("pairing-code")
            Button("The codes match") { flow.answerCode(matches: true) }
                .buttonStyle(.borderedProminent)
                .tapHaptic()
                .accessibilityIdentifier("pairing-match")
            Button("They are different", role: .destructive) { flow.answerCode(matches: false) }
        } header: {
            Text("Compare with the Mac")
        } footer: {
            Text("Pair only if the Mac shows exactly the same six digits.")
        }
    }

    private func failure(_ message: String) -> some View {
        Section {
            Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                .accessibilityIdentifier("pairing-error")
            Button("Try again") { flow.backToStart() }
        }
    }
}

/// Presents the App Mode pairing sheet for a computer (iOS 26 and later; on older systems the sheet never appears).
struct AppModePairingSheet: ViewModifier {
    @Binding var computer: SavedConnection?
    let model: ConnectionsModel

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.sheet(item: $computer) { computer in
                AppModePairingView(computer: computer, model: model) { self.computer = nil }
                    .presentationSizing(.form)
            }
        } else {
            content
        }
    }
}
