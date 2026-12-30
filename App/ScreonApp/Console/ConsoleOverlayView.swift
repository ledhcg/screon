import DesignKit
import InputKit
import SwiftUI

/// On-screen Console Mode overlay: left stick, right stick / look pad, D-pad, face buttons, shoulders, triggers, and menu buttons.
/// Steps aside automatically when a physical game controller is connected.
struct ConsoleOverlayView: View {
    let console: ConsoleController
    let onOpenSettings: () -> Void
    let onClose: () -> Void
    /// Reports the frames of interactive console clusters so `ScreonView` does not intercept their touches.
    let onFramesChange: ([CGRect]) -> Void

    @State private var leadingFrame = CGRect.zero
    @State private var trailingFrame = CGRect.zero
    @State private var centerFrame = CGRect.zero
    @State private var overlaySize = CGSize.zero

    private var layout: ConsoleLayoutSettings { console.profile.layout }
    /// Compact horizontal layout (portrait iPad or narrow window) stacks stick and D-pad/face buttons vertically so nothing clips.
    private var isCompactWidth: Bool { overlaySize.width > 0 && overlaySize.width < 900 }
    private var scale: CGFloat {
        let base = CGFloat(layout.scale)
        guard overlaySize.width > 0 else { return base }
        if isCompactWidth {
            return min(base, max(0.72, overlaySize.width / 820))
        }
        return base
    }

    var body: some View {
        Group {
            if let controllerName = console.physicalControllerName {
                physicalControllerBar(name: controllerName)
            } else {
                onScreenControls
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { overlaySize = $0 }
        .onChange(of: [leadingFrame, trailingFrame, centerFrame]) { _, frames in
            onFramesChange(frames.filter { $0 != .zero })
        }
        .onDisappear { onFramesChange([]) }
        .alwaysDark()
    }

    private func physicalControllerBar(name: String) -> some View {
        VStack {
            Spacer()
            HStack(spacing: 10) {
                IconView(.gamepad, size: 18).foregroundStyle(.paint(.ink))
                Text(verbatim: name).type(.caption)
                Button(action: onOpenSettings) { IconView(.sliders, size: 18) }
                    .buttonStyle(RoundStyle(size: 36))
                    .accessibilityLabel("Console settings")
                Button(action: onClose) { IconView(.close, size: 16, isBold: true) }
                    .buttonStyle(RoundStyle(size: 36))
                    .accessibilityLabel("Exit console mode")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .dock(Capsule())
            .simultaneousGesture(TapGesture().onEnded {})
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { centerFrame = $0 }
            .padding(.bottom, 12)
        }
        .accessibilityIdentifier("console-physical-bar")
    }

    private var onScreenControls: some View {
        VStack(spacing: 12) {
            Spacer()
            HStack(alignment: .bottom, spacing: 12) {
                Group {
                    if layout.isLeftHanded { rightCluster } else { leftCluster }
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { leadingFrame = $0 }

                Spacer(minLength: 8)

                if !isCompactWidth {
                    centerMenuBar
                        .simultaneousGesture(TapGesture().onEnded {})
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { centerFrame = $0 }
                    Spacer(minLength: 8)
                }

                Group {
                    if layout.isLeftHanded { leftCluster } else { rightCluster }
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { trailingFrame = $0 }
            }
            if isCompactWidth {
                centerMenuBar
                    .simultaneousGesture(TapGesture().onEnded {})
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { centerFrame = $0 }
            }
        }
        .padding(.horizontal, CGFloat(layout.horizontalInset))
        .padding(.bottom, max(8, 20 + CGFloat(layout.verticalOffset)))
    }

    // MARK: - Left cluster (L2/L1, Left Stick, D-pad)

    private var leftCluster: some View {
        VStack(alignment: .leading, spacing: 10 * scale) {
            HStack(spacing: 8 * scale) {
                pillButton(.l2)
                pillButton(.l1)
            }
            if isCompactWidth {
                VStack(alignment: .leading, spacing: 10 * scale) {
                    stickControl(.left, label: "L")
                    dpadControl
                }
            } else {
                HStack(alignment: .bottom, spacing: 14 * scale) {
                    stickControl(.left, label: "L")
                    dpadControl
                }
            }
        }
    }

    // MARK: - Right cluster (R1/R2, Face buttons, Right Stick / Look Pad)

    private var rightCluster: some View {
        VStack(alignment: .trailing, spacing: 10 * scale) {
            HStack(spacing: 8 * scale) {
                pillButton(.r1)
                pillButton(.r2)
            }
            if isCompactWidth {
                VStack(alignment: .trailing, spacing: 10 * scale) {
                    faceDiamond
                    rightPadControl
                }
            } else {
                HStack(alignment: .bottom, spacing: 14 * scale) {
                    rightPadControl
                    faceDiamond
                }
            }
        }
    }

    private var faceDiamond: some View {
        let diameter = 54 * scale
        let step = 46 * scale
        return ZStack {
            faceButton(.y, diameter: diameter).offset(y: -step)
            faceButton(.x, diameter: diameter).offset(x: -step)
            faceButton(.b, diameter: diameter).offset(x: step)
            faceButton(.a, diameter: diameter).offset(y: step)
        }
        .frame(width: diameter + step * 2, height: diameter + step * 2)
    }

    // MARK: - Center menu bar

    private var centerMenuBar: some View {
        HStack(spacing: 8) {
            pillButton(.options, width: 62)
            pillButton(.menu, width: 62)
            Button(action: onOpenSettings) { IconView(.sliders, size: 18) }
                .buttonStyle(RoundStyle(size: 40))
                .accessibilityLabel("Console settings")
                .accessibilityIdentifier("console-settings-button")
            Button(action: onClose) { IconView(.close, size: 16, isBold: true) }
                .buttonStyle(RoundStyle(size: 40))
                .accessibilityLabel("Exit console mode")
                .accessibilityIdentifier("console-exit-button")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .dock(Capsule())
    }

    // MARK: - Individual controls

    private func faceButton(_ button: ConsoleButton, diameter: CGFloat) -> some View {
        let pressed = console.pressedButtons.contains(button)
        let actionLabel = console.profile.action(for: button).displayLabel
        return ConsoleFaceCap(button.shortLabel, subtitle: actionLabel, isPressed: pressed, diameter: diameter)
            .accessibilityHidden(true)
            .overlay {
                ConsoleButtonTouchArea(
                    label: button.shortLabel,
                    value: actionLabel,
                    identifier: "console-button-\(button.rawValue)",
                    isPressed: pressed,
                    onDown: { console.setButton(button, isDown: true) },
                    onUp: { console.setButton(button, isDown: false) }
                )
            }
    }

    private func pillButton(_ button: ConsoleButton, width: CGFloat = 72) -> some View {
        let pressed = console.pressedButtons.contains(button)
        let actionLabel = console.profile.action(for: button).displayLabel
        return ConsolePillCap(
            button.shortLabel, subtitle: actionLabel, isPressed: pressed,
            width: width * scale, height: 40 * scale
        )
        .accessibilityHidden(true)
        .overlay {
            ConsoleButtonTouchArea(
                label: button.shortLabel,
                value: actionLabel,
                identifier: "console-button-\(button.rawValue)",
                isPressed: pressed,
                onDown: { console.setButton(button, isDown: true) },
                onUp: { console.setButton(button, isDown: false) }
            )
        }
    }

    private func stickControl(_ stick: ConsoleStick, label: String) -> some View {
        let vector = stick == .left ? console.leftStickVisual : console.rightStickVisual
        let active = vector != .zero
        let diameter = 128 * scale
        return ConsoleStickVisual(offsetX: vector.x, offsetY: vector.y, isActive: active, diameter: diameter, label: label)
            .accessibilityHidden(true)
            .overlay {
                ConsoleStickTouchArea(
                    label: stick == .left ? String(localized: "Left stick") : String(localized: "Right stick"),
                    identifier: "console-stick-\(stick.rawValue)",
                    onChange: { console.setStick(stick, raw: $0) }
                )
            }
    }

    @ViewBuilder
    private var rightPadControl: some View {
        if layout.rightPadMode == .lookPad {
            let size = 128 * scale
            ConsoleLookPadVisual(isActive: console.isLookPadActive, size: size, label: String(localized: "Look"))
                .accessibilityHidden(true)
                .overlay {
                    ConsoleLookPadTouchArea(
                        label: String(localized: "Look pad"),
                        identifier: "console-look-pad",
                        onDelta: { dx, dy in console.applyLookDelta(dx: dx, dy: dy) },
                        onActiveChange: { console.setLookPadActive($0) }
                    )
                }
        } else {
            stickControl(.right, label: "R")
        }
    }

    private var dpadControl: some View {
        let size = 112 * scale
        return ConsoleDPadVisual(
            up: console.pressedButtons.contains(.dpadUp),
            down: console.pressedButtons.contains(.dpadDown),
            left: console.pressedButtons.contains(.dpadLeft),
            right: console.pressedButtons.contains(.dpadRight),
            size: size
        )
        .accessibilityHidden(true)
        .overlay {
            ConsoleDPadTouchArea(
                label: String(localized: "D-pad"),
                identifier: "console-dpad",
                onDirections: { up, down, left, right in
                    console.setDPad(up: up, down: down, left: left, right: right)
                }
            )
        }
    }
}
