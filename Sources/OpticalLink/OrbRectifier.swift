import Foundation

/// Projective fallback for unresolved affine views. The three observed pilot centroids constrain six
/// coefficients. Scan a bounded grid for the two remaining projective terms.
/// Rank by data-independent optical contrast. Never feed multiple hypotheses
/// from one camera frame into the receiver.
struct OrbRectifier: Sendable {
    private var previous: Int?
    private var backgroundSamples = [Int]()
    mutating func reset() { previous = nil }
    private var trial = [CellSample](repeating: .init(), count: HaloLayout.cellCount)
    private var best = [CellSample](repeating: .init(), count: HaloLayout.cellCount)

    private static let grid: [[SIMD2<Double>]] = {
        let m = HaloLayout.anchorPoints
        let u = m[1] - m[0]
        let v = m[2] - m[0]
        let det = u.x * v.y - u.y * v.x
        var slopes = [SIMD2<Double>.zero]
        for radius in [0.025, 0.05, 0.075] {
            for i in 0..<12 {
                let angle = Double(i) * .pi / 6
                slopes.append(radius * SIMD2(cos(angle), sin(angle)))
            }
        }
        return slopes.map { slope in
            HaloLayout.cells.map { cell in
                let p = HaloLayout.point(radius: cell.radius, angle: cell.angle)
                let w = p - m[0]
                let b = (w.x * v.y - w.y * v.x) / det
                let c = (u.x * w.y - u.y * w.x) / det
                func weighted(_ i: Int) -> SIMD2<Double> { m[i] * (1 + (m[i] * slope).sum()) }
                let numerator = (1 - b - c) * weighted(0) + b * weighted(1) + c * weighted(2)
                return numerator / (1 + (p * slope).sum())
            }
        }
    }()

    // Sample a small central patch and subtract a robust estimate of the
    // black level from an annulus outside the displayed sphere.
    private mutating func background(_ image: HaloImage, _ pose: HaloPose) -> Float {
        backgroundSamples.removeAll(keepingCapacity: true)
        for i in 0..<32 {
            let point = pose.map(HaloLayout.point(radius: 1.16, angle: Double(i) * Double.pi / 16))
            let x = Int(point.x)
            let y = Int(point.y)
            guard x >= 0, x < image.width, y >= 0, y < image.height else { continue }
            let k = y * image.bytesPerRow + 4 * x
            backgroundSamples.append(
                Int(image.pixels[k]) + Int(image.pixels[k + 1]) + Int(image.pixels[k + 2]))
        }
        guard backgroundSamples.count >= 8 else { return 0 }
        backgroundSamples.sort()
        return min(32, Float(backgroundSamples[backgroundSamples.count / 4]) / 3)
    }

    typealias Match = (pose: HaloPose, frame: HaloFrameDecoder.Decoded)

    private mutating func sample(_ image: HaloImage, pose: HaloPose, slope: Int, floor: Float)
        -> Float
    {
        let grid = Self.grid[slope]
        let d = max(1, Int((pose.scale * 0.023).rounded()))
        // Limit the work to at most 11 x 11 samples per cell even for an 8K image.
        let step = max(1, (d + 4) / 5)
        let side = 2 * d / step + 1
        let count = Float(side * side)
        var score: Float = 0
        for (i, cell) in grid.enumerated() {
            let p = pose.map(cell)
            let x = Int(p.x.rounded())
            let y = Int(p.y.rounded())
            trial[i] = .init()
            guard x >= d, y >= d, x + d < image.width, y + d < image.height else { continue }
            var r = 0
            var g = 0
            var b = 0
            for dy in stride(from: -d, through: d, by: step) {
                var k = (y + dy) * image.bytesPerRow + 4 * (x - d)
                for _ in stride(from: -d, through: d, by: step) {
                    b += Int(image.pixels[k])
                    g += Int(image.pixels[k + 1])
                    r += Int(image.pixels[k + 2])
                    k += 4 * step
                }
            }
            let red = max(0, Float(r) / count - floor)
            let green = max(0, Float(g) / count - floor)
            let blue = max(0, Float(b) / count - floor)
            let luma = (red + green + blue) / 765
            trial[i] = CellSample(luminance: luma, chroma: (red - green) / (red + green + 16))
            if i % 2 == 1 {
                let other = trial[i - 1].luminance
                score += abs(luma - other) / (0.04 + luma + other)
            }
        }
        return score
    }

    mutating func match(_ image: HaloImage, poses: [HaloPose]) -> Match? {
        guard !poses.isEmpty else {
            reset()
            return nil
        }
        var top: Float = 0
        var winner: (HaloPose, Int)?
        for pose in poses {
            let floor = background(image, pose)
            // The three observed pilots update the affine component every frame.
            // Only reuse the normalized perspective term, never old image pixels.
            if let previous {
                _ = sample(image, pose: pose, slope: previous, floor: floor)
                if let frame = HaloFrameDecoder.decode(trial), frame.strength == .corrected {
                    return (pose, frame)
                }
            }
            for index in Self.grid.indices {
                let score = sample(image, pose: pose, slope: index, floor: floor)
                if score > top {
                    top = score
                    winner = (pose, index)
                    swap(&best, &trial)
                }
            }
        }
        guard let (pose, slope) = winner, let frame = HaloFrameDecoder.decode(best) else {
            reset()
            return nil
        }
        previous = slope
        return (pose, frame)
    }
}
