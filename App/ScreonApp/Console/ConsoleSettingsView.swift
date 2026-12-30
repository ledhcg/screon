import DesignKit
import InputKit
import SwiftUI

/// Settings sheet for Console Mode: presets, stick tuning, layout customization, left-handed swap, and button remapping.
struct ConsoleSettingsView: View {
    let console: ConsoleController
    let onClose: () -> Void

    private enum Tab: Hashable { case setup, layout, buttons }
    @State private var tab = Tab.setup
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var profile: ConsoleProfile { console.profile }

    private static let remappableButtons: [ConsoleButton] = [
        .a, .b, .x, .y, .l1, .r1, .l2, .r2, .menu, .options,
    ]

    var body: some View {
        VStack(spacing: 16) {
            Segments($tab, [
                Option(Tab.setup, "Preset"),
                Option(Tab.layout, "Layout"),
                Option(Tab.buttons, "Buttons"),
            ])
            Group {
                switch tab {
                case .setup: setupPanel
                case .layout: layoutPanel
                case .buttons: buttonsPanel
                }
            }
            .transition(.opacity)
            Button { console.resetCurrentPreset() } label: { Text("Reset preset") }
                .buttonStyle(ActionStyle(.quiet, isWide: true))
        }
        .animation(Motion.when(reduceMotion, Motion.surface), value: tab)
    }

    private var setupPanel: some View {
        Panel {
            ChoiceRow(
                "Preset", icon: .gamepad,
                selection: Binding(get: { profile.preset }, set: { console.selectPreset($0) }),
                options: [
                    Option(.wasdMouse, "WASD + Mouse"),
                    Option(.arrows, "Arrow keys"),
                    Option(.desktop, "Desktop pointer"),
                ]
            )
            ChoiceRow(
                "Right pad", icon: .move,
                selection: Binding(
                    get: { profile.layout.rightPadMode },
                    set: { mode in console.updateProfile { $0.layout.rightPadMode = mode } }
                ),
                options: [
                    Option(.stick, "Thumbstick"),
                    Option(.lookPad, "Look pad"),
                ]
            )
            StepperRow(
                "Sensitivity", icon: .speed,
                valueText: String(format: "%.2fx", profile.sensitivity),
                canDecrement: profile.sensitivity > ConsoleProfile.sensitivityRange.lowerBound + 0.01,
                canIncrement: profile.sensitivity < ConsoleProfile.sensitivityRange.upperBound - 0.01,
                onDecrement: { console.updateProfile { $0.sensitivity -= 0.25 } },
                onIncrement: { console.updateProfile { $0.sensitivity += 0.25 } }
            )
            StepperRow(
                "Dead zone", icon: .sliders,
                valueText: "\(Int((profile.deadZone * 100).rounded()))%",
                canDecrement: profile.deadZone > ConsoleProfile.deadZoneRange.lowerBound + 0.005,
                canIncrement: profile.deadZone < ConsoleProfile.deadZoneRange.upperBound - 0.005,
                onDecrement: { console.updateProfile { $0.deadZone -= 0.05 } },
                onIncrement: { console.updateProfile { $0.deadZone += 0.05 } }
            )
        }
    }

    private var layoutPanel: some View {
        Panel {
            SwitchRow(
                "Left-handed", icon: .swap,
                isOn: Binding(
                    get: { profile.layout.isLeftHanded },
                    set: { swapped in console.updateProfile { $0.layout.isLeftHanded = swapped } }
                )
            )
            StepperRow(
                "Control size", icon: .fit,
                valueText: "\(Int((profile.layout.scale * 100).rounded()))%",
                canDecrement: profile.layout.scale > ConsoleLayoutSettings.scaleRange.lowerBound + 0.01,
                canIncrement: profile.layout.scale < ConsoleLayoutSettings.scaleRange.upperBound - 0.01,
                onDecrement: { console.updateProfile { $0.layout.scale -= 0.1 } },
                onIncrement: { console.updateProfile { $0.layout.scale += 0.1 } }
            )
            StepperRow(
                "Edge inset", icon: .sidebarLeft,
                valueText: "\(Int(profile.layout.horizontalInset.rounded()))",
                canDecrement: profile.layout.horizontalInset > ConsoleLayoutSettings.horizontalInsetRange.lowerBound + 1,
                canIncrement: profile.layout.horizontalInset < ConsoleLayoutSettings.horizontalInsetRange.upperBound - 1,
                onDecrement: { console.updateProfile { $0.layout.horizontalInset -= 10 } },
                onIncrement: { console.updateProfile { $0.layout.horizontalInset += 10 } }
            )
            StepperRow(
                "Vertical offset", icon: .chevronUpDown,
                valueText: "\(Int(profile.layout.verticalOffset.rounded()))",
                canDecrement: profile.layout.verticalOffset > ConsoleLayoutSettings.verticalOffsetRange.lowerBound + 1,
                canIncrement: profile.layout.verticalOffset < ConsoleLayoutSettings.verticalOffsetRange.upperBound - 1,
                onDecrement: { console.updateProfile { $0.layout.verticalOffset -= 10 } },
                onIncrement: { console.updateProfile { $0.layout.verticalOffset += 10 } }
            )
        }
    }

    private var buttonsPanel: some View {
        let options = ConsoleAction.remappableOptions.map { Option($0, LocalizedStringKey($0.displayLabel)) }
        return Panel {
            ForEach(Self.remappableButtons, id: \.self) { button in
                ChoiceRow(
                    LocalizedStringKey(button.shortLabel),
                    selection: Binding(
                        get: { profile.action(for: button) },
                        set: { action in console.updateProfile { $0.buttons[button] = action } }
                    ),
                    options: options
                )
            }
        }
    }
}
