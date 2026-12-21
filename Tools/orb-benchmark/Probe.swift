import Foundation

/// Experimental receiver. The three observed pilot centroids constrain six
/// coefficients. Scan a bounded grid for the two remaining projective terms.
/// Rank by data-independent optical contrast. Never feed multiple hypotheses
/// from one camera frame into the receiver.
struct Probe {
    private var detector = HaloDetector()
    private var receiver = HaloReceiver()
    private var trial = [CellSample](repeating: .init(), count: HaloLayout.cellCount)
    private var best = [CellSample](repeating: .init(), count: HaloLayout.cellCount)

    private static let grid: [[SIMD2<Double>]] = {
        let m = HaloLayout.anchorPoints
        let u = m[1] - m[0], v = m[2] - m[0]
        let det = u.x*v.y - u.y*v.x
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
                let b = (w.x*v.y - w.y*v.x)/det
                let c = (u.x*w.y - u.y*w.x)/det
                func weighted(_ i: Int) -> SIMD2<Double> { m[i] * (1 + (m[i]*slope).sum()) }
                let numerator = (1-b-c)*weighted(0) + b*weighted(1) + c*weighted(2)
                return numerator / (1 + (p*slope).sum())
            }
        }
    }()

    // Sample a small central patch and subtract a robust estimate of the
    // black level from an annulus outside the displayed sphere.
    private func background(_ image: HaloImage, _ pose: HaloPose) -> Float {
        var values = [Int]()
        for i in 0..<32 {
            let point = pose.map(HaloLayout.point(radius: 1.16, angle: Double(i)*Double.pi/16))
            let x = Int(point.x), y = Int(point.y)
            guard x >= 0, x < image.width, y >= 0, y < image.height else { continue }
            let k = y*image.bytesPerRow + 4*x
            values.append(Int(image.pixels[k])+Int(image.pixels[k+1])+Int(image.pixels[k+2]))
        }
        guard values.count >= 8 else { return 0 }
        values.sort()
        return min(32, Float(values[values.count/4])/3)
    }

    mutating func process(_ image: HaloImage) -> HaloScanner.Status {
        var top: Float = 0
        for pose in detector.poses(in: image) {
            let floor = background(image, pose)
            let d = max(1, Int((pose.scale*0.023).rounded()))
            for grid in Self.grid {
                var score: Float = 0
                for (i, cell) in grid.enumerated() {
                    let p = pose.map(cell)
                    let x = Int(p.x.rounded()), y = Int(p.y.rounded())
                    trial[i] = .init()
                    guard x >= d, y >= d, x+d < image.width, y+d < image.height else { continue }
                    var r = 0, g = 0, b = 0
                    for dy in -d...d {
                        var k = (y+dy)*image.bytesPerRow + 4*(x-d)
                        for _ in -d...d {
                            b += Int(image.pixels[k])
                            g += Int(image.pixels[k+1])
                            r += Int(image.pixels[k+2])
                            k += 4
                        }
                    }
                    let count = Float((2*d+1)*(2*d+1))
                    let red = max(0, Float(r)/count-floor)
                    let green = max(0, Float(g)/count-floor)
                    let blue = max(0, Float(b)/count-floor)
                    let luma = (red+green+blue)/765
                    trial[i] = CellSample(luminance: luma, chroma: (red-green)/(red+green+16))
                    if i % 2 == 1 {
                        let other = trial[i-1].luminance
                        score += abs(luma-other)/(0.04+luma+other)
                    }
                }
                if score > top {
                    top = score
                    swap(&best, &trial)
                }
            }
        }
        var status = HaloScanner.Status()
        if top > 0 {
            let event = receiver.ingest(best)
            status.locked = event != .unreadable
            if case .complete(let message) = event { status.message = message }
        }
        status.collected = receiver.collected
        return status
    }
}
