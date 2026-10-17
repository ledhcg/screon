import SwiftUI
import VisualCode

/// The "Pair New iPad" window: a QR code (camera pairing) or instructions for "Pair Without Camera" (six digits).
struct PairingView: View {
    let model: HelperModel
    /// The frames of the animated code for the code on screen; empty when the message does not fit (then the standard code shows).
    @State private var frames: [VisualCodeMatrix] = []
    @State private var showsStandardCode = false
    private var animated: Bool { !showsStandardCode && !frames.isEmpty }

    private static func makeFrames(for link: String) -> [VisualCodeMatrix] {
        (try? VisualCodeEncoder.frames(for: Data(link.utf8), sessionTag: .random(in: .min ... .max))) ?? []
    }

    var body: some View {
        VStack(spacing: 14) {
            switch model.pairing {
            case .idle:
                ProgressView()
            case .qr(let image, let link, let expiry):
                Text("Hold your iPhone or iPad up to the Mac").font(.title3.weight(.semibold)).multilineTextAlignment(.center)
                Text("Open Screon, then align this code with the viewfinder.").font(.callout).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                PairingStage(converge: 0, tile: animated ? Color(white: 0.055) : .white, corner: animated ? 0.1 : 0.2) {
                    if showsStandardCode, let image {
                        Image(nsImage: image)
                            .interpolation(.none)
                            .resizable()
                            .padding(12)
                            .accessibilityLabel(Text("Pairing code"))
                    } else if !frames.isEmpty {
                        VisualCodeView(frames: frames)
                    } else if let image {
                        Image(nsImage: image).interpolation(.none).resizable().padding(12)
                    }
                }
                .task(id: link) { frames = Self.makeFrames(for: link) }
                Countdown(expiry: expiry)
                AddressLine(model: model)
                Text("The code works once. Your Mac will ask you to confirm with Touch ID or your password.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            case .sas(let expiry):
                Image(systemName: "number.circle").font(.system(size: 40)).foregroundStyle(.tint).accessibilityHidden(true)
                Text("On your iPad, choose Pair Without Camera.").font(.headline)
                Text("Enter this address and port on the iPad. Six digits will then appear here and on the iPad. Confirm that they match.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                AddressLine(model: model)
                Countdown(expiry: expiry)
            case .paired(let name):
                PairingStage(converge: 1) {
                    Image(systemName: "checkmark.circle.fill").font(.system(size: 84)).foregroundStyle(.green).accessibilityHidden(true)
                }
                if name.isEmpty {
                    Text("iPad paired.").font(.headline)
                } else {
                    Text("Paired with “\(name)”.").font(.headline)
                }
            case .failed:
                Image(systemName: "clock.badge.exclamationmark").font(.system(size: 40)).foregroundStyle(.orange).accessibilityHidden(true)
                Text("The pairing code expired.").font(.headline)
            }
            HStack {
                if case .qr = model.pairing {
                    Button("Copy Link") { model.copyPairingLink() }
                        .help(Text("For an iPad that cannot scan: paste the link in Screon, Set up App Mode, Paste link."))
                    Button(showsStandardCode ? "Show Animated Code" : "Show Standard QR Code") { showsStandardCode.toggle() }
                        .help(Text("The standard QR code can be read by any camera app. The animated code is read by Screon."))
                    Button("New Code") { model.beginQRPairing() }
                } else if case .failed = model.pairing {
                    Button("New Code") { model.beginQRPairing() }
                    Button("Pair Without Camera") { model.beginSASPairing() }
                }
                Button("Close") { model.windows.close(id: WindowID.pairing) }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(width: 420)
        .background(Color.black)
        .preferredColorScheme(.dark)
    }
}

// MARK: - Stage

/// The look of pairing an Apple Watch: a cloud of tiny lights drifting round a glowing frame, with the code inside the frame. When the
/// pairing succeeds (`converge` 1) the cloud draws in and turns green.
private struct PairingStage<Content: View>: View {
    let converge: Double
    var tile: Color = .white
    /// Corner radius of the tile as a share of its side. The animated code needs a small one: its finder patterns sit near the corners.
    var corner: Double = 0.2
    @ViewBuilder var content: Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let side: CGFloat = 230

    var body: some View {
        ZStack {
            TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion)) { context in
                ParticleCloud(time: reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate, converge: converge)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)

            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduceMotion)) { context in
                let t = reduceMotion ? 0 : context.date.timeIntervalSinceReferenceDate
                ZStack {
                    RoundedRectangle(cornerRadius: side * corner, style: .continuous)
                        .fill(tile)
                        .frame(width: side, height: side)
                        .overlay(content.frame(width: side, height: side).clipShape(RoundedRectangle(cornerRadius: side * corner, style: .continuous)))
                    RoundedRectangle(cornerRadius: side * corner + 7, style: .continuous)
                        .strokeBorder(
                            AngularGradient(
                                colors: converge > 0.5 ? [.green, .mint, .green] : [.yellow, .orange, .yellow.opacity(0.3), .yellow],
                                center: .center, angle: .degrees(t * 90)),
                            lineWidth: 4
                        )
                        .frame(width: side + 14, height: side + 14)
                        .shadow(color: (converge > 0.5 ? Color.green : Color.yellow).opacity(0.55), radius: 10 + 4 * sin(t * 2))
                }
            }
        }
        .frame(width: 372, height: 300)
    }
}

/// About a thousand points circling the frame at their own speed, twinkling, in the blues, teals and violets of the watch's cloud.
private struct ParticleCloud: View {
    let time: TimeInterval
    let converge: Double

    private static let count = 1100

    /// A stable pseudo-random number in 0..<1 for particle `i` and quality `k`.
    private static func random(_ i: Int, _ k: Int) -> Double {
        let x = sin(Double(i) * 12.9898 + Double(k) * 78.233) * 43758.5453
        return x - floor(x)
    }

    var body: some View {
        Canvas { context, size in
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let reach = min(size.width, size.height) / 2
            let breath = 1 + 0.03 * sin(time * 1.3)
            for i in 0..<Self.count {
                let spread = 0.62 + 0.38 * Self.random(i, 1).squareRoot()
                let direction: Double = Self.random(i, 7) > 0.5 ? 1 : -1
                let speed = (0.08 + 0.3 * Self.random(i, 2)) * direction
                let angle = Self.random(i, 0) * 2 * .pi + speed * time
                let wobble = 1 + 0.05 * sin(time * 0.8 + Self.random(i, 6) * 2 * .pi)
                let radius = reach * spread * wobble * breath * (1 - 0.38 * converge)
                let point = CGPoint(x: center.x + cos(angle) * radius * 1.12, y: center.y + sin(angle) * radius * 0.92)
                let twinkle = 0.5 + 0.5 * sin(time * 2 + Self.random(i, 5) * 2 * .pi)
                let dot = 0.8 + 1.8 * Self.random(i, 3)
                let hue = converge > 0.5 ? 0.35 + 0.08 * Self.random(i, 4) : 0.47 + 0.33 * Self.random(i, 4)
                context.opacity = 0.25 + 0.7 * twinkle * (1.3 - spread)
                context.fill(
                    Path(ellipseIn: CGRect(x: point.x - dot / 2, y: point.y - dot / 2, width: dot, height: dot)),
                    with: .color(Color(hue: hue, saturation: 0.55, brightness: 1)))
            }
        }
    }
}

/// The Mac's address and port as the iPad needs them for "Pair with code".
private struct AddressLine: View {
    let model: HelperModel

    var body: some View {
        if let address = model.pairingAddress {
            VStack(alignment: .leading, spacing: 4) {
                LabeledContent("Address") {
                    VStack(alignment: .trailing, spacing: 2) {
                        ForEach(address.hosts, id: \.self) { host in
                            Text(host + (HostHints.isCarrierGradeNAT(host) ? "  (Tailscale / VPN)" : "")).textSelection(.enabled)
                        }
                    }
                }
                LabeledContent("Port") { Text(String(address.port)).textSelection(.enabled) }
            }
            .font(.callout.monospaced())
            .accessibilityIdentifier("pairing-address")
        }
    }
}

private struct Countdown: View {
    let expiry: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = max(0, Int(expiry.timeIntervalSince(context.date).rounded(.up)))
            Text("Expires in \(remaining / 60):\(String(format: "%02d", remaining % 60))")
                .font(.callout).monospacedDigit().foregroundStyle(.secondary)
        }
    }
}
