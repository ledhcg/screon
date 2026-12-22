import Foundation

/// The orb rotates in object space. The optical code and mask rotate together in projection space,
/// so a receiver never needs to know the animation time or track a moving bit.
public struct SphereParticleField: Sendable {
    public static let radius: Float = 1.08
    /// Shell, interior, ridges, registration and local motion all close together.
    public static let period = 120.0
    private static let shellCount = 8_000
    private static let bodyCount = 10_000
    private static let pilotCount = 14
    private static let cyan = SIMD3<Float>(0.15, 0.88, 1)
    private static let gold = SIMD3<Float>(1, 0.84, 0.64)
    private static let ice = SIMD3<Float>(0.66, 0.91, 1)
    private static let support = HaloLayout.particlesPerCell

    private struct Point: Sendable {
        var location: SIMD3<Float>
        var color: SIMD3<Float>
        var size: Float
        var light: Float
        /// Where the particle settles when pairing succeeds: on the ring, or on the check mark inside it.
        var home = SIMD2<Float>.zero
        /// 0...1: how late it leaves for `home`, so the shape condenses instead of snapping.
        var delay: Float = 0
    }

    /// Length of the success animation in seconds (`HaloAppearance.completion` runs 0...1 over it).
    public static let successDuration = 1.9
    private static let mint = SIMD3<Float>(0.34, 1, 0.66)
    /// The check mark's corners, in halo units with y pointing down.
    private static let check: [SIMD2<Float>] = [SIMD2(-0.42, 0.03), SIMD2(-0.12, 0.33), SIMD2(0.45, -0.31)]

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
        for i in 0..<Self.bodyCount {
            let shell = i < Self.shellCount
            let y = 1 - 2 * (Float(shell ? i : i - Self.shellCount) + unit()) / (shell ? 8_000 : 2_000)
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
        // Separate generator: the look of the orb itself must not depend on the success animation.
        var after = SplitMix64(seed: UInt64(seed) &* 0x9E37_79B9 &+ 0x53_5543)
        let short = Self.check[1] - Self.check[0], long = Self.check[2] - Self.check[1]
        let bend = sqrtf((short * short).sum()) / (sqrtf((short * short).sum()) + sqrtf((long * long).sum()))
        for i in cloud.indices {
            let spread = Float(after.triangular()), along = Float(after.unit())
            cloud[i].delay = Float(after.unit())
            if i < Self.bodyCount {
                let loose = after.unit() < 0.14
                let radius = 0.98 + spread * (loose ? 0.17 : 0.028)
                cloud[i].home = SIMD2(cosf(along * 2 * .pi), sinf(along * 2 * .pi)) * radius
            } else {
                let start = along < bend
                let from = start ? Self.check[0] : Self.check[1], step = start ? short : long
                let p = from + step * (start ? along / bend : (along - bend) / (1 - bend))
                cloud[i].home = p + SIMD2(spread, Float(after.triangular())) * 0.052
                cloud[i].delay = 0.35 + 0.65 * along // the stroke is drawn from its short end to its long one
            }
        }
        points = cloud

        // A sparse floor keeps even a dark patch readable. Symmetric samples keep
        // the energy centroid aligned with the receiver's sampling window.
        var floorPoints = [SIMD2<Float>]()
        for _ in HaloLayout.cells {
            for _ in 0..<(Self.support / 2) {
                let offset = SIMD2(jitter(), jitter()) * 0.047
                floorPoints.append(offset)
                floorPoints.append(-offset)
            }
        }
        carriers = floorPoints
        var clusters = [SIMD2<Float>]()
        for _ in HaloLayout.anchorPoints {
            for _ in 0..<(Self.pilotCount / 2) {
                let offset = SIMD2(jitter(), jitter()) * 0.039
                clusters.append(offset)
                clusters.append(-offset)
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

    private static let centres = HaloLayout.cells.map {
        SIMD2<Float>(HaloLayout.point(radius: $0.radius, angle: $0.angle))
    } + HaloLayout.anchorPoints.map { SIMD2<Float>($0) }

    private struct Rotation {
        let c, s: Float
        init(_ angle: Float) { c = cosf(angle); s = sinf(angle) }
        func apply(_ p: SIMD2<Float>) -> SIMD2<Float> {
            SIMD2(c * p.x - s * p.y, s * p.x + c * p.y)
        }
    }

    private static func ease(_ value: Float) -> Float {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }

    /// The former data particles become the ring of light the burst throws off. Their places no longer depend on the data.
    private static func shockwave(index: Int, jitter: SIMD2<Float>, clock: Float) -> HaloSprite {
        let t = min(1, max(0, clock / 0.85))
        let angle = Float(index) * 2.399_963
        let radius = 0.55 + 0.85 * (1 - (1 - t) * (1 - t) * (1 - t)) + jitter.x * (0.4 + 1.6 * t)
        let light: Float = t > 0 && t < 1 ? 0.42 * (1 - t) * (1 - t) : 0
        return HaloSprite(position: SIMD2(cosf(angle), sinf(angle)) * radius, radius: 0.0052, alpha: light, color: mint)
    }

    public func write(levels: HaloLevels, appearance: HaloAppearance, transmitting: Bool,
                      into buffer: UnsafeMutableBufferPointer<HaloSprite>) {
        precondition(buffer.count >= spriteCount)
        let active = transmitting && appearance.completion == 0
        let time = appearance.motionTime.isFinite ? appearance.motionTime : 0
        let phase = Float(time.truncatingRemainder(dividingBy: Self.period) / Self.period) * 2 * .pi
        let shell = Rotation(10 * phase), volume = Rotation(8 * phase), ridge = Rotation(11 * phase)
        let registration = Rotation(5 * phase)
        let tilt = Float.pi / 12, roll = -Float.pi / 10
        let ct = cosf(tilt), st = sinf(tilt), cr = cosf(roll), sr = sinf(roll)
        let mask = Self.mask
        // Success: the orb draws a breath, bursts, and its particles condense into a ring with a check mark.
        let finishing = appearance.completion > 0
        let clock = min(1, max(0, appearance.completion)) * Float(Self.successDuration)
        let burstAt: Float = 0.34
        let gather = Self.ease(clock / burstAt)
        let release = max(0, min(1, (clock - burstAt) / 1.0))
        let swell = sinf(.pi * sqrtf(release))
        let reach = (1 - 0.30 * gather * (1 - release)) * (1 + 0.42 * swell)
        let whirl = Rotation(1.5 * (1 - (1 - release) * (1 - release)))
        let flash = 1 + 0.9 * gather * expf(-max(0, clock - burstAt) * 4.5)
        let ringSpin = Rotation(3 * phase)
        let unmask = transmitting && finishing ? min(1, clock / 0.25) : 1
        for (i, point) in points.enumerated() {
            let v = point.location
            let spin = i < Self.shellCount ? shell : (i < Self.bodyCount ? volume : ridge)
            let x = spin.c * v.x + spin.s * v.z, z = spin.c * v.z - spin.s * v.x
            let y = ct * v.y - st * z, depth = ct * z + st * v.y
            let pos = SIMD2(cr * x - sr * y, sr * x + cr * y) * Self.radius
            let rim = 1 - abs(depth)
            let light = 0.08 + 1.02 * max(0, depth) + 1.55 * rim * rim * rim
            // Interpolate before rotating the projection to avoid shimmer at mask edges.
            var open: Float = 1
            if active || unmask < 1 {
                let uv = pos * 224 + SIMD2<Float>(repeating: 256)
                let u = Int(uv.x), v = Int(uv.y) // radius 1.08 keeps both in 14...498
                let j = v * 512 + u
                let fx = uv.x - Float(u), fy = uv.y - Float(v)
                let top = mask[j] + fx * (mask[j+1] - mask[j])
                let bottom = mask[j+512] + fx * (mask[j+513] - mask[j+512])
                open = top + fy * (bottom - top)
                if !active { open += (1 - open) * unmask }
            }
            var alpha = point.light * light * open
            if point.color == Self.gold {
                alpha *= 1 + 0.24 * appearance.tighten
                if active { alpha = min(1.4, alpha) }
            }
            var sprite = HaloSprite(position: registration.apply(pos), radius: point.size * (0.88 + 0.25 * depth),
                                    alpha: alpha, color: point.color)
            if finishing {
                let ring = i < Self.bodyCount
                let settle = Self.ease((clock - burstAt - 0.10 - 0.50 * point.delay) / 0.72)
                let home = ring ? ringSpin.apply(point.home) : point.home
                let loose = whirl.apply(sprite.position) * reach
                sprite.position = loose + (home - loose) * settle
                sprite.radius += (0.0042 - sprite.radius) * settle
                let settled = ring ? 0.10 + 0.34 * min(1, point.light) : 0.36 + 0.30 * min(1, point.light)
                sprite.alpha = (alpha * flash) + (settled - alpha * flash) * settle
                sprite.color += (Self.mint - sprite.color) * max(settle, 0.55 * release)
            }
            buffer[i] = sprite
        }
        // One rotation per cluster. Opposite offsets preserve its energy centroid.
        for (index, centre) in Self.centres.enumerated() {
            let pilot = index >= HaloLayout.cellCount
            let count = pilot ? Self.pilotCount : Self.support
            let start = pilot ? (index - HaloLayout.cellCount) * count : index * count
            let base = points.count + (pilot ? carriers.count : 0) + start
            let local = Rotation(20 * phase + Float(index) * 2.4)
            let alpha = pilot ? 0.91 : 0.19 * 2.15 * levels.luminance[index]
            let color = pilot ? SIMD3<Float>(1, 0.80, 0.21)
                : Self.cyan + (SIMD3<Float>(1, 0.88, 0.89) - Self.cyan) * levels.hue[index]
            for j in 0..<count {
                let offset = pilot ? pilots[start + j] : carriers[start + j]
                if finishing {
                    buffer[base + j] = Self.shockwave(index: base + j - points.count, jitter: offset, clock: clock - burstAt)
                    continue
                }
                let position = registration.apply(centre + local.apply(offset))
                buffer[base + j] = HaloSprite(position: position, radius: pilot ? 0.009 : 0.0048,
                                             alpha: active ? alpha : 0, color: color)
            }
        }
    }
}
