import AppKit
import HaloDisplay
import SwiftUI

/// The pairing window: an orb on near-black, one sentence, and what happens next. The same window compares six digits for a device
/// without a usable camera.
struct PairingView: View {
    let model: HelperModel

    private var link: ScreenLink { model.link }

    var body: some View {
        VStack(spacing: 0) {
            if model.digits == .off { orb } else { DigitPairingView(model: model) }
        }
        .frame(width: 460, height: 684)
        .foregroundStyle(.white)
        .background(Style.night.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onChange(of: link.pairing) { _, now in
            switch now {
            case .paired: announce(String(localized: "Pairing finished."))
            case .approving: announce(String(localized: "Approve this device"))
            case .declined: announce(String(localized: "Nothing was paired"))
            case .unavailable: announce(String(localized: "Pairing could not start"))
            default: break
            }
        }
        .onChange(of: model.digits) { _, now in
            switch now {
            case .paired: announce(String(localized: "Pairing finished."))
            case .expired: announce(String(localized: "Time ran out"))
            default: break
            }
        }
    }

    private func announce(_ text: String) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
            .announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue,
        ])
    }

    // MARK: Orb

    @ViewBuilder private var orb: some View {
        HaloView(message: link.orb, phase: phase, transmitting: link.isTransmitting, resting: model.orbPalette ?? .glacierGold)
            .frame(width: 440, height: 440)
            .background {
                RadialGradient(colors: [Style.mint.opacity(isPaired ? 0.16 : 0), .clear], center: .center, startRadius: 0, endRadius: 215)
                    .animation(.easeOut(duration: 1.2), value: isPaired)
            }
            .opacity(isUnavailable ? 0.25 : 1)
            // The globe fills three quarters of its view; the rest is room for the burst and may lie under the words.
            .padding(.top, 2)
            .padding(.bottom, -12)

        VStack(spacing: 8) {
            Text(title)
                .font(.system(size: 22, weight: .semibold, design: .rounded))
            Text(subtitle)
                .font(.system(size: 13.5))
                .foregroundStyle(.white.opacity(0.7))
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 40)
        .frame(minHeight: 74, alignment: .top)
        // The old words leave before the new ones arrive: two sentences on top of each other cannot be read.
        .id(stageID)
        .transition(.asymmetric(
            insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.12)), removal: .opacity.animation(.easeIn(duration: 0.1))))
        .animation(.default, value: link.pairing)

        colours
            .opacity(isWaiting ? 1 : 0)
            .allowsHitTesting(isWaiting)
            .accessibilityHidden(!isWaiting)
            .animation(.easeOut(duration: 0.2), value: isWaiting)
        Spacer(minLength: 8)
        if link.screenSharing == .off, !isPaired { screenSharingNotice }
        footer
    }

    private var isWaiting: Bool { stageID == 0 }

    private var colours: some View {
        HStack(spacing: 6) {
            OrbPalettePicker(selection: Binding(get: { model.orbPalette }, set: { model.orbPalette = $0 })) { $0.title }
            Button { Task { await link.refreshCode() } } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.8))
                    .frame(width: 32, height: 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut("r")
            .help("New code")
            .accessibilityLabel("New code")
        }
        .padding(.top, 10)
    }

    /// Changes with the words, not with every new code.
    private var stageID: Int {
        switch link.pairing {
        case .off, .preparing, .showing: 0
        case .engaged: 1
        case .approving: 2
        case .paired: 3
        case .declined: 4
        case .unavailable: 5
        }
    }

    private var phase: HaloPhase {
        switch link.pairing {
        case .engaged, .approving: .engaged
        case .paired: .completed
        default: .waiting
        }
    }

    private var isPaired: Bool {
        if case .paired = link.pairing { return true }
        return false
    }

    private var isUnavailable: Bool { link.pairing == .unavailable || link.pairing == .declined }

    private var title: LocalizedStringKey {
        switch link.pairing {
        case .paired(let name): name.isEmpty ? "Pairing finished." : "Paired with \(name)"
        case .engaged: "Connecting…"
        case .approving(let name): name.isEmpty ? "Approve this device" : "Approve \(name)"
        case .declined: "Nothing was paired"
        case .unavailable: "Pairing could not start"
        default: "Point your iPhone or iPad at the orb"
        }
    }

    private var subtitle: LocalizedStringKey {
        switch link.pairing {
        case .paired: "Everything it sends travels encrypted. Screen Sharing will still ask for your Mac account password."
        case .engaged: "Keep the device nearby for a moment."
        case .approving: "It wants to open this Mac's apps. Answer the question on this screen."
        case .declined: "The request was refused or ran out of time."
        case .unavailable: "Check that Screon may use the local network, then try again."
        default: "In Screon on your device, tap Scan an Orb and fit the orb into the circle."
        }
    }

    private var screenSharingNotice: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Screen Sharing is off, so there is no screen to show yet.")
                    .fixedSize(horizontal: false, vertical: true)
                Button("Open Sharing Settings") { model.openSettings(.sharing) }
                    .buttonStyle(.link)
            }
            .font(.system(size: 12.5))
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 28)
        .padding(.bottom, 14)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            switch link.pairing {
            case .paired:
                if link.lastPaired != nil {
                    Button("Undo") { model.undoLastPairing() }.buttonStyle(QuietButtonStyle())
                }
                Spacer()
                Button("Pair Another") { model.beginPairing() }.buttonStyle(QuietButtonStyle())
                Button("Done") { model.windows.close(id: WindowID.pairing) }
                    .buttonStyle(QuietButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
            case .declined, .unavailable:
                Spacer()
                Button("Close") { model.windows.close(id: WindowID.pairing) }
                    .buttonStyle(QuietButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button("Try Again") { model.beginPairing() }
                    .buttonStyle(QuietButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
            default:
                Button("No camera?") { model.beginDigitPairing() }
                    .buttonStyle(QuietButtonStyle())
                    .disabled(!model.status.isRunning)
                    .help(model.status.isRunning ? "Compare six digits instead of scanning" : "App Mode has to be running for this.")
                Spacer()
                Button("Cancel") { model.windows.close(id: WindowID.pairing) }
                    .buttonStyle(QuietButtonStyle())
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 24)
    }
}

// MARK: - Six digits

/// Pairing for App Mode without a camera.
private struct DigitPairingView: View {
    let model: HelperModel

    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            switch model.digits {
            case .waiting(let expiry):
                icon("number", Style.cyan)
                heading("Pair without a camera", "On your iPhone or iPad, choose Set up App Mode, then Pair without the camera, and enter this address. Both screens then show six digits to compare.")
                address
                Countdown(expiry: expiry)
            case .paired(let name):
                icon("checkmark", Style.mint)
                heading("Paired with \(name)", "App Mode is ready on this device.")
            case .expired, .off:
                icon("clock.badge.exclamationmark", .orange)
                heading("Time ran out", "Start again when the device is at hand.")
            }
            Spacer()
            HStack(spacing: 10) {
                if case .paired = model.digits {
                    Spacer()
                    Button("Done") { model.windows.close(id: WindowID.pairing) }
                        .buttonStyle(QuietButtonStyle(prominent: true))
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Use the Orb") { model.beginPairing() }.buttonStyle(QuietButtonStyle())
                    Spacer()
                    Button("Cancel") { model.windows.close(id: WindowID.pairing) }
                        .buttonStyle(QuietButtonStyle())
                        .keyboardShortcut(.cancelAction)
                    if model.digits == .expired {
                        Button("Try Again") { model.beginDigitPairing() }
                            .buttonStyle(QuietButtonStyle(prominent: true))
                            .keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 24)
    }

    private func icon(_ name: String, _ color: Color) -> some View {
        Image(systemName: name)
            .font(.system(size: 40, weight: .medium))
            .foregroundStyle(color)
            .frame(width: 96, height: 96)
            .background(color.opacity(0.12), in: Circle())
            .accessibilityHidden(true)
    }

    private func heading(_ title: LocalizedStringKey, _ detail: LocalizedStringKey) -> some View {
        VStack(spacing: 8) {
            Text(title).font(.system(size: 22, weight: .semibold, design: .rounded))
            Text(detail).font(.system(size: 13.5)).foregroundStyle(.white.opacity(0.65))
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder private var address: some View {
        if let address = model.pairingAddress {
            VStack(spacing: 0) {
                ForEach(address.hosts, id: \.self) { host in
                    line(HostHints.isCarrierGradeNAT(host) ? "Address (VPN)" : "Address", host)
                    Divider().overlay(.white.opacity(0.1))
                }
                line("Port", String(address.port))
            }
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityIdentifier("pairing-address")
        } else {
            Label("This Mac has no network address yet. Connect it to a network.", systemImage: "wifi.slash")
                .font(.system(size: 13))
                .foregroundStyle(.orange)
        }
    }

    private func line(_ label: LocalizedStringKey, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.white.opacity(0.6))
            Spacer()
            Text(value).monospaced().textSelection(.enabled)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
    }
}

private struct Countdown: View {
    let expiry: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = max(0, Int(expiry.timeIntervalSince(context.date).rounded(.up)))
            Text("Expires in \(remaining / 60):\(String(format: "%02d", remaining % 60))")
                .font(.callout).monospacedDigit().foregroundStyle(.white.opacity(0.5))
        }
    }
}
