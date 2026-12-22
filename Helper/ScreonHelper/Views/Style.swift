import SwiftUI

/// The few colours and shapes the app's windows share.
enum Style {
    /// What the orb lives on, here and on the iPhone or iPad.
    static let night = Color(red: 0.008, green: 0.035, blue: 0.043)
    static let cyan = Color(red: 0.38, green: 0.83, blue: 0.87)
    static let mint = Color(red: 0.34, green: 1, blue: 0.66)
}

/// A dot with a meaning. The meaning is always written next to it too, never carried by colour alone.
struct StatusDot: View {
    enum Level { case good, warning, idle }
    let level: Level

    var body: some View {
        Circle()
            .fill(level == .good ? Color.green : level == .warning ? .orange : .secondary.opacity(0.5))
            .frame(width: 8, height: 8)
            .accessibilityHidden(true)
    }
}

/// Pill buttons for the dark pairing window.
struct QuietButtonStyle: ButtonStyle {
    var prominent = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.isFocused) private var isFocused
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .padding(.horizontal, 16)
            .padding(.vertical, 7)
            .foregroundStyle(prominent ? Color.black : Color.white)
            .background(
                prominent ? AnyShapeStyle(Style.cyan) : AnyShapeStyle(Color.white.opacity(hovering ? 0.17 : 0.1)), in: Capsule()
            )
            .overlay(Capsule().inset(by: -3).strokeBorder(Style.cyan, lineWidth: isFocused ? 2 : 0))
            .opacity(configuration.isPressed ? 0.7 : isEnabled ? 1 : 0.4)
            .contentShape(Capsule())
            .onHover { hovering = $0 }
    }
}
