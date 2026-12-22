import ConnectionKit
import DesignKit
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        } else {
            digitsForm
        }
    }

    private var digitsForm: some View {
        VStack(spacing: 0) {
            ScreenHeader(Text("Set up App Mode"), style: .title) {
                Button {
                    flow.cancel()
                    onDone()
                } label: { IconView(.close, size: 18, isBold: true) }
                    .buttonStyle(RoundStyle())
                    .accessibilityLabel("Cancel")
            }
            .containerCornerOffset(.leading, sizeToFit: true)
            .padding(.horizontal, 20)
            .padding(.top, 12)
            ScrollView {
                ZStack {
                    switch flow.step {
                    case .choose: chooser.transition(.opacity)
                    case .working: working.transition(.opacity)
                    case .confirmCode(let code): confirm(code).transition(.opacity)
                    case .failed(let message): failure(message).transition(.opacity)
                    }
                }
                .padding(20)
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
                .animation(Motion.when(reduceMotion, Motion.surface), value: flow.step)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollDismissesKeyboard(.interactively)
        }
        .background { Paint.canvas.color.ignoresSafeArea() }
        .hostsOverlays()
        // One flow with the scanner before it, which is dark around the orb.
        .alwaysDark()
        .preferredColorScheme(.dark)
    }

    // MARK: Steps

    private var portNumber: UInt16? { UInt16(port.trimmingCharacters(in: .whitespaces)).flatMap { $0 > 0 ? $0 : nil } }
    private var address: String { host.trimmingCharacters(in: .whitespaces) }

    private var chooser: some View {
        VStack(alignment: .leading, spacing: 20) {
            // Where the address and the port are found: nothing on this screen can be filled in without it.
            Text("In Screon on “\(computer.name)”, choose Pair a device, then No camera?")
                .type(.body, .inkSoft)
                .fixedSize(horizontal: false, vertical: true)
            Field("Mac address", text: $host, icon: .network)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .accessibilityIdentifier("pairing-host")
            Field("Port", text: $port, icon: .digits)
                .keyboardType(.numberPad)
                .accessibilityIdentifier("pairing-port")
            VStack(spacing: 8) {
                Button("Show code") {
                    if let portNumber { flow.pairWithCode(host: address, port: portNumber) }
                }
                .buttonStyle(ActionStyle(.primary, isWide: true))
                .disabled(address.isEmpty || portNumber == nil)
                Button("Scan the orb instead") { usesCamera = true }
                    .buttonStyle(ActionStyle(.plain, isWide: true))
            }
        }
    }

    private var working: some View {
        VStack(spacing: 20) {
            Spinner(size: 40).foregroundStyle(Paint.accent.color)
            Text("Waiting for approval on the Mac…").type(.title).multilineTextAlignment(.center)
        }
        .padding(.vertical, 60)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pairing-working")
    }

    private func confirm(_ code: String) -> some View {
        VStack(spacing: 20) {
            Text("Compare with the Mac").type(.title).accessibilityAddTraits(.isHeader)
            Text(verbatim: code)
                .type(.display)
                .monospacedDigit()
                .tracking(4)
                .lineLimit(1)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2) // the six digits stay on one line
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
                .card()
                .arrives()
                .accessibilityIdentifier("pairing-code")
            Text("Pair only if the Mac shows exactly the same six digits.").type(.body, .inkSoft).multilineTextAlignment(.center)
            VStack(spacing: 8) {
                Button("The codes match") { flow.answerCode(matches: true) }
                    .buttonStyle(ActionStyle(.primary, isWide: true))
                    .accessibilityIdentifier("pairing-match")
                Button("They are different") { flow.answerCode(matches: false) }
                    .buttonStyle(ActionStyle(.quiet, isWide: true))
            }
        }
    }

    private func failure(_ message: String) -> some View {
        EmptyState("Pairing didn't finish", icon: .alert, message: Text(verbatim: message)) {
            Button("Try again") { flow.backToStart() }.buttonStyle(ActionStyle())
        }
        .accessibilityIdentifier("pairing-error")
        .frame(maxWidth: .infinity)
    }
}

/// Presents the App Mode pairing for a computer (iOS 26 and later; on older systems it never appears). Over the whole screen, because it
/// begins with the camera.
struct AppModePairingSheet: ViewModifier {
    @Binding var computer: SavedConnection?
    let model: ConnectionsModel

    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content.fullScreenCover(item: $computer) { computer in
                AppModePairingView(computer: computer, model: model) { self.computer = nil }
            }
        } else {
            content
        }
    }
}
