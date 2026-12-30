import SwiftUI

extension EnvironmentValues {
    @Entry var iconPressed: Bool? = nil
}

/// A local clock for a group of paths. A step ends on a rotational symmetry of the artwork.
struct IconTrack: Sendable {
    enum Curve: String, Sendable {
        case bounce, arc, flick, swing, step, draw

        func amount(_ t: Double) -> Double {
            func smooth(_ x: Double) -> Double { x * x * (3 - 2 * x) }
            switch self {
            case .bounce: return t < 0.38 ? smooth(t / 0.38) : smooth((1 - t) / 0.62)
            case .arc: return pow(sin(.pi * t), 2)
            case .flick:
                if t < 0.2 { return -0.23 * smooth(t / 0.2) }
                if t < 0.52 { return 1.23 * smooth((t - 0.2) / 0.32) - 0.23 }
                return smooth((1 - t) / 0.48)
            case .swing: return sin(2 * .pi * t) * (1 - t) * 1.32
            case .step, .draw: return smooth(t)
            }
        }
    }

    let curve: Curve
    let parts: [Int]
    let offset, scale: CGPoint
    var pivot: CGPoint?
    let time: ClosedRange<Double>
    let angle: Double

    init(_ curve: Curve, parts: [Int], offset: CGPoint = .zero, scale: CGPoint = CGPoint(x: 1, y: 1),
         pivot: CGPoint? = nil, time: ClosedRange<Double> = 0...1, angle: Double = 0) {
        self.curve = curve
        self.parts = parts
        self.offset = offset
        self.scale = scale
        self.pivot = pivot
        self.time = time
        self.angle = angle
    }

    func append(_ part: Path, to path: inout Path, at progress: Double) {
        guard progress < time.upperBound, let pivot else { return path.addPath(part) }
        let t = max(0, progress - time.lowerBound) / (time.upperBound - time.lowerBound)
        let amount = curve.amount(t)
        if curve == .draw {
            path.addPath(part.trimmedPath(from: 0, to: amount))
            return
        }
        // The rotation can advance a full step while the shape compresses and recovers.
        let stretch = curve == .step ? Curve.arc.amount(t) : amount
        let transform = CGAffineTransform(translationX: pivot.x + offset.x * amount, y: pivot.y + offset.y * amount)
            .rotated(by: angle * .pi / 180 * amount)
            .scaledBy(x: 1 + (scale.x - 1) * stretch, y: 1 + (scale.y - 1) * stretch)
            .translatedBy(x: -pivot.x, y: -pivot.y)
        path.addPath(part, transform: transform)
    }
}

/// Resolve pivots and path ownership once. Preserve source order, including the winding of fills.
struct IconArtwork: Sendable {
    let parts: [Path]
    let strokeCount: Int
    private let tracks: [IconTrack?]

    init?(strokes: [String], fills: [String], motion: [IconTrack]) {
        let paths = (strokes + fills).compactMap(IconLibrary.parse)
        guard paths.count == strokes.count + fills.count, !motion.isEmpty else { return nil }
        var tracks = [IconTrack?](repeating: nil, count: paths.count)
        for var track in motion {
            guard !track.parts.isEmpty, track.parts.allSatisfy(paths.indices.contains),
                  track.time.lowerBound >= 0, track.time.lowerBound < track.time.upperBound, track.time.upperBound <= 1 else { return nil }
            if track.pivot == nil {
                let bounds = track.parts.reduce(CGRect.null) { $0.union(paths[$1].boundingRect) }
                track.pivot = CGPoint(x: bounds.midX, y: bounds.midY)
            }
            for index in track.parts {
                guard tracks[index] == nil, track.curve != .draw || index < strokes.count else { return nil }
                tracks[index] = track
            }
        }
        self.tracks = tracks
        parts = paths
        strokeCount = strokes.count
    }

    func path(fill: Bool, progress: Double) -> Path {
        var result = Path()
        let indices = fill ? strokeCount..<parts.count : 0..<strokeCount
        for index in indices {
            if progress < 1, let track = tracks[index] {
                track.append(parts[index], to: &result, at: progress)
            } else {
                result.addPath(parts[index])
            }
        }
        return result
    }
}
