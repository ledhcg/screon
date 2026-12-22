import SwiftUI

/// A row that is a button and whose words come from the Mac (a window, a menu item, an app), so they are shown as they are: never looked up
/// as a translation and never read as Markdown.
public struct ItemRow<Leading: View, Trailing: View>: View {
    private let title: String, detail: String?
    private let leading: Leading, trailing: Trailing
    private let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    public init(
        _ title: String, detail: String? = nil, action: @escaping () -> Void, @ViewBuilder leading: () -> Leading, @ViewBuilder trailing: () -> Trailing
    ) {
        self.title = title
        self.detail = detail
        self.action = action
        self.leading = leading()
        self.trailing = trailing()
    }

    public var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                leading
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: title).type(.body, isEnabled ? .ink : .inkDisabled).lineLimit(2)
                    if let detail { Text(verbatim: detail).type(.caption, isEnabled ? .inkSoft : .inkDisabled).lineLimit(1) }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                trailing
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: Metrics.row)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPress())
    }
}

public extension ItemRow where Leading == EmptyView {
    init(_ title: String, detail: String? = nil, action: @escaping () -> Void, @ViewBuilder trailing: () -> Trailing) {
        self.init(title, detail: detail, action: action, leading: { EmptyView() }, trailing: trailing)
    }
}

/// The picture of an app of the Mac, or an empty tile until it arrives. It keeps its own colours.
public struct AppTile: View {
    private let image: Image?, size: CGFloat

    public init(_ image: Image?, size: CGFloat) {
        self.image = image
        self.size = size
    }

    public var body: some View {
        let shape = RoundedRectangle.rounded(size * Metrics.Radius.tile)
        ZStack {
            if let image { image.resizable().interpolation(.high) } else { shape.fill(Paint.raised.color) }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .accessibilityHidden(true)
    }
}

/// How many new things there are.
public struct CountBadge: View {
    private let count: Int

    public init(_ count: Int) { self.count = count }

    public var body: some View {
        Text(verbatim: String(count))
            .font(TypeStyle.caption.font.weight(.bold)).monospacedDigit()
            .foregroundStyle(Paint.onAccent.color)
            .padding(.horizontal, 7)
            .frame(minWidth: 22, minHeight: 22)
            .background(Paint.accent.color, in: Capsule())
    }
}

/// Side by side choices of any number that scroll, on a dock: the tabs over a Mac window. The selection slides to the new one.
public struct DockTabs<ID: Hashable>: View {
    public struct Item: Identifiable {
        public let id: ID
        let title: String, identifier: String

        public init(_ id: ID, title: String, identifier: String) {
            self.id = id
            self.title = title
            self.identifier = identifier
        }
    }

    private let items: [Item], selection: ID?
    private let select: (ID) -> Void
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ items: [Item], selection: ID?, select: @escaping (ID) -> Void) {
        self.items = items
        self.selection = selection
        self.select = select
    }

    public var body: some View {
        // In the middle while they fit; more tabs than that scroll.
        ViewThatFits(in: .horizontal) {
            tabs
            ScrollView(.horizontal, showsIndicators: false) { tabs }
        }
    }

    private var tabs: some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                let isSelected = item.id == selection
                Button { select(item.id) } label: {
                    Text(verbatim: item.title)
                        .font(TypeStyle.caption.font.weight(.semibold))
                        .lineLimit(1)
                        .foregroundStyle((isSelected ? Paint.onAccent : .ink).color)
                        .padding(.horizontal, 16)
                        .frame(maxWidth: 220, minHeight: Metrics.hit)
                        .background {
                            if isSelected { Capsule().fill(Paint.accent.color).padding(4).matchedGeometryEffect(id: "tab", in: space) }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(PressableStyle())
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityIdentifier(item.identifier)
            }
        }
        .fixedSize()
        .dock(Capsule())
        .animation(Motion.when(reduceMotion, Motion.change), value: selection)
    }
}

#if canImport(UIKit)
import UIKit

public extension Icon {
    /// For UIKit views: a template picture, coloured by the view that shows it.
    @MainActor func image(size: CGFloat = 20, isBold: Bool = false) -> UIImage {
        let rect = CGRect(x: 0, y: 0, width: size, height: size)
        return UIGraphicsImageRenderer(size: rect.size).image { context in
            let lines = IconLibrary.shared.stroke(self).applying(IconLibrary.fit(rect)).cgPath
                .copy(strokingWithWidth: size / 24 * (isBold ? 2.3 : 1.75), lineCap: .round, lineJoin: .round, miterLimit: 10)
            context.cgContext.addPath(lines)
            context.cgContext.fillPath()
            context.cgContext.addPath(IconLibrary.shared.fill(self).applying(IconLibrary.fit(rect)).cgPath)
            context.cgContext.fillPath()
        }.withRenderingMode(.alwaysTemplate)
    }
}

/// How far something has come, for UIKit views over a Mac screen.
@MainActor
public final class ChromeProgress: UIView {
    private let bar = UIView()
    public var fraction: Double = 0 { didSet { setNeedsLayout() } }

    public override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = Paint.pressed.chrome
        bar.backgroundColor = Paint.accent.chrome
        addSubview(bar)
        clipsToBounds = true
        isAccessibilityElement = true
        accessibilityTraits = .updatesFrequently
    }

    public required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    public override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: 6) }

    public override var accessibilityValue: String? {
        get { min(1, max(0, fraction)).formatted(.percent.precision(.fractionLength(0))) }
        set {}
    }

    public override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
        bar.layer.cornerRadius = bounds.height / 2
        bar.frame = CGRect(x: 0, y: 0, width: bounds.width * min(1, max(0, fraction)), height: bounds.height)
    }
}

/// An icon button for UIKit views over a Mac screen. It is hit 44 pt wide and high whatever its frame.
@MainActor
public final class ChromeIconButton: UIButton {
    public convenience init(_ icon: Icon, action: @escaping () -> Void) {
        var configuration = UIButton.Configuration.plain()
        configuration.image = icon.image(size: 18, isBold: true)
        configuration.baseForegroundColor = Paint.ink.chrome
        self.init(configuration: configuration, primaryAction: UIAction { _ in
            Haptics.tap()
            action()
        })
    }

    public override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        bounds.insetBy(dx: min(0, (bounds.width - 44) / 2), dy: min(0, (bounds.height - 44) / 2)).contains(point)
    }
}
#endif
