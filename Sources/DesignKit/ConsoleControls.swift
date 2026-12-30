import SwiftUI

// MARK: - Console mode controls (Graphite Monochrome, solid surfaces)

/// Circular face button (A, B, X, Y) for Console Mode.
public struct ConsoleFaceCap: View {
    private let title: String
    private let subtitle: String?
    private let isPressed: Bool
    private let diameter: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ title: String, subtitle: String? = nil, isPressed: Bool = false, diameter: CGFloat = 56) {
        self.title = title
        self.subtitle = subtitle
        self.isPressed = isPressed
        self.diameter = diameter
    }

    public var body: some View {
        VStack(spacing: 1) {
            Text(verbatim: title)
                .font(.system(size: 16, weight: .bold))
                .lineLimit(1)
            if let subtitle, !subtitle.isEmpty, subtitle != "—" {
                Text(verbatim: subtitle)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .foregroundStyle((isPressed ? Paint.onAccent : .inkSoft).color)
            }
        }
        .foregroundStyle((isPressed ? Paint.onAccent : .ink).color)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .frame(width: diameter, height: diameter)
        .background((isPressed ? Paint.accent : .surface).color.opacity(isPressed ? 0.96 : 0.88), in: Circle())
        .overlay { Circle().strokeBorder((isPressed ? Paint.accent : .edge).color, lineWidth: 1.5) }
        .scaleEffect(isPressed && !reduceMotion ? 0.94 : 1)
        .animation(Motion.when(reduceMotion, Motion.press), value: isPressed)
    }
}

/// Pill button for shoulders (L1/R1), triggers (L2/R2), menu buttons, and thumb-pad mouse buttons.
public struct ConsolePillCap: View {
    private let title: String
    private let subtitle: String?
    private let isPressed: Bool
    private let width: CGFloat
    private let height: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ title: String, subtitle: String? = nil, isPressed: Bool = false, width: CGFloat = 72, height: CGFloat = 40) {
        self.title = title
        self.subtitle = subtitle
        self.isPressed = isPressed
        self.width = width
        self.height = height
    }

    public var body: some View {
        let shape = RoundedRectangle.rounded(Metrics.Radius.control)
        HStack(spacing: 4) {
            Text(verbatim: title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(1)
            if let subtitle, !subtitle.isEmpty, subtitle != "—" {
                Text(verbatim: subtitle)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle((isPressed ? Paint.onAccent : .inkSoft).color)
            }
        }
        .foregroundStyle((isPressed ? Paint.onAccent : .ink).color)
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .padding(.horizontal, 8)
        .frame(minWidth: width, minHeight: height)
        .background((isPressed ? Paint.accent : .surface).color.opacity(isPressed ? 0.96 : 0.88), in: shape)
        .overlay { shape.strokeBorder((isPressed ? Paint.accent : .edge).color, lineWidth: 1.5) }
        .scaleEffect(isPressed && !reduceMotion ? 0.96 : 1)
        .animation(Motion.when(reduceMotion, Motion.press), value: isPressed)
    }
}

/// Visual for an on-screen analog thumbstick. `offsetX` and `offsetY` are in `-1...1` (up is positive `offsetY`).
public struct ConsoleStickVisual: View {
    private let offsetX: Double
    private let offsetY: Double
    private let isActive: Bool
    private let diameter: CGFloat
    private let label: String

    public init(offsetX: Double, offsetY: Double, isActive: Bool, diameter: CGFloat = 132, label: String = "") {
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.isActive = isActive
        self.diameter = diameter
        self.label = label
    }

    public var body: some View {
        let knob = diameter * 0.42
        let travel = (diameter - knob) * 0.44
        ZStack {
            Circle()
                .fill(Paint.surface.color.opacity(0.84))
                .overlay { Circle().strokeBorder((isActive ? Paint.focus : .edge).color, lineWidth: 1.5) }
            // Subtle center guide lines.
            Rectangle().fill(Paint.line.color).frame(width: diameter * 0.52, height: 1)
            Rectangle().fill(Paint.line.color).frame(width: 1, height: diameter * 0.52)
            Circle()
                .fill((isActive ? Paint.accent : .raised).color)
                .overlay { Circle().strokeBorder((isActive ? Paint.accent : .edge).color, lineWidth: 1.5) }
                .overlay {
                    if !label.isEmpty {
                        Text(verbatim: label)
                            .font(.system(size: 12, weight: .bold))
                            .foregroundStyle((isActive ? Paint.onAccent : .inkSoft).color)
                    }
                }
                .frame(width: knob, height: knob)
                .offset(x: CGFloat(offsetX) * travel, y: CGFloat(-offsetY) * travel)
        }
        .frame(width: diameter, height: diameter)
    }
}

/// Visual for an on-screen touch look pad (relative mouse look surface).
public struct ConsoleLookPadVisual: View {
    private let isActive: Bool
    private let size: CGFloat
    private let label: String

    public init(isActive: Bool, size: CGFloat = 132, label: String = "") {
        self.isActive = isActive
        self.size = size
        self.label = label
    }

    public var body: some View {
        let shape = RoundedRectangle.rounded(Metrics.Radius.card)
        ZStack {
            shape
                .fill(Paint.surface.color.opacity(0.84))
                .overlay { shape.strokeBorder((isActive ? Paint.accent : .edge).color, lineWidth: 1.5) }
            VStack(spacing: 4) {
                IconView(.move, size: 22)
                    .foregroundStyle((isActive ? Paint.ink : .inkSoft).color)
                if !label.isEmpty {
                    Text(verbatim: label)
                        .type(.caption, isActive ? .ink : .inkSoft)
                }
            }
        }
        .frame(width: size, height: size)
    }
}

/// Visual for a 4-way D-pad.
public struct ConsoleDPadVisual: View {
    private let up: Bool
    private let down: Bool
    private let left: Bool
    private let right: Bool
    private let size: CGFloat

    public init(up: Bool, down: Bool, left: Bool, right: Bool, size: CGFloat = 116) {
        self.up = up
        self.down = down
        self.left = left
        self.right = right
        self.size = size
    }

    public var body: some View {
        let arm = size * 0.34
        let shape = RoundedRectangle.rounded(Metrics.Radius.small)
        ZStack {
            // Up
            segment(symbol: "↑", isPressed: up, width: arm, height: arm)
                .offset(y: -(size - arm) / 2)
            // Down
            segment(symbol: "↓", isPressed: down, width: arm, height: arm)
                .offset(y: (size - arm) / 2)
            // Left
            segment(symbol: "←", isPressed: left, width: arm, height: arm)
                .offset(x: -(size - arm) / 2)
            // Right
            segment(symbol: "→", isPressed: right, width: arm, height: arm)
                .offset(x: (size - arm) / 2)
            // Center hub
            shape
                .fill(Paint.surface.color.opacity(0.90))
                .frame(width: arm * 0.86, height: arm * 0.86)
        }
        .frame(width: size, height: size)
    }

    private func segment(symbol: String, isPressed: Bool, width: CGFloat, height: CGFloat) -> some View {
        let shape = RoundedRectangle.rounded(Metrics.Radius.small)
        return Text(verbatim: symbol)
            .font(.system(size: 14, weight: .bold))
            .foregroundStyle((isPressed ? Paint.onAccent : .ink).color)
            .frame(width: width, height: height)
            .background((isPressed ? Paint.accent : .surface).color.opacity(isPressed ? 0.96 : 0.88), in: shape)
            .overlay { shape.strokeBorder((isPressed ? Paint.accent : .edge).color, lineWidth: 1.5) }
    }
}

/// A settings row that steps a numeric value down or up, using DesignKit buttons.
public struct StepperRow: View {
    private let title: LocalizedStringKey
    private let icon: Icon?
    private let valueText: String
    private let canDecrement: Bool
    private let canIncrement: Bool
    private let onDecrement: () -> Void
    private let onIncrement: () -> Void

    public init(
        _ title: LocalizedStringKey,
        icon: Icon? = nil,
        valueText: String,
        canDecrement: Bool = true,
        canIncrement: Bool = true,
        onDecrement: @escaping () -> Void,
        onIncrement: @escaping () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.valueText = valueText
        self.canDecrement = canDecrement
        self.canIncrement = canIncrement
        self.onDecrement = onDecrement
        self.onIncrement = onIncrement
    }

    public var body: some View {
        HStack(spacing: 10) {
            if let icon { IconView(icon, size: 20).foregroundStyle(.paint(.inkSoft)) }
            Text(title).type(.body).frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: valueText)
                .type(.mono, .inkSoft)
                .monospacedDigit()
                .frame(minWidth: 44, alignment: .trailing)
            HStack(spacing: 6) {
                Button(action: onDecrement) { Text(verbatim: "−").type(.label) }
                    .buttonStyle(RoundStyle(size: 34))
                    .disabled(!canDecrement)
                    .accessibilityLabel(Text("Decrease"))
                Button(action: onIncrement) { Text(verbatim: "+").type(.label) }
                    .buttonStyle(RoundStyle(size: 34))
                    .disabled(!canIncrement)
                    .accessibilityLabel(Text("Increase"))
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: Metrics.row)
    }
}
