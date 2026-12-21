import ConnectionKit
import HaloDisplay
import LinkKit
import OpticalLink
import PairingKit
import SwiftUI

/// Scans a halo: on a Mac to pair with it, or on another iPhone or iPad to receive its saved computers.
struct ScanView: View {
    enum Outcome {
        /// Paired with a Mac: the caller asks for the Mac account next.
        case pairedMac(publicKey: Data, name: String)
        /// Received computers from another device and merged them.
        case received(count: Int)
    }

    let model: ConnectionsModel
    let onFinish: (Outcome?) -> Void

    private enum Stage: Equatable {
        case starting
        case searching
        case reading(Int)
        case connecting
        case done(String)
        case failed(String)
        case cameraDenied
        case cameraUnavailable
    }

    @State private var scanner = HaloCameraScanner()
    @State private var stage: Stage = .starting
    @State private var moveCloser = false
    @State private var outcome: Outcome?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    var body: some View {
        GeometryReader { proxy in
            let diameter = min(proxy.size.width, proxy.size.height) * 0.68
            // The whole screen is one coordinate space (see `ignoresSafeArea` below): the dimming, the reticle cut-out and the
            // progress ring must all be placed in it, or the ring drifts away from the hole by the height of the status bar.
            let insets = proxy.safeAreaInsets
            let centre = CGPoint(x: proxy.size.width / 2, y: proxy.size.height * 0.40)
            ZStack {
                Color.black
                if showsCamera {
                    HaloCameraPreview(scanner: scanner, reticle: centre)
                        .accessibilityHidden(true)
                }
                // Everything but the reticle is dimmed, so the eye goes where the camera should.
                Rectangle()
                    .fill(.black.opacity(showsCamera ? 0.62 : 1))
                    .mask {
                        Rectangle()
                            .overlay {
                                Circle().frame(width: diameter, height: diameter).position(centre).blendMode(.destinationOut)
                            }
                            .compositingGroup()
                    }
                    .allowsHitTesting(false)

                ProgressRing(collected: collected, needed: HaloReceiver.needed, finished: isFinished, failed: isFailed)
                    .frame(width: diameter + 26, height: diameter + 26)
                    .position(centre)
                    .animation(reduceMotion ? nil : .spring(duration: 0.35), value: collected)
                    .accessibilityHidden(true)

                VStack(spacing: 10) {
                    Spacer()
                    Text(title)
                        .font(.title3.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .contentTransition(.opacity)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.7))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    actions
                        .padding(.top, 10)
                }
                .padding(.horizontal, 32)
                .padding(.bottom, 36 + insets.bottom)
                .frame(maxWidth: 520)
                .animation(.easeInOut(duration: 0.25), value: stage)
            }
            .overlay(alignment: .topLeading) {
                Button { finish() } label: {
                    Image(systemName: "xmark")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .background(.ultraThinMaterial, in: Circle())
                }
                .accessibilityLabel("Close")
                .padding(.leading, 16 + insets.leading)
                .padding(.top, 8 + insets.top)
            }
        }
        .ignoresSafeArea()
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .task { await run() }
        .onDisappear { scanner.stop() }
        .sensoryFeedback(.impact(weight: .light), trigger: collected)
        .sensoryFeedback(.success, trigger: isFinished) { _, finished in finished }
        .sensoryFeedback(.error, trigger: isFailed) { _, failed in failed }
    }

    // MARK: State in words

    private var showsCamera: Bool {
        switch stage {
        case .searching, .reading, .connecting: true
        default: false
        }
    }

    private var collected: Int {
        switch stage {
        case .reading(let count): count
        case .connecting, .done: HaloReceiver.needed
        default: 0
        }
    }

    private var isFinished: Bool {
        if case .done = stage { return true }
        return false
    }

    private var isFailed: Bool {
        if case .failed = stage { return true }
        return false
    }

    private var title: String {
        if moveCloser && showsCamera && stage != .connecting {
            return String(localized: "Move closer and keep the orb in view")
        }
        return switch stage {
        case .starting: String(localized: "Starting the camera…")
        case .searching: String(localized: "Put the orb inside the circle")
        case .reading: String(localized: "Hold still…")
        case .connecting: String(localized: "Connecting…")
        case .done(let text): text
        case .failed: String(localized: "Pairing didn't finish")
        case .cameraDenied: String(localized: "Screon can't use the camera")
        case .cameraUnavailable: String(localized: "No camera available")
        }
    }

    private var detail: String {
        switch stage {
        case .starting, .connecting, .done: ""
        case .searching:
            String(localized: "On your Mac, open Screon Link and choose Pair a Device. To copy computers from another iPhone or iPad, open Send to Another Device there.")
        case .reading: String(localized: "Reading the orb.")
        case .failed(let reason): reason
        case .cameraDenied: String(localized: "Allow camera access in Settings to scan an orb. You can still add a computer by typing its address.")
        case .cameraUnavailable: String(localized: "This device has no camera Screon can use. Add the computer by typing its address instead.")
        }
    }

    @ViewBuilder private var actions: some View {
        switch stage {
        case .failed:
            Button("Scan Again") { Task { await rescan() } }
                .buttonStyle(.borderedProminent)
        case .cameraDenied:
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .buttonStyle(.borderedProminent)
        case .done:
            Button("Continue") { finish() }
                .buttonStyle(.borderedProminent)
        default:
            EmptyView()
        }
    }

    // MARK: Flow

    private func finish() {
        scanner.stop()
        onFinish(outcome)
    }

    private func rescan() async {
        moveCloser = false
        scanner.reset()
        stage = .searching
        await run()
    }

    private func run() async {
        do {
            try await scanner.start()
        } catch HaloCameraScanner.Failure.notAuthorized {
            stage = .cameraDenied
            return
        } catch {
            stage = .cameraUnavailable
            return
        }
        if stage == .starting { stage = .searching }
        for await status in scanner.statuses {
            moveCloser = status.moveCloser
            if let message = status.message {
                await complete(with: message)
                return
            }
            if status.collected > 0 {
                stage = .reading(status.collected)
            } else if case .reading = stage {
                stage = .searching // the receiver threw its frames away: start over visibly
            }
        }
    }

    /// The halo has been read. What it said is only a claim until the handshake proves the device showing it holds the keys
    /// the halo committed to.
    private func complete(with message: PairingMessage) async {
        stage = .connecting
        do {
            let identity = try DeviceIdentity.loadOrCreate()
            switch message.role {
            case .mac:
                let paired = try await LinkClient.pair(
                    using: message, identity: identity, name: LinkedMac.deviceName, request: .remoteControl
                )
                // This connection existed only to pair. The session opens its own when the user signs in.
                await paired.stream.close()
                outcome = .pairedMac(publicKey: paired.peer.publicKey, name: paired.peer.name)
                stage = .done(String(localized: "Paired with \(paired.peer.name)"))
            case .device:
                let paired = try await LinkClient.pair(using: message, identity: identity, name: LinkedMac.deviceName, request: .transfer)
                let data = try await LinkBlob.receive(from: paired.stream)
                await paired.stream.close()
                let count = try model.merge(try ConnectionTransfer.decode(data))
                outcome = .received(count: count)
                stage = .done(count == 0
                    ? String(localized: "Nothing new to add")
                    : String(localized: "\(count) computers added"))
            }
        } catch {
            stage = .failed(LinkedMac.failureMessage(for: error)
                ?? String(localized: "The other device sent something Screon could not use. Try again."))
        }
    }
}

/// Five arcs around the reticle, one per independent frame read so far. It shows real progress: the scan completes exactly when the fifth lights up.
private struct ProgressRing: View {
    let collected: Int
    let needed: Int
    let finished: Bool
    let failed: Bool

    var body: some View {
        ZStack {
            ForEach(0..<needed, id: \.self) { index in
                let start = Double(index) / Double(needed) + 0.012
                let end = Double(index + 1) / Double(needed) - 0.012
                Circle()
                    .trim(from: start, to: end)
                    .stroke(color(index), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
    }

    private func color(_ index: Int) -> Color {
        if failed { return Color(red: 1, green: 0.45, blue: 0.4).opacity(0.8) }
        guard index < collected else { return .white.opacity(collected == 0 ? 0.30 : 0.15) }
        return finished ? Color(red: 0.62, green: 0.94, blue: 0.78) : Color(red: 0.26, green: 0.89, blue: 0.95)
    }
}
