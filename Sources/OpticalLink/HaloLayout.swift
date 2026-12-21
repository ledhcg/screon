import Foundation

/// Geometry of a halo code, in units of the halo radius. Origin at the centre, x to the right, y down (screen convention),
/// angles measured clockwise from straight up.
///
/// Data lives in four concentric bands. Each band is cut into cells; two neighbouring cells form a pair, and a pair carries one
/// luminance bit and one hue bit. Nothing marks the cells on screen: they are only where swarms of particles gather.
public enum HaloLayout {
    public struct Ring: Sendable {
        public let radius: Double
        public let pairs: Int
    }

    public struct Cell: Sendable {
        public let ring: Int
        public let radius: Double
        /// Angle of the cell centre, radians.
        public let angle: Double
        /// Angular width of the cell, radians.
        public let span: Double
    }

    public static let rings: [Ring] = [
        Ring(radius: 0.50, pairs: 16), Ring(radius: 0.63, pairs: 24), Ring(radius: 0.76, pairs: 32), Ring(radius: 0.89, pairs: 40),
    ]
    /// Radial thickness of each band.
    public static let bandWidth = 0.105
    public static let pairCount = 112
    public static let cellCount = 224
    public static let particlesPerCell = 22

    /// Three warm clusters outside the bands. Their unequal spacing fixes rotation, and rules out a mirrored reading.
    public static let anchorRadius = 1.02
    public static let anchorAngles: [Double] = [0, 120, 205].map { $0 * .pi / 180 }
    /// Everything a renderer draws fits in a circle of this radius.
    public static let extent = 1.12

    /// Cell `2 * pair + side`: side 0 comes first clockwise.
    public static let cells: [Cell] = {
        var cells: [Cell] = []
        cells.reserveCapacity(cellCount)
        for (index, ring) in rings.enumerated() {
            let span = 2 * Double.pi / Double(ring.pairs * 2)
            for cell in 0..<(ring.pairs * 2) {
                cells.append(Cell(ring: index, radius: ring.radius, angle: (Double(cell) + 0.5) * span, span: span))
            }
        }
        return cells
    }()

    @inline(__always)
    public static func point(radius: Double, angle: Double) -> SIMD2<Double> {
        SIMD2(radius * sin(angle), -radius * cos(angle))
    }

    public static let anchorPoints: [SIMD2<Double>] = anchorAngles.map { point(radius: anchorRadius, angle: $0) }
}
