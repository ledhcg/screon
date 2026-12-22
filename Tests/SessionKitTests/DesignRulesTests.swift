import Foundation
import Testing

/// `.claude/rules/design-system.md` as a test: the views of both apps are made of `DesignKit` and nothing else. It reads their sources, so a
/// system control, a colour made on the spot or an SF Symbol fails here instead of on someone's screen.
@Suite("Design rules", .timeLimit(.minutes(1)))
struct DesignRulesTests {
    private static let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    /// The lines of both apps that are code, by file.
    private static func lines(of directories: [String] = ["App/ScreonApp", "Helper/ScreonHelper"]) throws -> [(place: String, text: String)] {
        var result: [(String, String)] = []
        for directory in directories {
            let files = FileManager.default.enumerator(at: root.appendingPathComponent(directory), includingPropertiesForKeys: nil)?
                .compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" } ?? []
            try #require(!files.isEmpty, "no sources in \(directory)")
            for file in files {
                for (index, line) in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").enumerated() {
                    let text = line.trimmingCharacters(in: .whitespaces)
                    if !text.hasPrefix("//") { result.append(("\(file.lastPathComponent):\(index + 1)", text)) }
                }
            }
        }
        return result
    }

    private static func offences(_ pattern: String, allowing exceptions: [String] = []) throws -> String {
        let expression = try Regex(pattern)
        return try lines().filter { line in
            line.text.contains(expression) && !exceptions.contains { line.place.hasPrefix($0) }
        }.map { "\($0.place): \($0.text)" }.joined(separator: "\n")
    }

    @Test func noSystemControls() throws {
        for (pattern, instead) in [
            (#"\b(List|Form|Section|GroupBox)\s*[({]"#, "Panel and Row"),
            (#"\bNavigation(Stack|SplitView|View|Link)\b|\.toolbar\s*[({]|\bToolbarItem"#, "ScreenHeader"),
            (#"\.sheet\("#, ".panel"), (#"\.(alert|confirmationDialog)\("#, ".dialog"),
            (#"(^|[^.\w])(Menu|Picker)\s*[({]|\.contextMenu"#, "MenuButton, ChoiceRow or Segments"),
            (#"(^|[^.\w])(Toggle|TextField|SecureField|ProgressView|ContentUnavailableView|Divider|LabeledContent|DisclosureGroup)\s*[({]"#, "the ones of DesignKit"),
            (#"\.buttonStyle\(\.(bordered|borderedProminent|borderless|link|plain|glass)"#, "ActionStyle, RoundStyle, KeyStyle or PressableStyle"),
        ] {
            let found = try Self.offences(pattern)
            #expect(found.isEmpty, "use \(instead):\n\(found)")
        }
    }

    @Test func noSystemIcons() throws {
        let found = try Self.offences(#"systemImage|systemName|systemSymbolName"#)
        #expect(found.isEmpty, "use IconView with an Icon:\n\(found)")
    }

    @Test func noColoursSizesOrGlassOfTheirOwn() throws {
        // The glow behind a finished orb belongs to the orb.
        let glow = ["ScanView.swift", "PairingView.swift", "OrbGlow.swift"]
        let colours = try Self.offences(#"(^|[^r])Color\((red|white|hue|\.sRGB)|Color\.(red|blue|green|orange|yellow|gray|accentColor)\b|foregroundStyle\(\.(secondary|tertiary|primary|white|red|orange|green|blue|tint)"#, allowing: glow)
        #expect(colours.isEmpty, "use Paint:\n\(colours)")
        let sizes = try Self.offences(#"\.font\(\.system\(size|\.font\(\.(body|headline|title|caption|footnote|subheadline|callout)"#)
        #expect(sizes.isEmpty, "use type(_:):\n\(sizes)")
        let glass = try Self.offences(#"(ultraThin|thin|regular|thick)Material|UIBlurEffect|glassEffect|\.tint\(Paint"#, allowing: ["Views.swift"]) // the system's Paste button takes a tint
        #expect(glass.isEmpty, "surfaces are solid:\n\(glass)")
    }

    @Test func everyCornerIsContinuous() throws {
        let found = try Self.offences(#"RoundedRectangle\(cornerRadius:"#)
        #expect(found.isEmpty, "use .rounded(Metrics.Radius…):\n\(found)")
        let kit = try Self.lines(of: ["Sources/DesignKit"]).filter { $0.text.contains("RoundedRectangle(cornerRadius:") && !$0.text.contains(".continuous") }
        #expect(kit.isEmpty)
    }

    /// The orb brings its own colours: neither app may offer to choose them.
    @Test func nobodyChoosesTheColoursOfAnOrb() throws {
        let found = try Self.offences(#"OrbPalettePicker|setPalette|"orbPalette""#, allowing: ["HelperModel.swift"]) // forgets what an older version saved
        #expect(found.isEmpty, "\(found)")
    }

    /// Every touch is felt: each button style of the package adds the press haptic.
    @Test func everyButtonStyleGivesHapticFeedback() throws {
        let text = try Self.lines(of: ["Sources/DesignKit"]).map(\.text)
        let starts = text.indices.filter { text[$0].contains(": ButtonStyle {") }
        try #require(starts.count >= 5)
        for start in starts where !text[start].contains("struct PlainPress") {
            let body = text[start...].dropFirst().prefix { !$0.contains(": ButtonStyle {") && !$0.hasPrefix("public struct") }
            #expect(body.contains { $0.contains("pressHaptic") }, "no haptic: \(text[start])")
        }
    }
}
