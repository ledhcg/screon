import ConnectionKit
import DesignKit
import HaloDisplay
import LinkKit
import OpticalLink
import PairingKit
import SwiftUI

/// Scans an orb: on a Mac to pair with it or to set up App Mode, or on another iPhone or iPad to receive its saved computers.
struct ScanView: View {
    enum Outcome {
        /// Paired with a Mac: the caller asks for the Mac account next.
        case pairedMac(publicKey: Data, name: String)
        /// Received computers from another device and merged them.
        case received(count: Int)
        /// App Mode is set up for the computer it was asked for.
        case appModeReady
        /// The user prefers to pair without the camera.
        case withoutCamera
    }

    /// Setting up App Mode for a computer that is already in the list, instead of adding one.
    struct AppModeSetup {
        let computerName: String
        /// Completes the pairing with the invitation the Mac sent over the encrypted connection. Returns once the Mac has approved.
        let finish: @MainActor (String) async throws -> Void
        /// Words for an error thrown by `finish`.
        let message: @MainActor (any Error) -> String
    }

    let model: ConnectionsModel
    var appMode: AppModeSetup?
    let onFinish: (Outcome?) -> Void

    private enum Stage: Equatable {
        case starting
        case searching
        case reading(Int)
        case connecting
        /// The person at the Mac is being asked.
        case approving
        case done(String)
        case failed(String)
        case cameraDenied
        case cameraUnavailable
    }

    @State private var scanner = HaloCameraScanner()
    @State private var stage: Stage = .starting
    @State private var moveCloser = false
    /// A real orb is in view but not inside the circle.
    @State private var misplaced: HaloAim.Placement?
    /// What was read. From then on the circle shows the same orb the other device shows, without its data.
    @State private var scanned: PairingMessage?
    @State private var outcome: Outcome?
    /// While the camera starts an orb rests in the circle; then it opens and the camera looks through.
    @State private var isOpening = true
    @State private var restingPalette = OrbPalette.allCases.randomElement() ?? .glacierGold
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL

    var body: some View {
        GeometryReader { proxy in
            let diameter = min(proxy.size.width, proxy.size.height) * 0.68
            // The whole screen is one coordinate space (see `ignoresSafeArea` below): the dimming, the reticle cut-out and the
            // progress ring must all be placed in it, or the ring drifts away from the hole by the height of the status bar.
            // On its side the screen is too low for words under the circle: they go beside it.
            let isWide = proxy.size.width > proxy.size.height * 1.2
            let centre = isWide
                ? CGPoint(x: proxy.size.width * 0.32, y: proxy.size.height / 2)
                : CGPoint(x: proxy.size.width / 2, y: proxy.size.height * 0.40)
            ZStack {
                Paint.night.color
                if showsCamera {
                    HaloCameraPreview(scanner: scanner, reticle: centre, radius: diameter / 2)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
                // Everything but the reticle is dimmed, so the eye goes where the camera should.
                Rectangle()
                    .fill(.black.opacity(showsCamera ? 0.62 : 0))
                    .mask {
                        Rectangle()
                            .overlay {
                                Circle().frame(width: diameter, height: diameter).position(centre).blendMode(.destinationOut)
                            }
                            .compositingGroup()
                    }
                    .allowsHitTesting(false)

                if isOpening {
                    HaloView(message: nil, transmitting: false, resting: restingPalette)
                        .frame(width: diameter / 0.75 * 0.94, height: diameter / 0.75 * 0.94)
                        .position(centre)
                        .transition(reduceMotion ? .opacity : .asymmetric(
                            insertion: .scale(scale: 0.86).combined(with: .opacity), removal: .scale(scale: 1.5).combined(with: .opacity)))
                        .accessibilityHidden(true)
                }

                if let scanned, !isFailed {
                    // The orb crosses over: it leaves the camera picture and lives in the circle, and turns into the check mark at the
                    // same moment as on the other screen (both start when the handshake ends).
                    HaloView(message: scanned, phase: isFinished ? .completed : .engaged, transmitting: false)
                        // The orb fills three quarters of its view; this makes it as large as the circle it was scanned in.
                        .frame(width: diameter / 0.75 * 0.94, height: diameter / 0.75 * 0.94)
                        .position(centre)
                        .transition(reduceMotion ? .opacity : .scale(scale: 1.12).combined(with: .opacity))
                }

                ProgressRing(collected: collected, needed: HaloScanner.needed, finished: isFinished, failed: isFailed)
                    .frame(width: diameter + 26, height: diameter + 26)
                    .position(centre)
                    // The particles draw their own ring on success.
                    .opacity(isFinished ? 0 : 1)
                    .animation(reduceMotion ? nil : .spring(duration: 0.35), value: collected)
                    .animation(.easeOut(duration: 0.3), value: isFinished)
                    .accessibilityHidden(true)

                VStack(spacing: 10) {
                    // Starts at a fixed place under the circle, so the title does not jump when the lines below it come and go.
                    if !isWide { Spacer().frame(height: centre.y + diameter / 2 + 36) }
                    Text(title)
                        .type(.title)
                        .multilineTextAlignment(.center)
                        .contentTransition(.opacity)
                    if !detail.isEmpty {
                        Text(detail)
                            .type(.body, .inkSoft)
                            .multilineTextAlignment(.center)
                            .minimumScaleFactor(0.8)
                    }
                    actions
                        .padding(.top, 10)
                    if !isWide { Spacer(minLength: 0) }
                }
                .padding(.horizontal, 32)
                .padding(.bottom, isWide ? 0 : 40)
                .frame(maxWidth: isWide ? proxy.size.width * 0.42 : 520)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isWide ? .trailing : .top)
                .padding(.trailing, isWide ? 40 : 0)
                .animation(.easeInOut(duration: 0.25), value: stage)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: scanned)
            .animation(Motion.when(reduceMotion, .easeInOut(duration: 0.55)), value: isOpening)
            .animation(.easeOut(duration: 0.4), value: showsCamera)
        }
        .ignoresSafeArea()
        // Outside `ignoresSafeArea`, so it stays clear of the status bar and the notch.
        .overlay(alignment: .topLeading) {
            Button { finish() } label: { IconView(.close) }
                .buttonStyle(RoundStyle())
                .accessibilityLabel("Close")
                .padding(.leading, 16)
                .padding(.top, 8)
        }
        .alwaysDark()
        .preferredColorScheme(.dark)
        .task { await run() }
        .onDisappear { scanner.stop() }
        .sensoryFeedback(.impact(weight: .light), trigger: collected)
        .sensoryFeedback(.success, trigger: isFinished) { _, finished in finished }
        // Everything the title says matters to someone who cannot see the picture: how to aim, that the Mac is asking, how it ended.
        .onChange(of: title) { _, text in AccessibilityNotification.Announcement(text).post() }
        .sensoryFeedback(.error, trigger: isFailed) { _, failed in failed }
    }

    // MARK: State in words


    private var showsCamera: Bool {
        guard !isOpening else { return false }
        return switch stage {
        case .searching, .reading: true
        default: false
        }
    }

    private var collected: Int {
        switch stage {
        case .reading(let count): count
        case .connecting, .approving, .done: HaloScanner.needed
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
        if showsCamera {
            switch misplaced {
            case .offCentre?: return String(localized: "Move the orb into the circle")
            case .tooClose?: return String(localized: "Move back until the orb fits the circle")
            default: if moveCloser { return String(localized: "Move closer and keep the orb in view") }
            }
        }
        return switch stage {
        case .starting, .searching: String(localized: "Put the orb inside the circle")
        case .reading: String(localized: "Hold still…")
        case .connecting: String(localized: "Connecting…")
        case .approving: String(localized: "Approve on your Mac")
        case .done(let text): text
        case .failed: String(localized: "Pairing didn't finish")
        case .cameraDenied: String(localized: "Camera access is off")
        case .cameraUnavailable: String(localized: "No camera available")
        }
    }

    private var detail: String {
        switch stage {
        case .connecting, .done, .reading, .approving, .cameraDenied, .cameraUnavailable: ""
        case .starting, .searching:
            // Where the orb is: without this there is nothing to point the camera at.
            if let appMode {
                String(localized: "In Screon on “\(appMode.computerName)”, choose Pair a device.")
            } else {
                String(localized: "In Screon on your Mac, choose Pair a device.")
            }
        case .failed(let reason): reason
        }
    }

    @ViewBuilder private var actions: some View {
        VStack(spacing: 8) {
            switch stage {
            case .failed:
                Button("Scan again") { Task { await rescan() } }.buttonStyle(ActionStyle())
            case .cameraDenied:
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                }
                .buttonStyle(ActionStyle())
            case .done:
                Button("Continue") { finish() }.buttonStyle(ActionStyle())
            default:
                EmptyView()
            }
            if appMode != nil, offersOtherWay {
                Button("Pair without the camera") {
                    outcome = .withoutCamera
                    finish()
                }
                .buttonStyle(ActionStyle(.plain))
                .accessibilityIdentifier("pairing-without-camera")
            } else if stage == .cameraDenied || stage == .cameraUnavailable {
                Button("Enter an address") {
                    outcome = .withoutCamera
                    finish()
                }
                .buttonStyle(ActionStyle(stage == .cameraDenied ? .plain : .primary))
            }
        }
    }

    private var offersOtherWay: Bool {
        switch stage {
        case .starting, .searching, .failed, .cameraDenied, .cameraUnavailable: true
        default: false
        }
    }

    // MARK: Flow

    private func finish() {
        scanner.stop()
        onFinish(outcome)
    }

    private func rescan() async {
        moveCloser = false
        misplaced = nil
        scanned = nil
        scanner.reset()
        stage = .searching
        await run()
    }

    private func run() async {
        let opened = ContinuousClock.now
        do {
            try await scanner.start()
        } catch HaloCameraScanner.Failure.notAuthorized {
            stage = .cameraDenied
            return
        } catch {
            stage = .cameraUnavailable
            return
        }
        if isOpening {
            // Long enough to be seen as an orb that opens, short enough not to be waited for: the camera needs most of it anyway.
            try? await Task.sleep(until: opened + .seconds(reduceMotion ? 0.3 : 0.9))
            isOpening = false
        }
        if stage == .starting { stage = .searching }
        for await status in scanner.statuses {
            moveCloser = status.moveCloser
            misplaced = status.misplaced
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
        scanned = message
        stage = .connecting
        do {
            let identity = try DeviceIdentity.loadOrCreate()
            switch message.role {
            case .device where appMode != nil:
                stage = .failed(String(localized: "That orb belongs to an iPhone or iPad. Scan the one on your Mac."))
            case .mac where appMode != nil:
                guard let appMode else { return }
                let paired = try await LinkClient.pair(
                    using: message, identity: identity, name: LinkedMac.deviceName, request: .appModeInvitation
                )
                let invitation = try await LinkBlob.receive(from: paired.stream, maxLength: LinkBlob.maxInvitationLength)
                await paired.stream.close()
                stage = .approving
                do {
                    try await appMode.finish(String(decoding: invitation, as: UTF8.self))
                } catch {
                    stage = .failed(appMode.message(error))
                    return
                }
                outcome = .appModeReady
                stage = .done(String(localized: "Paired with \(paired.peer.name)"))
            case .mac:
                let paired = try await LinkClient.pair(
                    using: message, identity: identity, name: LinkedMac.deviceName, request: .remoteControl
                )
                outcome = .pairedMac(publicKey: paired.peer.publicKey, name: paired.peer.name)
                // First the picture, then the housekeeping: the Mac's animation starts at this very moment.
                stage = .done(String(localized: "Paired with \(paired.peer.name)"))
                // This connection existed only to pair. The session opens its own when the user signs in.
                await paired.stream.close()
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
        if failed { return Paint.dangerDot.color }
        // Neutral, so the orb is the only thing with a colour.
        return index < collected || finished ? .white : .white.opacity(collected == 0 ? 0.30 : 0.18)
    }
}
