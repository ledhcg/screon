import ConnectionKit
import DesignKit
import RemoteDisplay
import SessionKit
import SwiftUI

/// Settings of the app: how it looks, and the networks it uses.
struct SettingsView: View {
    @AppStorage(NetworkPreferences.useTailscaleKey) private var useTailscale = true
    @AppStorage(ThemeChoice.key) private var theme = ThemeChoice.system.rawValue
    private let monitor = NetworkMonitor.shared
    private let tailnet = TailnetDirectory.shared
    @State private var pointer = AppPointer.shared.style
    @State private var token = ""
    @State private var tokenError: String?
    @State private var isReplacing = false

    private var isTokenEmpty: Bool { token.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 24) {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle("Appearance")
                Segments($theme, [
                    Option(ThemeChoice.system.rawValue, "System"), Option(ThemeChoice.light.rawValue, "Light"), Option(ThemeChoice.dark.rawValue, "Dark"),
                ])
            }
            if UIDevice.current.userInterfaceIdiom == .pad {
                Panel {
                    ChoiceRow("Pointer", icon: .pointer, selection: $pointer, options: CursorStyle.allCases.map { Option($0, $0 == .mac ? "iPad pointer" : $0.title) })
                }
                .onChange(of: pointer) { _, style in AppPointer.shared.style = style }
            }
            Panel("Network") {
                ValueRow("Status", icon: monitor.snapshot.isOnline ? .network : .offline, value: linkDescription).accessibilityIdentifier("network-status")
                SwitchRow("Use Tailscale", icon: .shield, isOn: $useTailscale).accessibilityIdentifier("use-tailscale")
                if useTailscale {
                    ValueRow("Tailscale address", icon: .devices, value: monitor.snapshot.tailscaleAddress
                        ?? (monitor.snapshot.usesTailscale ? String(localized: "Connected") : String(localized: "Not connected")))
                        .accessibilityIdentifier("tailscale-status")
                }
            }
            if useTailscale { tailnetToken }
            Text(verbatim: "Screon \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                .type(.caption, .inkFaint)
        }
        .animation(Motion.surface, value: useTailscale)
        .animation(Motion.surface, value: tailnet.hasToken)
        // A token that was typed but not saved yet is saved now, so closing the sheet never throws it away.
        .onDisappear { if !isTokenEmpty { saveToken() } }
    }

    /// The token that lets Screon list the Macs of a tailnet.
    @ViewBuilder private var tailnetToken: some View {
        if tailnet.hasToken, !isReplacing {
            Panel("Macs on your tailnet") {
                // Its last characters only: enough to know which one it is.
                ValueRow("Access token", icon: .key, value: tailnet.maskedToken ?? "").accessibilityIdentifier("tailscale-token-saved")
                ValueRow("Devices", icon: .stack, value: tailnetStatus).accessibilityIdentifier("tailnet-status")
                ActionRow("Check again", icon: .refresh) { tailnet.refresh(force: true) }
                    .disabled(tailnet.status == .loading)
                    .accessibilityIdentifier("tailscale-token-check")
                ActionRow("Replace", icon: .edit) { isReplacing = true }.accessibilityIdentifier("tailscale-token-replace")
                ActionRow("Remove", icon: .trash, isDanger: true) { removeToken() }
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle("Macs on your tailnet")
                Field("Tailscale access token", text: $token, prompt: "tskey-api-…", icon: .key, isSecret: true, error: tokenError)
                    .textContentType(.password)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .onSubmit(saveToken)
                    .accessibilityIdentifier("tailscale-token")
                // What someone should know before pasting a key to their network.
                Text("Stays in this device's Keychain and is sent only to Tailscale.").type(.caption, .inkSoft)
                HStack(spacing: 10) {
                    if isReplacing {
                        Button("Cancel") {
                            token = ""
                            isReplacing = false
                        }
                        .buttonStyle(ActionStyle(.quiet, isWide: true))
                    }
                    Button("Save", action: saveToken)
                        .buttonStyle(ActionStyle(isWide: true))
                        .disabled(isTokenEmpty)
                        .accessibilityIdentifier("tailscale-token-save")
                }
            }
        }
    }

    private var tailnetStatus: String {
        switch tailnet.status {
        case .notConfigured, .idle:
            monitor.snapshot.usesTailscale ? String(localized: "Waiting") : String(localized: "Tailscale is not connected")
        case .loading: String(localized: "Loading…")
        case .loaded: String(localized: "\(tailnet.devices.count) devices")
        case .failed(.unauthorized): String(localized: "Token not accepted")
        case .failed(.unexpectedResponse): String(localized: "Unexpected answer")
        case .failed(.network): String(localized: "Couldn't reach Tailscale")
        }
    }

    private func saveToken() {
        do {
            try tailnet.setToken(token)
            token = ""
            tokenError = nil
            isReplacing = false
            Haptics.success()
        } catch {
            tokenError = String(localized: "Couldn't save: \(error.localizedDescription)")
        }
    }

    private func removeToken() {
        do {
            try tailnet.setToken("")
            tokenError = nil
        } catch {
            tokenError = String(localized: "Couldn't remove: \(error.localizedDescription)")
        }
    }

    private var linkDescription: String {
        let snapshot = monitor.snapshot
        guard snapshot.isOnline else { return String(localized: "Offline") }
        switch snapshot.link {
        case .wifi: return String(localized: "Wi-Fi")
        case .cellular: return String(localized: "Mobile data")
        case .wired: return String(localized: "Wired network")
        case .other, .none: return String(localized: "Online")
        }
    }
}
