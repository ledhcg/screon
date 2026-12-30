import DesignKit
import InputKit
import SwiftUI

/// Lower-edge thumb pad for wide iPad windows (`>= 760 pt`): hold Left or Right mouse button with one thumb
/// while the other hand or Apple Pencil points on the Mac screen, plus a quick toggle for Console Mode.
struct WideThumbPad: View {
    let controller: SessionController
    @State private var isLeftHeld = false
    @State private var isRightHeld = false

    var body: some View {
        HStack(spacing: 8) {
            thumbMouseButton(
                title: "L", label: String(localized: "Hold left mouse button"),
                identifier: "thumb-left-click", isHeld: $isLeftHeld, button: .left
            )
            thumbMouseButton(
                title: "R", label: String(localized: "Hold right mouse button"),
                identifier: "thumb-right-click", isHeld: $isRightHeld, button: .right
            )
            Button { controller.console.toggleConsoleMode() } label: { IconView(.gamepad, size: 20) }
                .buttonStyle(RoundStyle(isSelected: controller.console.isConsoleModeActive, size: 42))
                .accessibilityLabel("Console mode")
                .accessibilityIdentifier("thumb-console-button")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .dock(Capsule())
        .alwaysDark()
    }

    private func thumbMouseButton(
        title: String, label: String, identifier: String, isHeld: Binding<Bool>, button: PointerButtons
    ) -> some View {
        ConsolePillCap(title, isPressed: isHeld.wrappedValue, width: 46, height: 40)
            .accessibilityHidden(true)
            .overlay {
                ConsoleButtonTouchArea(
                    label: label,
                    value: isHeld.wrappedValue ? String(localized: "Held") : "",
                    identifier: identifier,
                    isPressed: isHeld.wrappedValue,
                    onDown: {
                        isHeld.wrappedValue = true
                        controller.mouseButtonDown(button)
                    },
                    onUp: {
                        isHeld.wrappedValue = false
                        controller.mouseButtonUp(button)
                    }
                )
            }
    }
}
