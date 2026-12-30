import SwiftUI

extension EnvironmentValues {
    @Entry var iconPressed: Bool? = nil
}

enum IconMotion: String, Sendable {
    case pulse, contract, expand, turn, reverse, spin, blink, draw
    case up, down, left, right, fly, point, scroll

    func transform(at progress: Double, anchor: CGPoint) -> CGAffineTransform {
        let amount = sin(.pi * progress)
        let pivot = CGAffineTransform(translationX: anchor.x, y: anchor.y)
        func scale(_ x: Double, _ y: Double) -> CGAffineTransform {
            pivot.scaledBy(x: x, y: y).translatedBy(x: -anchor.x, y: -anchor.y)
        }
        func rotate(_ angle: Double) -> CGAffineTransform {
            pivot.rotated(by: angle).translatedBy(x: -anchor.x, y: -anchor.y)
        }
        switch self {
        case .pulse: return scale(1 + 0.11 * amount, 1 + 0.11 * amount)
        case .contract: return scale(1 - 0.2 * amount, 1 - 0.2 * amount)
        case .expand: return scale(1 + 0.18 * amount, 1 + 0.18 * amount)
        case .turn: return rotate(.pi / 4 * amount)
        case .reverse: return rotate(-.pi / 5 * amount)
        case .spin: return rotate(.pi * progress)
        case .blink: return scale(1, 1 - 0.92 * amount)
        case .draw: return .identity
        case .up: return CGAffineTransform(translationX: 0, y: -2 * amount)
        case .down: return CGAffineTransform(translationX: 0, y: 1.6 * amount)
        case .left: return CGAffineTransform(translationX: -2 * amount, y: 0)
        case .right: return CGAffineTransform(translationX: 2 * amount, y: 0)
        case .fly: return CGAffineTransform(translationX: 1.8 * amount, y: -1.8 * amount)
        case .point: return CGAffineTransform(translationX: -1.5 * amount, y: -1.5 * amount)
        case .scroll: return CGAffineTransform(translationX: 0, y: 2 * sin(2 * .pi * progress))
        }
    }
}

/// Paths stay in source order so still and moving lines share a single stroke.
struct IconArtwork: Sendable {
    let motion: IconMotion
    let anchor: CGPoint
    let parts: [Path]
    let strokeCount: Int
    let moving: Set<Int>

    init?(icon: Icon, strokes: [String], fills: [String], motion: IconMotion, moving: [Int]) {
        let paths = (strokes + fills).compactMap(IconLibrary.parse)
        guard paths.count == strokes.count + fills.count, !moving.isEmpty,
              moving.allSatisfy(paths.indices.contains), Set(moving).count == moving.count else { return nil }
        let bounds = moving.reduce(CGRect.null) { $0.union(paths[$1].boundingRect) }
        anchor = icon == .gauge ? CGPoint(x: 12, y: 14.5) : CGPoint(x: bounds.midX, y: bounds.midY)
        self.motion = motion
        self.moving = Set(moving)
        parts = paths
        strokeCount = strokes.count
    }

    func path(fill: Bool, progress: Double) -> Path {
        var result = Path()
        let transform = motion.transform(at: progress, anchor: anchor)
        let indices = fill ? strokeCount..<parts.count : 0..<strokeCount
        for index in indices {
            if progress < 1, moving.contains(index) {
                if motion == .draw {
                    result.addPath(parts[index].trimmedPath(from: 0, to: progress))
                } else {
                    result.addPath(parts[index], transform: transform)
                }
            } else {
                result.addPath(parts[index])
            }
        }
        return result
    }
}
