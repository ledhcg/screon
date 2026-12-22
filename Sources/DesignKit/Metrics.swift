import SwiftUI

/// Sizes. A 4 pt grid; every corner is continuous.
public enum Metrics {
    public enum Radius {
        public static let small: CGFloat = 8
        #if os(macOS)
        public static let control: CGFloat = 8
        public static let card: CGFloat = 12
        #else
        public static let control: CGFloat = 12
        public static let card: CGFloat = 16
        #endif
        public static let sheet: CGFloat = 28
        /// A computer tile or an app icon, as a share of its side.
        public static let tile: CGFloat = 0.26
    }

    #if os(macOS)
    /// The smallest thing to hit, a row, a button.
    public static let hit: CGFloat = 28
    public static let row: CGFloat = 40
    public static let button: CGFloat = 32
    #else
    public static let hit: CGFloat = 44
    public static let row: CGFloat = 52
    public static let button: CGFloat = 48
    #endif
    /// A key of the key bar and of the sidebar.
    public static let key = CGSize(width: 44, height: 40)
}

public extension Shape where Self == RoundedRectangle {
    static func rounded(_ radius: CGFloat) -> RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }
}

/// Text styles. All follow the text size setting.
public enum TypeStyle: CaseIterable, Sendable {
    case display, title, heading, body, label, caption, mono

    public var font: Font {
        #if os(macOS)
        switch self {
        case .display: .system(.title).weight(.semibold)
        case .title: .system(.title2).weight(.semibold)
        case .heading: .system(.headline)
        case .body: .system(.body)
        case .label: .system(.body).weight(.medium)
        case .caption: .system(.callout)
        case .mono: .system(.body, design: .monospaced)
        }
        #else
        switch self {
        case .display: .system(.title).weight(.semibold)
        case .title: .system(.title3).weight(.semibold)
        case .heading: .system(.headline)
        case .body: .system(.callout)
        case .label: .system(.callout).weight(.semibold)
        case .caption: .system(.footnote)
        case .mono: .system(.footnote, design: .monospaced)
        }
        #endif
    }
}

public extension View {
    func type(_ style: TypeStyle, _ paint: Paint = .ink) -> some View { font(style.font).foregroundStyle(paint.color) }
}
