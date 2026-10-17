import Foundation

/// A grey picture: one byte of brightness per pixel, row by row. The camera's luma plane becomes one of these.
public struct LumaImage: Sendable {
    /// More than this many pixels is not decoded: the caller makes the picture smaller first (a code is still readable at 1280 × 720).
    public static let maxPixels = 4_000_000

    public let width: Int
    public let height: Int
    public let pixels: [UInt8]

    /// `nil` when the sizes are not positive, the picture is too big, or `pixels` does not hold exactly `width * height` bytes.
    public init?(width: Int, height: Int, pixels: [UInt8]) {
        guard width > 0, height > 0, width <= 8192, height <= 8192, width * height <= Self.maxPixels, pixels.count == width * height else {
            return nil
        }
        self.width = width
        self.height = height
        self.pixels = pixels
    }

    @inline(__always) func value(x: Int, y: Int) -> Int { Int(pixels[y * width + x]) }
}
