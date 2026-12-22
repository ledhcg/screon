import AppKit
import SwiftUI

/// What the menu bar icon opens: is everything well, who is connected, and the way to everything else. Settings live in the main window.
struct MenuView: View {
    let model: HelperModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header.padding(14)
            Divider()
            content.padding(14)
            Divider()
            VStack(spacing: 1) {
                MenuRow("Open Screon", systemImage: "macwindow", shortcut: "o") { leave { model.showMain() } }
                MenuRow("Settings…", systemImage: "gearshape", shortcut: ",") { leave { model.showMain(.settings) } }
                MenuRow("Quit Screon", systemImage: "power", shortcut: "q") { NSApp.terminate(nil) }
            }
            .padding(6)
        }
        .frame(width: 320)
        .onAppear { model.uiVisible(true, key: "menu") }
        .onDisappear { model.uiVisible(false, key: "menu") }
    }

    private func leave(_ action: () -> Void) {
        dismiss()
        action()
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Screon").font(.headline)
                HStack(spacing: 6) {
                    StatusDot(level: model.summary.level)
                    Text(model.summary.text).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
            }
            Spacer()
            Button { leave { model.beginPairing() } } label: { Label("Pair", systemImage: "plus") }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .keyboardShortcut("n")
                .help("Pair a Device")
        }
    }

    /// Says what is wrong, most limiting first.
    private var attention: LocalizedStringKey {
        if model.startError != nil || !model.link.isListening { return "Screon could not start completely." }
        if !model.permissions.allGranted { return "App Mode needs permissions." }
        if model.link.screenSharing == .off { return "Screen Sharing is off." }
        return "Something needs your attention"
    }

    @ViewBuilder private var content: some View {
        let connected = model.devices.filter(\.isConnected)
        VStack(alignment: .leading, spacing: 10) {
            if model.needsAttention {
                Button { leave { model.showMain(model.permissions.allGranted ? .overview : .permissions) } } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
                        Text(attention).multilineTextAlignment(.leading)
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").foregroundStyle(.secondary).accessibilityHidden(true)
                    }
                    .font(.callout)
                    .padding(8)
                    .background(.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if connected.isEmpty {
                Text(model.devices.isEmpty ? "No device is paired yet." : "No device is connected.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(connected) { device in
                HStack(spacing: 8) {
                    Image(systemName: device.symbol).foregroundStyle(.green).accessibilityHidden(true)
                    Text(device.displayName).lineLimit(1)
                    Spacer()
                    Button("Disconnect") { model.disconnect(device) }.controlSize(.small)
                }
            }
            if connected.count > 1 {
                Button("Disconnect All") { model.disconnectAll() }.controlSize(.small)
            }
        }
    }
}

/// A full-width row that lights up under the pointer, like a menu item.
private struct MenuRow: View {
    let title: LocalizedStringKey
    let systemImage: String
    let shortcut: Character
    let action: () -> Void
    @State private var hovering = false
    @FocusState private var focused: Bool

    init(_ title: LocalizedStringKey, systemImage: String, shortcut: Character, action: @escaping () -> Void) {
        self.title = title
        self.systemImage = systemImage
        self.shortcut = shortcut
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage).frame(width: 18).foregroundStyle(.secondary).accessibilityHidden(true)
                Text(title)
                Spacer()
                Text(verbatim: "⌘\(shortcut.uppercased())").foregroundStyle(.secondary).accessibilityHidden(true)
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(
                hovering || focused ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focused)
        .keyboardShortcut(KeyEquivalent(shortcut))
        .onHover { hovering = $0 }
    }
}
