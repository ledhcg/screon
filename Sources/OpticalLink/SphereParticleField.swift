import Foundation

/// The orb rotates in object space. The optical code stays in projection space,
/// so a receiver never needs to know the animation time or track a moving bit.
public struct SphereParticleField: Sendable {
    public static let radius: Float = 1.08
    public static let period = 12.0
    private static let cyan = SIMD3<Float>(0.15, 0.88, 1)
    private static let gold = SIMD3<Float>(1, 0.84, 0.64)
    private static let ice = SIMD3<Float>(0.66, 0.91, 1)
    private static let support = 22

    private struct Point: Sendable {
        var location: SIMD3<Float>
        var color: SIMD3<Float>
        var size: Float
        var light: Float
    }

    private let points: [Point]
    private let carriers: [SIMD2<Float>]
    private let pilots: [SIMD2<Float>]
    public var spriteCount: Int { points.count + carriers.count + pilots.count }

    public init(seed: UInt32) {
        var rng = SplitMix64(seed: UInt64(seed) &* 0x9E37_79B9 &+ 0x4F5242)
        func unit() -> Float { Float(rng.unit()) }
        func jitter() -> Float { Float(rng.triangular()) }
        var cloud = [Point]()
        cloud.reserveCapacity(15_700)
        let goldenAngle = Float.pi * (3 - sqrtf(5))
        for i in 0..<10_000 {
            let shell = i < 8_000
            let y = 1 - 2 * (Float(shell ? i : i - 8_000) + unit()) / (shell ? 8_000 : 2_000)
            let r = sqrtf(max(0, 1 - y * y))
            let angle = Float(i) * goldenAngle + jitter() * 0.065
            let radius = shell ? 1 - 0.08 * unit() * unit() : 0.92 * cbrtf(unit())
            let location = SIMD3(r * cosf(angle), y, r * sinf(angle)) * radius
            let color = unit() < 0.32 ? Self.cyan : Self.ice
            let light = (shell ? Float(0.74) : 0.06) * (0.15 + unit())
            cloud.append(Point(location: location, color: color, size: 0.0018 + 0.0034 * unit(), light: light))
        }
        // Periodic harmonics keep each ridge continuous across its longitude seam.
        let latitudes: [Float] = [-0.87, -0.49, 0.01, 0.49, 0.95]
        for (index, latitude) in latitudes.enumerated() {
            let warm = index % 2 == 1
            let phase = Float(index) * 1.31 + jitter() * 0.22
            let count = warm ? 900 : 1200
            for i in 0..<(count + 60) {
                let glint = i >= count
                let t = unit() * 2 * .pi
                let wave = 0.29 * sinf(2 * t + phase) + 0.085 * sinf(3 * t - phase)
                let bend = 0.025 * sinf(11 * t + phase) + 0.013 * sinf(23 * t)
                let width = (warm ? Float(0.055) : 0.075) * (1 + 0.45 * sinf(5 * t))
                let angle = latitude + 0.36 * sinf(t + phase) + wave + bend + width * jitter()
                let p = SIMD3(cosf(angle) * cosf(t), sinf(angle), cosf(angle) * sinf(t))
                let clump = 0.5 + 0.29 * sinf(8 * t + phase) + 0.21 * sinf(21 * t - phase)
                let size: Float = glint ? 0.008 : 0.0028 + 0.0036 * unit()
                let light = (glint ? Float(2.6) : 1.6 * unit()) * (0.14 + clump * clump)
                cloud.append(Point(location: p * (1 - unit() * 0.055), color: warm ? Self.gold : Self.cyan,
                                   size: size, light: light))
            }
        }
        points = cloud

        // A sparse floor keeps even a dark patch readable. Symmetric samples keep
        // the energy centroid aligned with the receiver's sampling window.
        var floorPoints = [SIMD2<Float>]()
        for cell in HaloLayout.cells {
            let centre = SIMD2<Float>(HaloLayout.point(radius: cell.radius, angle: cell.angle))
            for _ in 0..<(Self.support / 2) {
                let offset = SIMD2(jitter(), jitter()) * 0.047
                floorPoints.append(centre + offset)
                floorPoints.append(centre - offset)
            }
        }
        carriers = floorPoints
        var clusters = [SIMD2<Float>]()
        for anchor in HaloLayout.anchorPoints {
            for _ in 0..<7 {
                let offset = SIMD2(jitter(), jitter()) * 0.039
                clusters.append(SIMD2<Float>(anchor) + offset)
                clusters.append(SIMD2<Float>(anchor) - offset)
            }
        }
        pilots = clusters
    }

    /// Lookup in normalized projection space. The feathered mask protects the
    /// receiver windows without cutting continuous dark rings through the artwork.
    private static let mask: [Float] = {
        let side = 512
        var map = [Float](repeating: 1, count: side * side)
        for cell in HaloLayout.cells {
            let p = HaloLayout.point(radius: cell.radius, angle: cell.angle)
            let x = Int(256 + p.x * 224), y = Int(256 + p.y * 224)
            let width = Float(min(cell.radius * cell.span, HaloLayout.bandWidth)) * 112
            for j in -17...17 {
                for i in -17...17 {
                    let d = sqrtf(Float(i * i + j * j))
                    let a = min(1, max(0, (d - width - 1) / 4))
                    let index = (y + j) * side + x + i
                    map[index] = min(map[index], 0.132 + 0.868 * a * a * (3 - 2 * a))
                }
            }
        }
        for anchor in HaloLayout.anchorPoints {
            let x = Int(256 + anchor.x * 224), y = Int(256 + anchor.y * 224)
            for j in -16...16 {
                for i in -16...16 {
                    let d = sqrtf(Float(i * i + j * j))
                    map[(y + j) * side + x + i] *= min(1, max(0.03, (d - 10) / 6))
                }
            }
        }
        return map
    }()

    public func write(levels: HaloLevels, appearance: HaloAppearance, transmitting: Bool,
                      into buffer: UnsafeMutableBufferPointer<HaloSprite>) {
        precondition(buffer.count >= spriteCount)
        let active = transmitting && appearance.completion == 0
        let time = appearance.motionTime.isFinite ? appearance.motionTime : 0
        let spin = Float(time.truncatingRemainder(dividingBy: Self.period) / Self.period) * 2 * .pi
        let c = cosf(spin), s = sinf(spin)
        let tilt = Float.pi / 12, roll = -Float.pi / 10
        let ct = cosf(tilt), st = sinf(tilt), cr = cosf(roll), sr = sinf(roll)
        let mask = Self.mask
        for (i, point) in points.enumerated() {
            let v = point.location
            let x = c * v.x + s * v.z, z = c * v.z - s * v.x
            let y = ct * v.y - st * z, depth = ct * z + st * v.y
            let pos = SIMD2(cr * x - sr * y, sr * x + cr * y) * Self.radius
            let rim = 1 - abs(depth)
            let light = 0.08 + 1.02 * max(0, depth) + 1.55 * rim * rim * rim
            let open = active ? mask[Int(256 + pos.y * 224) * 512 + Int(256 + pos.x * 224)] : 1
            var alpha = point.light * light * open
            if point.color == Self.gold {
                alpha *= 1 + 0.24 * appearance.tighten
                if active { alpha = min(1.4, alpha) }
            }
            buffer[i] = HaloSprite(position: pos, radius: point.size * (0.88 + 0.25 * depth),
                                   alpha: alpha, color: point.color)
        }
        for (i, pos) in carriers.enumerated() {
            let cell = i / Self.support
            let level = levels.luminance[cell]
            // Use cool white for the second chroma level. Keep it below
            // the detector's warm threshold even where several motes overlap.
            let color = Self.cyan + (SIMD3<Float>(1, 0.88, 0.89) - Self.cyan) * levels.hue[cell]
            buffer[points.count + i] = HaloSprite(position: pos, radius: 0.0048,
                alpha: active ? 0.19 * level : 0, color: color)
        }
        for (i, pos) in pilots.enumerated() {
            buffer[points.count + carriers.count + i] = HaloSprite(position: pos, radius: 0.008,
                alpha: active ? 0.72 : 0, color: SIMD3(1, 0.80, 0.32))
        }
    }
}
