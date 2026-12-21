import LinkKit
import SwiftUI

/// What the menu bar icon opens: the state of the helper, the paired devices, and the way into pairing.
struct MenuPanel: View {
    let model: HelperModel
    @Environment(\.openWindow) private var openWindow
    @State private var confirmingRemoval: TrustedPeer?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let failure = model.startFailure {
                Label(failure, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Divider()
            devices
            Divider()
            HStack {
                Button {
                    NSApp.activate(ignoringOtherApps: true)
                    openWindow(id: PairingWindow.id)
                } label: {
                    Label("Pair a Device…", systemImage: "plus.viewfinder")
                }
                .buttonStyle(.borderedProminent)
                .disabled(model.startFailure != nil)
                Spacer()
                Button("Quit") { NSApp.terminate(nil) }
                    .keyboardShortcut("q")
            }
        }
        .padding(16)
        .frame(width: 320)
        .task { await model.checkScreenSharing() }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            Circle()
                .fill(statusColor)
                .frame(width: 9, height: 9)
                .padding(.top, 5)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Screon Link").font(.headline)
                Text(statusText)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var statusColor: Color {
        if model.activeSessions > 0 { return .green }
        return model.screenSharing == .off ? .orange : .secondary
    }

    private var statusText: LocalizedStringKey {
        if model.activeSessions > 0 { return "A paired device is controlling this Mac." }
        switch model.screenSharing {
        case .off: return "Screen Sharing is off. Turn it on in System Settings › General › Sharing."
        default: return "Ready for your paired devices."
        }
    }

    @ViewBuilder private var devices: some View {
        if model.devices.isEmpty {
            Text("No paired devices yet.")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Paired devices")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                ForEach(model.devices) { device in
                    HStack {
                        Image(systemName: "iphone")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(device.name.isEmpty ? String(localized: "Unnamed device") : device.name)
                            Text(device.addedAt, format: .dateTime.day().month().year())
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Remove") { confirmingRemoval = device }
                            .buttonStyle(.borderless)
                            .foregroundStyle(.red)
                    }
                }
            }
            .confirmationDialog(
                "Remove this device?", isPresented: Binding(get: { confirmingRemoval != nil }, set: { if !$0 { confirmingRemoval = nil } }),
                presenting: confirmingRemoval
            ) { device in
                Button("Remove", role: .destructive) { Task { await model.remove(device) } }
            } message: { device in
                Text("\(device.name) will have to scan a new halo before it can reach this Mac again.")
            }
        }
    }
}
