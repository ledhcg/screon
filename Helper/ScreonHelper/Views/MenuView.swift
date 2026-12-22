import AppKit
import DesignKit
import SwiftUI

/// What the menu bar icon opens: is everything well, who is connected, and the way to everything else. Settings live in the main window.
struct MenuView: View {
    let model: HelperModel
    @AppStorage(ThemeChoice.key) private var theme = ThemeChoice.system
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header.padding(.horizontal, 4)
            if model.needsAttention { attentionRow }
            devices
            VStack(spacing: 1) {
                ShortcutRow("Open Screon", icon: .window, key: "o") { leave { model.showMain() } }
                ShortcutRow("Settings", icon: .settings, key: ",") { leave { model.showMain(.settings) } }
                ShortcutRow("Quit Screon", icon: .power, key: "q") { NSApp.terminate(nil) }
            }
        }
        .padding(12)
        .frame(width: 320)
        .background { Paint.canvas.color.ignoresSafeArea() }
        .themed(theme)
        .onAppear { model.uiVisible(true, key: "menu") }
        .onDisappear { model.uiVisible(false, key: "menu") }
    }

    private func leave(_ action: () -> Void) {
        dismiss()
        action()
    }

    private var header: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Screon").type(.title)
                Status(Text(model.summary.text), model.summary.paint).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button { leave { model.beginPairing() } } label: {
                HStack(spacing: 6) {
                    IconView(.scan, size: 16)
                    Text("Pair")
                }
            }
            .buttonStyle(ActionStyle())
            .keyboardShortcut("n")
            .accessibilityLabel("Pair a device")
        }
    }

    /// Says what is wrong, most limiting first.
    private var attention: LocalizedStringKey {
        if model.startError != nil || !model.link.isListening { return "Screon could not start completely." }
        if !model.permissions.allGranted { return "App Mode needs permissions." }
        if model.link.screenSharing == .off { return "Screen Sharing is off." }
        return "Something needs your attention"
    }

    private var attentionRow: some View {
        Panel {
            Button { leave { model.showMain(model.permissions.allGranted ? .overview : .permissions) } } label: {
                HStack(spacing: 10) {
                    IconView(.alert, size: 18).foregroundStyle(Paint.warning.color)
                    Text(attention).type(.body).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    IconView(.chevronRight, size: 16).foregroundStyle(Paint.inkSoft.color)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .frame(minHeight: Metrics.row)
            }
            .buttonStyle(PressableStyle())
        }
    }

    @ViewBuilder private var devices: some View {
        let connected = model.devices.filter(\.isConnected)
        if connected.isEmpty {
            Text(model.devices.isEmpty ? "No device is paired yet." : "No device is connected.").type(.caption, .inkSoft).padding(.horizontal, 4)
        } else {
            Panel {
                ForEach(connected) { device in
                    Row(Text(device.displayName), icon: device.icon) {
                        Button("Disconnect") { model.disconnect(device) }.buttonStyle(ActionStyle(.quiet))
                    }
                }
                if connected.count > 1 { ActionRow("Disconnect all", icon: .close) { model.disconnectAll() } }
            }
        }
    }
}
