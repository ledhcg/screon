import SwiftUI

// MARK: - Buttons

/// A button with words.
public struct ActionStyle: ButtonStyle {
    public enum Kind: Sendable { case primary, quiet, danger, plain }

    private let kind: Kind, isWide: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isFocused) private var isFocused
    @State private var isHovered = false

    public init(_ kind: Kind = .primary, isWide: Bool = false) {
        self.kind = kind
        self.isWide = isWide
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(TypeStyle.label.font)
            .foregroundStyle(ink.color)
            .multilineTextAlignment(.center)
            .padding(.horizontal, kind == .plain ? 8 : 14)
            .padding(.vertical, 6)
            .frame(maxWidth: isWide ? .infinity : nil, minHeight: kind == .quiet && Metrics.hit >= 44 ? Metrics.hit : Metrics.button)
            .background { shape.fill(fill(configuration.isPressed)) }
            .overlay { shape.inset(by: -3).stroke(Paint.focus.color, lineWidth: isFocused ? 2 : 0) }
            .contentShape(shape)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
            .animation(Motion.when(reduceMotion, Motion.press), value: configuration.isPressed)
            .onHover { isHovered = $0 }
            .environment(\.iconPressed, configuration.isPressed)
            .pressHaptic(configuration.isPressed)
    }

    private var shape: RoundedRectangle { .rounded(Metrics.Radius.control) }

    private var ink: Paint {
        guard isEnabled else { return .inkDisabled }
        return switch kind {
        case .primary: .onAccent
        case .quiet, .plain: .ink
        case .danger: .onDanger
        }
    }

    private func fill(_ isPressed: Bool) -> Color {
        guard isEnabled else { return kind == .plain ? .clear : Paint.accentDisabled.color }
        return switch kind {
        case .primary: isPressed || isHovered ? Paint.accentPressed.color : Paint.accent.color
        case .danger: Paint.dangerFill.color.opacity(isPressed || isHovered ? 0.88 : 1)
        case .quiet: (isPressed ? Paint.pressed : isHovered ? .hovered : .raised).color
        case .plain: isPressed || isHovered ? Paint.raised.color : .clear
        }
    }
}

/// A round button with one icon.
public struct RoundStyle: ButtonStyle {
    private let isSelected: Bool, isDanger: Bool, size: CGFloat
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isFocused) private var isFocused
    @State private var isHovered = false

    public init(isSelected: Bool = false, isDanger: Bool = false, size: CGFloat = Metrics.hit) {
        self.isSelected = isSelected
        self.isDanger = isDanger
        self.size = size
    }

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle((!isEnabled ? Paint.inkDisabled : isDanger ? .onDanger : isSelected ? .onAccent : .ink).color)
            .dynamicTypeSize(...DynamicTypeSize.xLarge) // the circle has one size, and its icon has to stay inside
            .frame(width: size, height: size)
            .background(fill(configuration.isPressed), in: Circle())
            .overlay { Circle().inset(by: -3).stroke(Paint.focus.color, lineWidth: isFocused ? 2 : 0) }
            .contentShape(Circle().inset(by: -max(0, (Metrics.hit - size) / 2)))
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1)
            .animation(Motion.when(reduceMotion, Motion.press), value: configuration.isPressed)
            .animation(Motion.when(reduceMotion, Motion.change), value: isSelected)
            .onHover { isHovered = $0 }
            .environment(\.iconPressed, configuration.isPressed)
            .pressHaptic(configuration.isPressed)
    }

    private func fill(_ isPressed: Bool) -> Color {
        guard isEnabled else { return Paint.raised.color }
        if isDanger { return Paint.dangerFill.color.opacity(isPressed ? 0.85 : 1) }
        if isSelected { return Paint.accent.color.opacity(isPressed ? 0.85 : 1) }
        return (isPressed ? Paint.pressed : isHovered ? .hovered : .raised).color
    }
}

/// A key: one size whatever is written on it. It goes down like a key.
public struct KeyStyle: ButtonStyle {
    private let isSelected: Bool, isDanger: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(isSelected: Bool = false, isDanger: Bool = false) {
        self.isSelected = isSelected
        self.isDanger = isDanger
    }

    public func makeBody(configuration: Configuration) -> some View {
        KeyCap(isSelected: isSelected, isDanger: isDanger, isPressed: configuration.isPressed, isEnabled: isEnabled) { configuration.label }
            .offset(y: configuration.isPressed && !reduceMotion ? 1.5 : 0)
            .animation(Motion.when(reduceMotion, Motion.press), value: configuration.isPressed)
            .animation(Motion.when(reduceMotion, Motion.change), value: isSelected)
            .contentShape(Rectangle())
            .pressHaptic(configuration.isPressed)
    }
}

/// The look of a key, for something that is not a button.
public struct KeyCap<Label: View>: View {
    private let isSelected: Bool, isDanger: Bool, isPressed: Bool, isEnabled: Bool
    private let label: Label

    public init(isSelected: Bool = false, isDanger: Bool = false, isPressed: Bool = false, isEnabled: Bool = true, @ViewBuilder label: () -> Label) {
        self.isSelected = isSelected
        self.isDanger = isDanger
        self.isPressed = isPressed
        self.isEnabled = isEnabled
        self.label = label()
    }

    public var body: some View {
        let shape = RoundedRectangle.rounded(Metrics.Radius.control - 2)
        label
            .environment(\.iconPressed, isEnabled && isPressed)
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle((!isEnabled ? Paint.inkDisabled : isDanger ? .onDanger : isSelected ? .onAccent : .ink).color)
            .dynamicTypeSize(...DynamicTypeSize.xLarge)
            .frame(width: Metrics.key.width, height: Metrics.key.height)
            .background(isDanger ? Paint.dangerFill.color : isSelected ? Paint.accent.color : isPressed ? Paint.pressed.color : Paint.raised.color, in: shape)
    }
}

/// The word on a key: a sign (⌘ ←) large, a word (esc, home) small enough to fit.
public struct KeyText: View {
    private let text: String

    public init(_ text: String) { self.text = text }

    public var body: some View {
        Text(verbatim: text)
            .font(.system(size: text.count > 1 ? 13 : 18, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 2)
    }
}

/// A row or card that is a button as a whole.
public struct PressableStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.985 : 1)
            .opacity(configuration.isPressed ? 0.75 : 1)
            .animation(Motion.when(reduceMotion, Motion.press), value: configuration.isPressed)
            .environment(\.iconPressed, configuration.isPressed)
            .pressHaptic(configuration.isPressed)
    }
}

// MARK: - Switch and segments

/// The switch. On is a check mark in the knob, not only a colour.
public struct SwitchStyle: ToggleStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    #if os(macOS)
    private static let size = CGSize(width: 38, height: 22)
    #else
    private static let size = CGSize(width: 52, height: 32)
    #endif

    public init() {}

    public func makeBody(configuration: Configuration) -> some View {
        let isOn = configuration.isOn, knob = Self.size.height - 8
        Button { configuration.isOn.toggle() } label: {
            HStack(spacing: 12) {
                configuration.label.frame(maxWidth: .infinity, alignment: .leading)
                Capsule()
                    .fill((isOn && isEnabled ? Paint.accent : .raised).color)
                    .overlay { Capsule().strokeBorder(Paint.edge.color, lineWidth: isOn && isEnabled ? 0 : 1) }
                    .frame(width: Self.size.width, height: Self.size.height)
                    .overlay(alignment: isOn ? .trailing : .leading) {
                        Circle()
                            .fill((!isEnabled ? Paint.inkDisabled : isOn ? .onAccent : .inkSoft).color)
                            .overlay {
                                IconView(.check, size: knob * 0.66, isBold: true, drawn: isOn ? 1 : 0)
                                    .foregroundStyle((isEnabled ? Paint.accent : .raised).color)
                            }
                            .frame(width: knob, height: knob)
                            .padding(4)
                    }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainPress())
        .animation(Motion.when(reduceMotion, Motion.change), value: isOn)
        .selectionHaptic(isOn)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// The label as it is.
struct PlainPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.environment(\.iconPressed, configuration.isPressed)
    }
}

public struct Option<Value: Hashable>: Identifiable {
    public let value: Value
    public let title: LocalizedStringKey
    public let icon: Icon?
    public var id: Value { value }

    public init(_ value: Value, _ title: LocalizedStringKey, icon: Icon? = nil) {
        self.value = value
        self.title = title
        self.icon = icon
    }
}

/// Two to five choices side by side. The selection slides to the new one.
public struct Segments<Value: Hashable>: View {
    @Binding private var selection: Value
    private let options: [Option<Value>]
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ selection: Binding<Value>, _ options: [Option<Value>]) {
        _selection = selection
        self.options = options
    }

    public var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let isSelected = option.value == selection
                Button {
                    withAnimation(Motion.when(reduceMotion, Motion.change)) { selection = option.value }
                } label: {
                    Text(option.title)
                        .font(TypeStyle.caption.font.weight(.semibold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle((isSelected ? Paint.onSegment : .ink).color)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: Metrics.hit - 8)
                        .background {
                            if isSelected {
                                RoundedRectangle.rounded(Metrics.Radius.control - 3).fill(Paint.segment.color).matchedGeometryEffect(id: "selection", in: space)
                            }
                        }
                        .contentShape(Rectangle().inset(by: -4))
                }
                .buttonStyle(PlainPress())
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Paint.raised.color, in: .rounded(Metrics.Radius.control))
        .selectionHaptic(selection)
    }
}

// MARK: - Text field

/// A text field: label above, the reason below when something is wrong. The text itself is edited by the system, so every keyboard, input
/// method and password manager works.
public struct Field: View {
    private let label: LocalizedStringKey, prompt: LocalizedStringKey?, icon: Icon?, isSecret: Bool, error: String?
    @Binding private var text: String
    @State private var isRevealed = false
    @FocusState private var isFocused: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        _ label: LocalizedStringKey, text: Binding<String>, prompt: LocalizedStringKey? = nil, icon: Icon? = nil, isSecret: Bool = false, error: String? = nil
    ) {
        self.label = label
        self.prompt = prompt
        self.icon = icon
        self.isSecret = isSecret
        self.error = error
        _text = text
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).type(.caption, .inkSoft).fontWeight(.medium).accessibilityHidden(true)
            HStack(spacing: 10) {
                if let icon { IconView(icon, size: 20).foregroundStyle((isFocused ? Paint.ink : .inkSoft).color) }
                input
                    .textFieldStyle(.plain)
                    .font(TypeStyle.body.font)
                    .foregroundStyle((isEnabled ? Paint.ink : .inkDisabled).color)
                    .tint(Paint.accent.color)
                    .focused($isFocused)
                    .accessibilityLabel(Text(label))
                    .frame(maxWidth: .infinity, minHeight: Metrics.button - 2)
                if !isSecret, isFocused, !text.isEmpty {
                    Button { text = "" } label: { IconView(.close, size: 16, isBold: true).foregroundStyle(Paint.inkSoft.color).frame(width: Metrics.hit, height: Metrics.hit) }
                        .buttonStyle(PressableStyle())
                        .accessibilityLabel(Text("Clear"))
                }
                if isSecret, !text.isEmpty {
                    Button { isRevealed.toggle() } label: { IconView(isRevealed ? .eyeOff : .eye, size: 20).foregroundStyle(Paint.ink.color).frame(width: Metrics.hit, height: Metrics.hit) }
                        .buttonStyle(PressableStyle())
                        .accessibilityLabel(Text(isRevealed ? "Hide" : "Show"))
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, !text.isEmpty && (isSecret || isFocused) ? 2 : 14)
            .background(Paint.subtle.color, in: .rounded(Metrics.Radius.control))
            .overlay {
                RoundedRectangle.rounded(Metrics.Radius.control)
                    .strokeBorder((error != nil ? Paint.danger : isFocused ? .focus : .edge).color, lineWidth: error != nil || isFocused ? 2 : 1)
            }
            .contentShape(Rectangle())
            .onTapGesture { isFocused = true }
            .animation(Motion.fade, value: isFocused)
            .shakes(on: error) { $0 != nil }
            if let error {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    IconView(.alert, size: 15).alignmentGuide(.firstTextBaseline) { $0[.bottom] - 2 }
                    Text(verbatim: error)
                }
                .type(.caption, .danger)
                .fixedSize(horizontal: false, vertical: true)
                .transition(.opacity)
            }
        }
        .animation(Motion.when(reduceMotion, Motion.change), value: error)
    }

    @ViewBuilder private var input: some View {
        let hint = (prompt.map { Text($0) } ?? Text(verbatim: "")).foregroundStyle(Paint.inkFaint.color)
        if isSecret, !isRevealed { SecureField(text: $text, prompt: hint) { Text(label) } } else { TextField(text: $text, prompt: hint) { Text(label) } }
    }
}
