import AppKit
import HaloDisplay
import OpticalLink
import SwiftUI

/// The pairing window: a halo on black, one sentence, and what happens next.
struct PairingWindow: View {
    static let id = "pair"

    let model: HelperModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var checkmark = 0.0

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                HaloView(message: message, phase: phase)
                    .frame(width: 380, height: 380)
                if isPaired {
                    Checkmark()
                        .trim(from: 0, to: checkmark)
                        .stroke(Color(red: 0.62, green: 0.94, blue: 0.78), style: StrokeStyle(lineWidth: 9, lineCap: .round, lineJoin: .round))
                        .frame(width: 84, height: 84)
                        .shadow(color: Color(red: 0.62, green: 0.94, blue: 0.78).opacity(0.6), radius: 14)
                        .accessibilityHidden(true)
                }
            }
            .padding(.top, 34)

            VStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .multilineTextAlignment(.center)
                    .contentTransition(.opacity)
                Text(subtitle)
                    .font(.system(size: 13.5))
                    .foregroundStyle(.white.opacity(0.62))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
            }
            .padding(.horizontal, 44)
            .padding(.top, 6)
            .animation(.easeInOut(duration: 0.35), value: model.pairing)

            Spacer(minLength: 18)

            if model.screenSharing == .off, !isPaired {
                screenSharingNotice
            }
            footer
        }
        .frame(width: 460, height: 640)
        .foregroundStyle(.white)
        .background(
            RadialGradient(
                colors: [Color(red: 0.055, green: 0.085, blue: 0.115), Color(red: 0.016, green: 0.024, blue: 0.035)],
                center: UnitPoint(x: 0.5, y: 0.36), startRadius: 20, endRadius: 520
            )
        )
        .preferredColorScheme(.dark)
        .task { await model.beginPairing() }
        .onDisappear { Task { await model.endPairing() } }
        .onChange(of: isPaired) { _, paired in
            if paired {
                NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
                    .announcement: title, .priority: NSAccessibilityPriorityLevel.high.rawValue,
                ])
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.55).delay(0.35)) { checkmark = 1 }
            } else {
                checkmark = 0
            }
        }
    }

    // MARK: State

    private var message: PairingMessage? {
        switch model.pairing {
        case .showing(let message), .engaged(let message): message
        default: nil
        }
    }

    private var phase: HaloPhase {
        switch model.pairing {
        case .engaged: .engaged
        case .paired: .completed
        default: .waiting
        }
    }

    private var isPaired: Bool {
        if case .paired = model.pairing { return true }
        return false
    }

    private var title: LocalizedStringKey {
        switch model.pairing {
        case .paired(let name): "Paired with \(name)"
        case .engaged: "Connecting…"
        default: "Point your iPhone or iPad at the halo"
        }
    }

    private var subtitle: LocalizedStringKey {
        switch model.pairing {
        case .paired: "This device can now reach your Mac through an encrypted connection. It will still ask for your Mac account password."
        case .engaged: "Keep the device nearby for a moment."
        default: "In Screon, tap Scan a Mac and hold the camera over this window."
        }
    }

    // MARK: Pieces

    private var screenSharingNotice: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.yellow)
            VStack(alignment: .leading, spacing: 6) {
                Text("Screen Sharing is off on this Mac. Pairing works, but there is nothing to connect to until you turn it on.")
                    .font(.system(size: 12.5))
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open Sharing Settings") {
                    if let url = URL(string: "x-apple.systempreferences:com.apple.Sharing-Settings.extension") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(.link)
                .font(.system(size: 12.5, weight: .medium))
            }
        }
        .padding(12)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 28)
        .padding(.bottom, 12)
    }

    @ViewBuilder private var footer: some View {
        HStack(spacing: 12) {
            if isPaired {
                Button("Undo") { Task { await model.undoLastPairing() } }
                    .buttonStyle(QuietButtonStyle())
                Button("Pair Another") { Task { await model.pairAnother() } }
                    .buttonStyle(QuietButtonStyle())
                Button("Done") { dismiss() }
                    .buttonStyle(QuietButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
            } else {
                Text("The halo changes every minute and works once.")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.4))
                Spacer()
                Button("Cancel") { dismiss() }
                    .buttonStyle(QuietButtonStyle())
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 24)
    }
}

private struct Checkmark: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.12, y: rect.minY + rect.height * 0.54))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.40, y: rect.minY + rect.height * 0.80))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.90, y: rect.minY + rect.height * 0.22))
        return path
    }
}

struct QuietButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .foregroundStyle(prominent ? Color.black : Color.white)
            .background(
                prominent ? AnyShapeStyle(Color(red: 0.38, green: 0.83, blue: 0.87)) : AnyShapeStyle(Color.white.opacity(0.1)),
                in: Capsule()
            )
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}
