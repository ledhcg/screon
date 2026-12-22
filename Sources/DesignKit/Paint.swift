import SwiftUI

/// The colours of Screon: Graphite Monochrome (`docs/graphite-design-system.vi.md`). Neutral greys, black and white; colour only for a state that
/// means something. Views use these names and nothing else; `PaintTests` computes the contrast of every permitted pair.
///
/// The orb has its own colours (`OrbPalette`) and does not use any of these.
public enum Paint: String, CaseIterable, Sendable {
    /// Behind everything.
    case canvas
    /// Cards, panels, bars.
    case surface
    /// Sheets, menus, dialogs: what lies above the rest.
    case sheet
    /// Fields, and groups on a sheet.
    case subtle
    /// Secondary buttons, keys, icon tiles.
    case raised
    case hovered, pressed
    /// The chosen row of a sidebar.
    case selected
    /// Text and icons, second lines, details, and what cannot be used now.
    case ink, inkSoft, inkFaint, inkDisabled
    /// The edge of a field or of an empty switch.
    case edge
    /// Lines between rows; the edge of a card.
    case line, rim
    /// Around what the keyboard is on.
    case focus
    /// The primary action and what is on: near black on light, near white on dark.
    case accent, accentPressed, onAccent, accentDisabled
    /// The chosen part of a segmented control.
    case segment, onSegment
    /// States, as text.
    case success, warning, danger
    /// States, as a dot. Always with a word beside it.
    case successDot, warningDot, dangerDot, offlineDot
    /// The fill of a button that deletes or ends something.
    case dangerFill, onDanger
    /// Behind an orb and the camera, in any theme.
    case night

    struct Values: Sendable { let light, dark, lightHigh, darkHigh: UInt32 }

    var values: Values {
        switch self {
        case .canvas: .init(0xF5F5F5, 0x101012)
        case .surface: .init(0xFFFFFF, 0x1C1C1F, 0xFFFFFF, 0x161618)
        case .sheet: .init(0xFFFFFF, 0x252529, 0xFFFFFF, 0x1C1C1F)
        case .subtle: .init(0xF0F0F1, 0x161618)
        case .raised: .init(0xEDEDEF, 0x2B2B30)
        case .hovered: .init(0xE5E5E7, 0x343438)
        case .pressed: .init(0xDADADC, 0x3C3C41)
        case .selected: .init(0xE8E8EA, 0x323237)
        case .ink: .init(0x18181B, 0xF4F4F5, 0x000000, 0xFFFFFF)
        case .inkSoft: .init(0x52525B, 0xB4B4BC, 0x27272A, 0xE4E4E7)
        // A little darker than the proposal (71717A), which stayed below 4.5:1 on the canvas and in fields.
        case .inkFaint: .init(0x66666E, 0xA1A1AA, 0x3F3F46, 0xD4D4D8)
        case .inkDisabled: .init(0xA1A1AA, 0x6F6F77, 0x71717A, 0xA1A1AA)
        case .edge: .init(0x888890, 0x777780, 0x3F3F46, 0xB4B4BC)
        case .line: .init(0xE4E4E7, 0x2D2D32, 0x888890, 0x777780)
        case .rim: .init(0xE0E0E3, 0x303035, 0x71717A, 0xA1A1AA)
        case .focus: .init(0x52525B, 0xD4D4D8, 0x000000, 0xFFFFFF)
        case .accent: .init(0x18181B, 0xF4F4F5, 0x000000, 0xFFFFFF)
        case .accentPressed: .init(0x3F3F46, 0xD4D4D8)
        case .onAccent: .init(0xFFFFFF, 0x18181B, 0xFFFFFF, 0x000000)
        case .accentDisabled: .init(0xE7E7E9, 0x2D2D32)
        case .segment: .init(0xFFFFFF, 0xF4F4F5, 0x000000, 0xFFFFFF)
        case .onSegment: .init(0x18181B, 0x18181B, 0xFFFFFF, 0x000000)
        case .success: .init(0x166534, 0x86EFAC, 0x14532D, 0xBBF7D0)
        case .warning: .init(0x92400E, 0xFCD34D, 0x78350F, 0xFDE68A)
        case .danger: .init(0xB91C1C, 0xFCA5A5, 0x7F1D1D, 0xFECACA)
        case .successDot: .init(0x34C759, 0x34C759, 0x166534, 0x86EFAC)
        case .warningDot: .init(0xF5A524, 0xF5A524, 0x92400E, 0xFCD34D)
        case .dangerDot: .init(0xEF4444, 0xEF4444, 0xB91C1C, 0xFCA5A5)
        case .offlineDot: .init(0x888891, 0x888891, 0x52525B, 0xB4B4BC)
        case .dangerFill: .init(0xB91C1C, 0xEF4444, 0x7F1D1D, 0xF87171)
        case .onDanger: .init(0xFFFFFF, 0x18181B, 0xFFFFFF, 0x000000)
        case .night: .init(0x080809, 0x080809)
        }
    }

    /// How a state looks as a dot.
    public var dot: Paint {
        switch self {
        case .success: .successDot
        case .warning: .warningDot
        case .danger: .dangerDot
        case .inkFaint, .inkSoft, .inkDisabled: .offlineDot
        default: self
        }
    }

    public var color: Color {
        Self.cache[self] ?? .clear
    }

    private static let cache: [Paint: Color] = Dictionary(uniqueKeysWithValues: allCases.map { ($0, $0.adaptive) })

    private var adaptive: Color {
        let v = values
        #if canImport(UIKit)
        return Color(UIColor { traits in
            let high = traits.accessibilityContrast == .high
            return UIColor(rgb: traits.userInterfaceStyle == .dark ? (high ? v.darkHigh : v.dark) : (high ? v.lightHigh : v.light))
        })
        #else
        return Color(NSColor(name: nil) { appearance in
            let name = appearance.bestMatch(from: [.aqua, .darkAqua, .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
            let rgb = switch name {
            case .darkAqua?: v.dark
            case .accessibilityHighContrastAqua?: v.lightHigh
            case .accessibilityHighContrastDarkAqua?: v.darkHigh
            default: v.light
            }
            return NSColor(srgbRed: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255, alpha: 1)
        })
        #endif
    }

    #if canImport(UIKit)
    /// For UIKit views and layers over a Mac screen, which is always dark.
    public var chrome: UIColor { UIColor(rgb: values.dark) }
    #endif
}

private extension Paint.Values {
    init(_ light: UInt32, _ dark: UInt32, _ lightHigh: UInt32? = nil, _ darkHigh: UInt32? = nil) {
        self.init(light: light, dark: dark, lightHigh: lightHigh ?? light, darkHigh: darkHigh ?? dark)
    }
}

#if canImport(UIKit)
private extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: Double(rgb >> 16 & 255) / 255, green: Double(rgb >> 8 & 255) / 255, blue: Double(rgb & 255) / 255, alpha: 1)
    }
}
#endif

public extension ShapeStyle where Self == Color {
    static func paint(_ paint: Paint) -> Color { paint.color }
}

/// The theme a person chose. Controls over a Mac screen and everything around an orb stay dark in any of them.
public enum ThemeChoice: String, CaseIterable, Sendable {
    case system, light, dark

    public static let key = "theme"
    public var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

public extension View {
    /// Makes a part of the screen dark in any theme (over a Mac screen, around an orb).
    func alwaysDark() -> some View { environment(\.colorScheme, .dark) }
}
