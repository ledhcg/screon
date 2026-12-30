import SwiftUI

// MARK: - Surfaces

public extension View {
    /// A card. On a sheet it is a quiet group without an edge of its own.
    func card(_ radius: CGFloat = Metrics.Radius.card) -> some View { modifier(Card(radius: radius)) }

    /// What floats above everything: a menu, a question, a toast. One soft shadow for the whole of it.
    func floating(_ radius: CGFloat = Metrics.Radius.card) -> some View {
        background(Paint.sheet.color, in: .rounded(radius))
            .overlay { RoundedRectangle.rounded(radius).strokeBorder(Paint.rim.color, lineWidth: 1) }
            .compositingGroup()
            .shadow(color: .black.opacity(0.16), radius: 16, y: 5)
    }

    /// A bar over a Mac screen: solid, dark in any theme, with an edge that shows on black and on a bright picture alike.
    func dock<S: InsettableShape>(_ shape: S) -> some View {
        background(Paint.surface.color, in: shape)
            .overlay { shape.strokeBorder(Paint.rim.color, lineWidth: 1) }
            .alwaysDark()
    }
}

private struct Card: ViewModifier {
    let radius: CGFloat
    @Environment(\.isOnSheet) private var isOnSheet

    func body(content: Content) -> some View {
        content
            .background((isOnSheet ? Paint.subtle : .surface).color, in: .rounded(radius))
            .overlay { RoundedRectangle.rounded(radius).strokeBorder(Paint.rim.color, lineWidth: isOnSheet ? 0 : 1) }
    }
}

extension EnvironmentValues {
    /// Inside a sheet, which is a surface already.
    @Entry var isOnSheet = false
}

// MARK: - Rows

/// Rows that belong together, with a quiet line between them.
public struct Panel<Content: View>: View {
    private let title: LocalizedStringKey?
    private let content: Content

    public init(_ title: LocalizedStringKey? = nil, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title { SectionTitle(title) }
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { Rectangle().fill(Paint.line.color).frame(height: 1).padding(.leading, 16) }
                        row
                    }
                }
            }
            .clipShape(.rounded(Metrics.Radius.card))
            .card()
        }
    }
}

public struct SectionTitle: View {
    private let title: LocalizedStringKey

    public init(_ title: LocalizedStringKey) { self.title = title }

    public var body: some View {
        Text(title).type(.label, .inkSoft).padding(.horizontal, 4).accessibilityAddTraits(.isHeader)
    }
}

/// Icon, title, an optional second line, and something at the end.
public struct Row<Trailing: View>: View {
    private let icon: Icon?, title: Text, detail: Text?, paint: Paint
    private let trailing: Trailing
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.dynamicTypeSize) private var typeSize

    public init(_ title: Text, icon: Icon? = nil, detail: Text? = nil, paint: Paint = .ink, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.icon = icon
        self.detail = detail
        self.paint = paint
        self.trailing = trailing()
    }

    public init(_ title: LocalizedStringKey, icon: Icon? = nil, detail: Text? = nil, paint: Paint = .ink, @ViewBuilder trailing: () -> Trailing) {
        self.init(Text(title), icon: icon, detail: detail, paint: paint, trailing: trailing)
    }

    public var body: some View {
        let ink = isEnabled ? paint : .inkDisabled
        // Very large text gets a line of its own.
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            HStack(spacing: 12) {
                if let icon { IconView(icon, size: Metrics.row > 44 ? 22 : 18).foregroundStyle(ink.color).frame(minWidth: Metrics.row > 44 ? 26 : 20) }
                VStack(alignment: .leading, spacing: 2) {
                    title.type(.body, ink)
                    if let detail { detail.type(.caption, isEnabled ? .inkSoft : .inkDisabled) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, Metrics.row > 44 ? 8 : 6)
        .frame(minHeight: Metrics.row)
        .contentShape(Rectangle())
    }
}

public extension Row where Trailing == EmptyView {
    init(_ title: LocalizedStringKey, icon: Icon? = nil, detail: Text? = nil, paint: Paint = .ink) {
        self.init(title, icon: icon, detail: detail, paint: paint) { EmptyView() }
    }
}

/// A row that says something.
public struct ValueRow: View {
    private let title: LocalizedStringKey, icon: Icon?, value: String

    public init(_ title: LocalizedStringKey, icon: Icon? = nil, value: String) {
        self.title = title
        self.icon = icon
        self.value = value
    }

    public var body: some View {
        Row(title, icon: icon) { Text(verbatim: value).type(.body, .inkSoft).multilineTextAlignment(.trailing).textSelection(.enabled) }
            .accessibilityElement(children: .combine)
    }
}

/// A row that does something.
public struct ActionRow: View {
    private let title: LocalizedStringKey, icon: Icon?, detail: Text?, isDanger: Bool, showsChevron: Bool
    private let action: () -> Void

    public init(
        _ title: LocalizedStringKey, icon: Icon? = nil, detail: Text? = nil, isDanger: Bool = false, showsChevron: Bool = false, action: @escaping () -> Void
    ) {
        self.title = title
        self.icon = icon
        self.detail = detail
        self.isDanger = isDanger
        self.showsChevron = showsChevron
        self.action = action
    }

    public var body: some View {
        Button(action: action) {
            Row(title, icon: icon, detail: detail, paint: isDanger ? .danger : .ink) {
                if showsChevron { IconView(.chevronRight, size: 18).foregroundStyle(Paint.inkSoft.color) }
            }
        }
        .buttonStyle(RowPress())
    }
}

struct RowPress: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Paint.pressed.color : isHovered ? Paint.hovered.color : .clear)
            .onHover { isHovered = $0 }
            .environment(\.iconPressed, configuration.isPressed)
            .pressHaptic(configuration.isPressed)
    }
}

public struct SwitchRow: View {
    private let title: LocalizedStringKey, icon: Icon?, detail: Text?
    @Binding private var isOn: Bool

    public init(_ title: LocalizedStringKey, icon: Icon? = nil, detail: Text? = nil, isOn: Binding<Bool>) {
        self.title = title
        self.icon = icon
        self.detail = detail
        _isOn = isOn
    }

    public var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 12) {
                if let icon { IconView(icon, size: Metrics.row > 44 ? 22 : 18).frame(minWidth: Metrics.row > 44 ? 26 : 20) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(TypeStyle.body.font)
                    if let detail { detail.type(.caption, .inkSoft) }
                }
                .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(Paint.ink.color)
        }
        .toggleStyle(SwitchStyle())
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .frame(minHeight: Metrics.row)
    }
}

/// A row whose value is one of several. The choices open beside it.
public struct ChoiceRow<Value: Hashable>: View {
    private let title: LocalizedStringKey, icon: Icon?, options: [Option<Value>]
    @Binding private var selection: Value

    public init(_ title: LocalizedStringKey, icon: Icon? = nil, selection: Binding<Value>, options: [Option<Value>]) {
        self.title = title
        self.icon = icon
        self.options = options
        _selection = selection
    }

    public var body: some View {
        let current = options.first { $0.value == selection }?.title ?? ""
        MenuButton(items: options.map { option in
            MenuItem(option.title, icon: option.icon, isSelected: option.value == selection) { selection = option.value }
        }) {
            Row(title, icon: icon) {
                HStack(spacing: 4) {
                    Text(current).type(.body, .inkSoft).multilineTextAlignment(.trailing).contentTransition(.opacity)
                    IconView(.chevronUpDown, size: 16).foregroundStyle(Paint.inkSoft.color)
                }
            }
        }
        .buttonStyle(RowPress())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(current))
        .accessibilityAddTraits(.isButton)
        .selectionHaptic(selection)
    }
}

// MARK: - Pieces

/// A word with a sign in front of it: how something is.
public struct Status: View {
    private let text: Text, paint: Paint, isLive: Bool

    public init(_ text: Text, _ paint: Paint, isLive: Bool = false) {
        self.text = text
        self.paint = paint
        self.isLive = isLive
    }

    public var body: some View {
        HStack(spacing: 6) {
            LiveDot(paint, isPulsing: isLive)
            text.type(.caption, .inkSoft)
        }
    }
}

/// A computer: a small screen on its stand.
public struct ComputerTile: View {
    private let size: CGFloat, isOnline: Bool

    public init(size: CGFloat = 48, isOnline: Bool = false) {
        self.size = size
        self.isOnline = isOnline
    }

    public var body: some View {
        IconView(.computer, size: size * 0.54)
            .foregroundStyle((isOnline ? Paint.ink : .inkFaint).color)
            .frame(width: size, height: size)
            .background(Paint.raised.color, in: .rounded(size * Metrics.Radius.tile))
            .accessibilityHidden(true)
    }
}

/// One line about something going on, with an icon and room for one action.
public struct Banner<Action: View>: View {
    private let icon: Icon?, text: Text, paint: Paint, isBusy: Bool
    private let action: Action

    public init(_ text: Text, icon: Icon? = nil, paint: Paint = .ink, isBusy: Bool = false, @ViewBuilder action: () -> Action) {
        self.text = text
        self.icon = icon
        self.paint = paint
        self.isBusy = isBusy
        self.action = action()
    }

    public var body: some View {
        HStack(spacing: 10) {
            if isBusy { Spinner(size: 17).foregroundStyle(paint.color) } else if let icon { IconView(icon, size: 19).foregroundStyle(paint.dot.color) }
            text.type(.caption).fixedSize(horizontal: false, vertical: true)
            action
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .dock(.rounded(Metrics.Radius.control + 4))
    }
}

public extension Banner where Action == EmptyView {
    init(_ text: Text, icon: Icon? = nil, paint: Paint = .ink, isBusy: Bool = false) {
        self.init(text, icon: icon, paint: paint, isBusy: isBusy) { EmptyView() }
    }
}

/// A screen, or a part of one, with nothing on it yet: one drawn icon, one sentence, one thing to do.
public struct EmptyState<Actions: View>: View {
    private let icon: Icon, title: LocalizedStringKey, message: Text?
    private let actions: Actions

    public init(_ title: LocalizedStringKey, icon: Icon, message: Text? = nil, @ViewBuilder actions: () -> Actions) {
        self.title = title
        self.icon = icon
        self.message = message
        self.actions = actions()
    }

    public var body: some View {
        VStack(spacing: 14) {
            DrawnIcon(icon, size: 44)
                .foregroundStyle(Paint.accent.color)
                .frame(width: 84, height: 84)
                .background(Paint.raised.color, in: .rounded(26))
            Text(title).type(.title).multilineTextAlignment(.center)
            message?.type(.body, .inkSoft).multilineTextAlignment(.center)
            actions.padding(.top, 6)
        }
        .frame(maxWidth: 380)
        .padding(24)
        .accessibilityElement(children: .contain)
    }
}

/// The top of a screen: a title and what can be done here.
public struct ScreenHeader<Leading: View, Trailing: View>: View {
    private let title: Text, style: TypeStyle
    private let leading: Leading, trailing: Trailing

    public init(_ title: Text, style: TypeStyle = .display, @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.style = style
        self.leading = leading()
        self.trailing = trailing()
    }

    public var body: some View {
        HStack(spacing: 10) {
            leading
            title.type(style).lineLimit(1).minimumScaleFactor(0.6).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
            trailing
        }
        .frame(minHeight: Metrics.hit)
    }
}

public extension ScreenHeader where Leading == EmptyView {
    init(_ title: Text, style: TypeStyle = .display, @ViewBuilder trailing: () -> Trailing) {
        self.init(title, style: style, leading: { EmptyView() }, trailing: trailing)
    }
}
