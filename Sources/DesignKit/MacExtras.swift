#if os(macOS)
import AppKit
import SwiftUI

// What only a Mac app needs: a sidebar, rows with a shortcut, a template icon for the menu bar.

/// One place in a sidebar.
public struct SidebarItem<Value: Hashable>: Identifiable {
    let value: Value, title: LocalizedStringKey, icon: Icon, count: Int, countPaint: Paint
    public var id: Value { value }

    /// - Parameter count: shown at the end of the row; 0 shows nothing.
    public init(_ value: Value, _ title: LocalizedStringKey, icon: Icon, count: Int = 0, countPaint: Paint = .inkSoft) {
        self.value = value
        self.title = title
        self.icon = icon
        self.count = count
        self.countPaint = countPaint
    }
}

/// The places of a window, one under the other. The selection slides to the new one; the arrow keys move it too.
public struct Sidebar<Value: Hashable>: View {
    @Binding private var selection: Value
    private let items: [SidebarItem<Value>]
    @Namespace private var space
    @FocusState private var isFocused: Bool
    /// The ring is for people who use the keyboard: a click does not show it.
    @State private var usesKeys = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ selection: Binding<Value>, _ items: [SidebarItem<Value>]) {
        _selection = selection
        self.items = items
    }

    public var body: some View {
        VStack(spacing: 2) {
            ForEach(items) { item in
                let isSelected = item.value == selection
                Button {
                    usesKeys = false
                    isFocused = true
                    selection = item.value
                } label: { label(item, isSelected: isSelected) }
                    .buttonStyle(SidebarPress(isSelected: isSelected))
                    .background {
                        if isSelected {
                            RoundedRectangle.rounded(Metrics.Radius.control - 2).fill(Paint.selected.color)
                                .overlay {
                                    RoundedRectangle.rounded(Metrics.Radius.control - 2)
                                        .strokeBorder(Paint.focus.color, lineWidth: isFocused && usesKeys ? 2 : 0)
                                }
                                .matchedGeometryEffect(id: "selection", in: space)
                        }
                    }
                    .accessibilityLabel(Text(item.title))
                    .accessibilityValue(item.count > 0 ? Text(item.count, format: .number) : Text(verbatim: ""))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .animation(Motion.when(reduceMotion, Motion.change), value: selection)
        .focusable()
        .focused($isFocused)
        .focusEffectDisabled()
        .onMoveCommand { direction in
            guard let index = items.firstIndex(where: { $0.value == selection }) else { return }
            let next = direction == .down ? index + 1 : direction == .up ? index - 1 : index
            usesKeys = true
            if items.indices.contains(next) { selection = items[next].value }
        }
    }

    private func label(_ item: SidebarItem<Value>, isSelected: Bool) -> some View {
        HStack(spacing: 10) {
            IconView(item.icon, size: 18).foregroundStyle((isSelected ? Paint.accent : .ink).color).frame(minWidth: 20)
            Text(item.title).type(.label).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if item.count > 0 { Text(item.count, format: .number).type(.caption, item.countPaint).monospacedDigit() }
        }
        .padding(.horizontal, 10)
        .frame(minHeight: Metrics.row - 6)
        .contentShape(Rectangle())
    }
}

private struct SidebarPress: ButtonStyle {
    let isSelected: Bool
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background((isHovered || configuration.isPressed) && !isSelected ? Paint.hovered.color : .clear, in: .rounded(Metrics.Radius.control - 2))
            .onHover { isHovered = $0 }
            .environment(\.iconPressed, configuration.isPressed)
            .pressHaptic(configuration.isPressed)
    }
}

/// A row of a menu bar panel, with its shortcut at the end.
public struct ShortcutRow: View {
    private let title: LocalizedStringKey, icon: Icon, key: Character
    private let action: () -> Void

    public init(_ title: LocalizedStringKey, icon: Icon, key: Character, action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.key = key
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                IconView(icon, size: 17).frame(minWidth: 20)
                Text(title).font(TypeStyle.body.font).frame(maxWidth: .infinity, alignment: .leading)
                Text(verbatim: "⌘\(key.uppercased())").type(.caption, .inkSoft).accessibilityHidden(true)
            }
            .foregroundStyle(Paint.ink.color)
            .padding(.horizontal, 10)
            .frame(minHeight: Metrics.hit + 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(ShortcutPress())
        .keyboardShortcut(KeyEquivalent(key))
    }
}

private struct ShortcutPress: ButtonStyle {
    @State private var isHovered = false
    @Environment(\.isFocused) private var isFocused

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Paint.pressed.color : isHovered ? Paint.raised.color : .clear, in: .rounded(Metrics.Radius.small))
            .overlay { RoundedRectangle.rounded(Metrics.Radius.small).strokeBorder(Paint.focus.color, lineWidth: isFocused ? 2 : 0) }
            .onHover { isHovered = $0 }
            .environment(\.iconPressed, configuration.isPressed)
            .pressHaptic(configuration.isPressed)
    }
}

/// What a card is about, as an icon on a tile (`ComputerTile` for anything that is not a computer).
public struct IconTile: View {
    private let icon: Icon, size: CGFloat, paint: Paint

    public init(_ icon: Icon, size: CGFloat = 40, paint: Paint = .inkSoft) {
        self.icon = icon
        self.size = size
        self.paint = paint
    }

    public var body: some View {
        IconView(icon, size: size * 0.54)
            .foregroundStyle(paint.color)
            .frame(width: size, height: size)
            .background(Paint.raised.color, in: .rounded(size * Metrics.Radius.tile))
            .accessibilityHidden(true)
    }
}

/// Digits two people or two screens compare: as large as the window allows, in two groups.
public struct CodeDigits: View {
    private let code: String

    public init(_ code: String) { self.code = code }

    public var body: some View {
        Text(verbatim: code.count == 6 ? "\(code.prefix(3)) \(code.suffix(3))" : code)
            .font(.system(size: 44, weight: .semibold, design: .monospaced))
            .foregroundStyle(Paint.ink.color)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .textSelection(.disabled)
            .accessibilityLabel(Text(verbatim: code.map(String.init).joined(separator: " ")))
    }
}

public extension Icon {
    /// The icon for the menu bar: drawn from its lines at whatever scale the screen has, tinted by the system.
    /// - Parameter isFilled: for a round icon (`orb`): the ball is solid and what is drawn on it is cut out. Says "on" without a colour.
    func menuBarImage(size: CGFloat = 18, isFilled: Bool = false) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let lines = IconLines(icon: self).path(in: rect).cgPath, solids = IconLibrary.shared.fill(self).applying(IconLibrary.fit(rect)).cgPath
            let width = size / 24 * 1.9
            context.setLineCap(.round)
            context.setLineJoin(.round)
            context.setLineWidth(width)
            func draw() {
                context.addPath(lines)
                context.strokePath()
                context.addPath(solids)
                context.fillPath()
            }
            draw()
            if isFilled {
                context.addPath(lines)
                context.fillPath()
                context.addEllipse(in: lines.boundingBoxOfPath.insetBy(dx: width * 0.6, dy: width * 0.6))
                context.clip()
                context.setBlendMode(.clear)
                draw()
            }
            return true
        }
        image.isTemplate = true
        return image
    }
}

public extension View {
    /// The theme a person chose, for a whole window.
    func themed(_ choice: ThemeChoice) -> some View {
        preferredColorScheme(choice.scheme)
            // The panel of a menu bar item does not take a preference from its content; the colours follow this either way.
            .transformEnvironment(\.colorScheme) { if let scheme = choice.scheme { $0 = scheme } }
    }
}
#endif
