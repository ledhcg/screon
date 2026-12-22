import AppKit
import DesignKit
import HaloDisplay
import OpticalLink
import SwiftUI

/// The pairing window: an orb on near-black, one sentence, and what can be done. The same window compares six digits for a device
/// without a usable camera.
struct PairingView: View {
    let model: HelperModel
    /// The colours of the orb before the first code, which brings its own: new ones each time the window opens.
    @State private var resting = OrbPalette.allCases.randomElement() ?? .glacierGold

    private var link: ScreenLink { model.link }

    var body: some View {
        VStack(spacing: 0) {
            if model.digits == .off { orb } else { DigitPairingView(model: model) }
        }
        .frame(width: 460, height: 684)
        .background { Paint.night.color.ignoresSafeArea() }
        .alwaysDark()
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
        HaloView(message: link.orb, phase: phase, transmitting: link.isTransmitting, resting: resting)
            .frame(width: 440, height: 440)
            .opacity(isUnavailable ? 0.25 : 1)
            // The globe fills three quarters of its view; the rest is room for the burst and may lie under the words.
            .padding(.top, 2)
            .padding(.bottom, -12)

        VStack(spacing: 8) {
            Text(title).type(.title).accessibilityAddTraits(.isHeader)
            if let advice { Text(advice).type(.body, .inkSoft) }
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 40)
        .frame(minHeight: 74, alignment: .top)
        // The old words leave before the new ones arrive: two sentences on top of each other cannot be read.
        .id(stageID)
        .transition(.asymmetric(insertion: .opacity.animation(Motion.fade.delay(0.12)), removal: .opacity.animation(Motion.fade)))
        .animation(Motion.fade, value: link.pairing)

        newCode
            .opacity(isWaiting ? 1 : 0)
            .allowsHitTesting(isWaiting)
            .accessibilityHidden(!isWaiting)
            .animation(Motion.fade, value: isWaiting)
        Spacer(minLength: 8)
        if link.screenSharing == .off, !isPaired { screenSharingNotice }
        footer
    }

    private var isWaiting: Bool { stageID == 0 }

    private var newCode: some View {
        Button { Task { await link.refreshCode() } } label: { IconView(.refresh, size: 17) }
            .buttonStyle(RoundStyle(size: 36))
            .keyboardShortcut("r")
            .help("New code")
            .accessibilityLabel("New code")
            .padding(.top, 6)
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
        default: "Scan the orb with Screon on your iPhone or iPad"
        }
    }

    /// What went wrong and what to do about it.
    private var advice: LocalizedStringKey? {
        switch link.pairing {
        case .declined: "The request was refused or ran out of time."
        case .unavailable: "Check that Screon may use the local network, then try again."
        default: nil
        }
    }

    private var screenSharingNotice: some View {
        Banner(Text("Screen Sharing is off."), icon: .alert, paint: .warning) {
            Button("Turn on") { model.openSettings(.sharing) }.buttonStyle(ActionStyle(.quiet))
        }
        .padding(.bottom, 14)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            switch link.pairing {
            case .paired:
                if link.lastPaired != nil {
                    Button("Undo") { model.undoLastPairing() }.buttonStyle(ActionStyle(.quiet))
                }
                Spacer()
                Button("Pair another") { model.beginPairing() }.buttonStyle(ActionStyle(.quiet))
                Button("Done") { model.windows.close(id: WindowID.pairing) }
                    .buttonStyle(ActionStyle())
                    .keyboardShortcut(.defaultAction)
            case .declined, .unavailable:
                Spacer()
                Button("Close") { model.windows.close(id: WindowID.pairing) }
                    .buttonStyle(ActionStyle(.quiet))
                    .keyboardShortcut(.cancelAction)
                Button("Try again") { model.beginPairing() }
                    .buttonStyle(ActionStyle())
                    .keyboardShortcut(.defaultAction)
            default:
                Button("No camera?") { model.beginDigitPairing() }
                    .buttonStyle(ActionStyle(.quiet))
                    .disabled(!model.status.isRunning)
                    .help(model.status.isRunning ? "" : "App Mode has to be running for this.")
                Spacer()
                Button("Cancel") { model.windows.close(id: WindowID.pairing) }
                    .buttonStyle(ActionStyle(.quiet))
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
                EmptyState("Pair without a camera", icon: .digits, message: Text("Enter this address in Screon on your iPhone or iPad.")) { EmptyView() }
                address
                Countdown(expiry: expiry)
            case .paired(let name):
                EmptyState("Paired with \(name)", icon: .check) { EmptyView() }
            case .expired, .off:
                EmptyState("Time ran out", icon: .clock) { EmptyView() }
            }
            Spacer()
            HStack(spacing: 10) {
                if case .paired = model.digits {
                    Spacer()
                    Button("Done") { model.windows.close(id: WindowID.pairing) }
                        .buttonStyle(ActionStyle())
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Use the orb") { model.beginPairing() }.buttonStyle(ActionStyle(.quiet))
                    Spacer()
                    Button("Cancel") { model.windows.close(id: WindowID.pairing) }
                        .buttonStyle(ActionStyle(.quiet))
                        .keyboardShortcut(.cancelAction)
                    if model.digits == .expired {
                        Button("Try again") { model.beginDigitPairing() }
                            .buttonStyle(ActionStyle())
                            .keyboardShortcut(.defaultAction)
                    }
                }
            }
        }
        .padding(.horizontal, 28)
        .padding(.bottom, 24)
    }

    @ViewBuilder private var address: some View {
        if let address = model.pairingAddress {
            Panel {
                ForEach(address.hosts, id: \.self) { host in
                    line(HostHints.isCarrierGradeNAT(host) ? "VPN address" : host.hasSuffix(".local") ? "Name" : "Address", host)
                }
                line("Port", String(address.port))
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("pairing-address")
        } else {
            Banner(Text("This Mac has no network address yet. Connect it to a network."), icon: .offline, paint: .warning)
        }
    }

    private func line(_ label: LocalizedStringKey, _ value: String) -> some View {
        Row(label) { Text(verbatim: value).type(.mono).lineLimit(1).truncationMode(.middle).textSelection(.enabled) }
    }
}

private struct Countdown: View {
    let expiry: Date

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let remaining = max(0, Int(expiry.timeIntervalSince(context.date).rounded(.up)))
            Text("Expires in \(remaining / 60):\(String(format: "%02d", remaining % 60))")
                .type(.caption, .inkSoft).monospacedDigit()
        }
    }
}
