import SwiftUI

/// Screon's own icons: outlines on a 24 pt grid, drawn from paths (`IconPaths`), so they scale with the text beside them.
public enum Icon: String, CaseIterable, Sendable {
    case computer, screen, windows, window, windowAdd, network, offline, weakSignal, scan, add, send, settings, sliders, more, close, check
    case chevronDown, chevronUp, chevronRight, chevronLeft, chevronUpDown
    case key, lock, shield, shieldAlert, trash, edit, play, eye, eyeOff, alert, info, search
    case keyboard, extraKeys, dragLock, pointer, pointerClick, pointerHide, touch, trackpad, tapDrag, follow
    case fit, fill, actualSize, zoomReset, matchDevice, sidebarLeft, sidebarRight, sidebarOff
    case quality, sharp, speed, gauge, scroll, pinch, stylus, clipboard, download, undo, refresh
    case minimize, closeWindow, menu, grid, stack, power, phone, tablet, devices, clock, orb, digits, move, file, copy, exit
    case sun, moon, language, person, airPointer, microphone, gamepad, swap, spaces
}

/// The lines of an icon, as one shape of its frame. `trim` it to let an icon draw itself.
public struct IconLines: Shape {
    let icon: Icon

    public func path(in rect: CGRect) -> Path { IconLibrary.shared.stroke(icon).applying(IconLibrary.fit(rect)) }
}

private struct IconSolids: Shape {
    let icon: Icon

    func path(in rect: CGRect) -> Path { IconLibrary.shared.fill(icon).applying(IconLibrary.fit(rect)) }
}

/// An icon in the colour of the text around it. Decoration unless it has a label of its own.
public struct IconView: View {
    private let icon: Icon
    private let isBold: Bool
    @ScaledMetric private var size: CGFloat
    /// 0...1: how much of it is drawn.
    private let drawn: Double

    public init(_ icon: Icon, size: CGFloat = 22, isBold: Bool = false, drawn: Double = 1) {
        self.icon = icon
        self.isBold = isBold
        self.drawn = drawn
        _size = ScaledMetric(wrappedValue: size, relativeTo: .body)
    }

    public var body: some View {
        ZStack {
            IconLines(icon: icon).trim(from: 0, to: drawn)
                .stroke(style: StrokeStyle(lineWidth: size / 24 * (isBold ? 2.3 : 1.75), lineCap: .round, lineJoin: .round))
            IconSolids(icon: icon).opacity(drawn >= 1 ? 1 : 0)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// An icon that draws itself once when it appears, for the one thing a screen is about.
public struct DrawnIcon: View {
    private let icon: Icon
    private let size: CGFloat
    @State private var drawn = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(_ icon: Icon, size: CGFloat = 40) {
        self.icon = icon
        self.size = size
    }

    public var body: some View {
        IconView(icon, size: size, drawn: reduceMotion ? 1 : drawn)
            .onAppear { withAnimation(.easeInOut(duration: 0.7).delay(0.1)) { drawn = 1 } }
            .id(icon)
    }
}

/// The parsed paths. Read once, then only looked up.
final class IconLibrary: Sendable {
    static let shared = IconLibrary()
    private let strokes: [Icon: Path], fills: [Icon: Path]

    private init() {
        var strokes: [Icon: Path] = [:], fills: [Icon: Path] = [:]
        for icon in Icon.allCases {
            let source = IconPaths.all[icon.rawValue]
            strokes[icon] = Self.join(source?.stroke ?? [])
            fills[icon] = Self.join(source?.fill ?? [])
        }
        (self.strokes, self.fills) = (strokes, fills)
    }

    func stroke(_ icon: Icon) -> Path { strokes[icon] ?? Path() }
    func fill(_ icon: Icon) -> Path { fills[icon] ?? Path() }

    static func fit(_ rect: CGRect) -> CGAffineTransform {
        let scale = min(rect.width, rect.height) / 24
        return CGAffineTransform(translationX: rect.midX - 12 * scale, y: rect.midY - 12 * scale).scaledBy(x: scale, y: scale)
    }

    private static func join(_ sources: [String]) -> Path {
        var path = Path()
        for source in sources { if let part = parse(source) { path.addPath(part) } }
        return path
    }

    /// SVG path data with absolute M L H V C Q Z. Nil for anything else.
    static func parse(_ data: String) -> Path? {
        var path = Path(), numbers: [CGFloat] = [], command: Character?, point = CGPoint.zero, token = "", isValid = true
        func finishNumber() {
            guard !token.isEmpty else { return }
            if let value = Double(token), value.isFinite { numbers.append(value) } else { isValid = false }
            token = ""
        }
        func finishCommand() {
            finishNumber()
            defer { numbers = [] }
            guard let letter = command else {
                if !numbers.isEmpty { isValid = false }
                return
            }
            let step = ["M": 2, "L": 2, "H": 1, "V": 1, "C": 6, "Q": 4, "Z": 0][letter] ?? -1
            guard step >= 0, step == 0 ? numbers.isEmpty : !numbers.isEmpty && numbers.count % step == 0 else {
                isValid = false
                return
            }
            if letter == "Z" { path.closeSubpath() }
            for (index, start) in Swift.stride(from: 0, to: numbers.count, by: max(1, step)).enumerated() {
                let n = numbers[start..<(start + step)].map { $0 }
                switch letter {
                case "M":
                    point = CGPoint(x: n[0], y: n[1])
                    if index == 0 { path.move(to: point) } else { path.addLine(to: point) }
                case "L", "H", "V":
                    point = letter == "L" ? CGPoint(x: n[0], y: n[1]) : letter == "H" ? CGPoint(x: n[0], y: point.y) : CGPoint(x: point.x, y: n[0])
                    path.addLine(to: point)
                case "C":
                    point = CGPoint(x: n[4], y: n[5])
                    path.addCurve(to: point, control1: CGPoint(x: n[0], y: n[1]), control2: CGPoint(x: n[2], y: n[3]))
                default:
                    point = CGPoint(x: n[2], y: n[3])
                    path.addQuadCurve(to: point, control: CGPoint(x: n[0], y: n[1]))
                }
            }
        }
        for character in data {
            if character.isLetter {
                finishCommand()
                command = character
            } else if character == "," || character.isWhitespace {
                finishNumber()
            } else {
                if character == "-", !token.isEmpty { finishNumber() }
                token.append(character)
            }
        }
        finishCommand()
        return isValid && !path.isEmpty ? path : nil
    }
}
