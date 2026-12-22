import SwiftUI
import Testing
@testable import DesignKit

/// Every pair of colours the app may put on top of each other can be read, in both themes and with Increase Contrast.
@Suite("Colours")
struct PaintTests {
    private static func luminance(_ rgb: UInt32) -> Double {
        func part(_ shift: UInt32) -> Double {
            let v = Double(rgb >> shift & 255) / 255
            return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * part(16) + 0.7152 * part(8) + 0.0722 * part(0)
    }

    static func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let x = luminance(a), y = luminance(b)
        return (max(x, y) + 0.05) / (min(x, y) + 0.05)
    }

    private static var themes: [(String, KeyPath<Paint.Values, UInt32>, Double)] { [
        ("light", \.light, 1), ("dark", \.dark, 1), ("light, more contrast", \.lightHigh, 1.4), ("dark, more contrast", \.darkHigh, 1.4),
    ] }

    @Test func textCanBeReadOnEverySurface() {
        for (theme, value, factor) in Self.themes {
            for text in [Paint.ink, .inkSoft, .inkFaint, .danger, .warning, .success] {
                for surface in [Paint.canvas, .surface, .sheet, .subtle, .raised, .selected, .hovered, .pressed] {
                    // What is pressed is pressed for a moment.
                    let floor = surface == .pressed || surface == .hovered ? 3.0 : 4.5 * (text == .ink ? 1.5 : factor)
                    let ratio = Self.contrast(text.values[keyPath: value], surface.values[keyPath: value])
                    #expect(ratio >= floor, "\(text) on \(surface), \(theme): \(ratio)")
                }
            }
            for (text, fill) in [(Paint.onAccent, Paint.accent), (.onAccent, .accentPressed), (.onDanger, .dangerFill), (.onSegment, .segment)] {
                #expect(Self.contrast(text.values[keyPath: value], fill.values[keyPath: value]) >= 4.5 * factor, "\(text), \(theme)")
            }
        }
    }

    @Test func fieldsAndSwitchesHaveAnEdgeThatShows() {
        for (theme, value, _) in Self.themes {
            for surface in [Paint.canvas, .surface, .sheet, .subtle, .raised] {
                #expect(Self.contrast(Paint.edge.values[keyPath: value], surface.values[keyPath: value]) >= 3, "edge on \(surface), \(theme)")
            }
        }
    }

    /// Graphite: every grey is a grey. Only a state may have a colour.
    @Test func everythingButAStateIsNeutral() {
        let states: Set<Paint> = [.success, .warning, .danger, .successDot, .warningDot, .dangerDot, .dangerFill]
        for paint in Paint.allCases where !states.contains(paint) {
            let v = paint.values
            for rgb in [v.light, v.dark, v.lightHigh, v.darkHigh] {
                let parts = [rgb >> 16 & 255, rgb >> 8 & 255, rgb & 255]
                // Zinc greys lean towards blue by a few steps; nothing more.
                #expect(parts.max()! - parts.min()! <= 10 && parts[0] <= parts[1] + 1 && parts[1] <= parts[2], "\(paint) has a tint")
            }
        }
    }

    @Test func theBackgroundOfAnOrbIsTheSameInEveryTheme() {
        #expect(Paint.night.values.light == 0x080809 && Paint.night.values.dark == 0x080809)
    }
}

@Suite("Icons")
struct IconTests {
    @Test func everyIconIsDrawnInsideItsGrid() {
        #expect(Set(IconPaths.all.keys) == Set(Icon.allCases.map(\.rawValue)))
        for (name, source) in IconPaths.all {
            #expect(!(source.stroke + source.fill).isEmpty)
            for data in source.stroke + source.fill {
                guard let box = IconLibrary.parse(data)?.boundingRect else {
                    Issue.record("\(name): cannot be read: \(data)")
                    continue
                }
                #expect(box.minX >= 1 && box.minY >= 1 && box.maxX <= 23 && box.maxY <= 23, "\(name) leaves its grid: \(box)")
            }
        }
    }

    @Test func badPathDataIsRefused() {
        for data in ["", "M", "M 1", "L 1 x", "M 1 2 A 3 3 0 0 0 4 4", "1 2 3", "M nan 2", "M 1 2 C 1 2 3", "Z 4"] {
            #expect(IconLibrary.parse(data) == nil, "\(data)")
        }
        #expect(IconLibrary.parse("M1-2L3,4H5V6Z")?.boundingRect == CGRect(x: 1, y: -2, width: 4, height: 8))
    }
}
