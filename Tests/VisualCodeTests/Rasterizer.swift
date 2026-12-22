import Foundation
@testable import VisualCode

/// Draws a frame the way a screen shows it and a camera might see it: bright dots on a dark plate, turned, tilted, blurred, noisy.
/// Test support only.
enum Rasterizer {
    struct Options {
        var corners: [(Double, Double)]  // where the grid's corners (0,0) (n,0) (0,n) (n,n) land in the picture
        var width: Int
        var height: Int
        var blur = false
        var noise = 0  // peak amplitude of uniform noise
        var gradient = false  // lighting that fades across the picture
        var seed: UInt64 = 1
    }

    static func upright(cell: Double, margin: Double = 3, noise: Int = 0, blur: Bool = false) -> Options {
        let n = Double(VisualCodeLayout.size)
        let side = n * cell
        let pad = margin * cell
        return Options(
            corners: [(pad, pad), (pad + side, pad), (pad, pad + side), (pad + side, pad + side)],
            width: Int(side + 2 * pad), height: Int(side + 2 * pad), blur: blur, noise: noise)
    }

    /// The same upright picture turned a quarter turn `quarters` times.
    static func turned(cell: Double, quarters: Int) -> Options {
        var options = upright(cell: cell)
        var corners = options.corners
        let cx = Double(options.width) / 2, cy = Double(options.height) / 2
        for _ in 0..<quarters {
            corners = corners.map { (cx - ($0.1 - cy), cy + ($0.0 - cx)) }  // rotate 90° about the centre
        }
        options.corners = corners
        return options
    }

    static func render(_ matrix: VisualCodeMatrix, _ options: Options) -> LumaImage {
        let n = Double(VisualCodeLayout.size)
        let cellCorners: [(Double, Double)] = [(0, 0), (n, 0), (0, n), (n, n)]
        let inverse = VisualCodeDecoder.homography(from: options.corners, to: cellCorners)!
        var generator = options.seed
        func random() -> Double {
            generator = generator &* 6364136223846793005 &+ 1442695040888963407
            return Double(generator >> 33) / Double(1 << 31)
        }
        var pixels = [UInt8](repeating: 0, count: options.width * options.height)
        let samples: [(Double, Double)] = [(0.25, 0.25), (0.75, 0.25), (0.25, 0.75), (0.75, 0.75)]
        for y in 0..<options.height {
            for x in 0..<options.width {
                var sum = 0.0
                for (dx, dy) in samples {
                    guard let p = VisualCodeDecoder.map(inverse, Double(x) + dx, Double(y) + dy) else { continue }
                    sum += shade(matrix, u: p.x, v: p.y)
                }
                var value = sum / Double(samples.count)
                if options.gradient { value = 16 + (value - 16) * (1 - 0.45 * Double(x) / Double(options.width)) }
                pixels[y * options.width + x] = UInt8(max(0, min(255, value)))
            }
        }
        if options.blur { pixels = boxBlur(pixels, width: options.width, height: options.height) }
        if options.noise > 0 {
            for index in pixels.indices {
                let delta = (random() * 2 - 1) * Double(options.noise)
                pixels[index] = UInt8(max(0, min(255, Double(pixels[index]) + delta)))
            }
        }
        return LumaImage(width: options.width, height: options.height, pixels: pixels)!
    }

    /// Brightness of the screen at a point in cell coordinates.
    static func shade(_ matrix: VisualCodeMatrix, u: Double, v: Double) -> Double {
        let dark = 16.0, bright = 235.0
        let n = Double(VisualCodeLayout.size)
        guard u >= 0, v >= 0, u < n, v < n else { return dark }
        let column = Int(u), row = Int(v)
        if matrix.isReserved(row: row, column: column) { return matrix[row, column] == 1 ? bright : dark }
        guard matrix[row, column] == 1 else { return dark }
        let dx = u - Double(column) - 0.5, dy = v - Double(row) - 0.5
        return dx * dx + dy * dy <= 0.39 * 0.39 ? bright : dark
    }

    static func boxBlur(_ pixels: [UInt8], width: Int, height: Int) -> [UInt8] {
        var result = pixels
        for y in 1..<(height - 1) {
            for x in 1..<(width - 1) {
                var sum = 0
                for dy in -1...1 { for dx in -1...1 { sum += Int(pixels[(y + dy) * width + x + dx]) } }
                result[y * width + x] = UInt8(sum / 9)
            }
        }
        return result
    }
}
