import Foundation

/// One soft dot for a renderer to draw, in halo units (see `HaloLayout`). 32 bytes, so a buffer of these can go straight to the GPU.
public struct HaloSprite: Sendable {
    public var position: SIMD2<Float>
    public var radius: Float
    public var alpha: Float
    /// Linear RGB, 0...1.
    public var color: SIMD3<Float>

    public init(position: SIMD2<Float> = .zero, radius: Float = 0, alpha: Float = 0, color: SIMD3<Float> = .zero) {
        self.position = position
        self.radius = radius
        self.alpha = alpha
        self.color = color
    }
}

/// How the halo is behaving right now, apart from the data it shows.
public struct HaloAppearance: Sendable {
    /// Seconds of motion. Hold it still to honour Reduce Motion: the data keeps changing, the particles stop drifting.
    public var motionTime: Double
    /// Position inside the current symbol, 0..<1. Drives the core's breathing.
    public var symbolPhase: Double
    /// 0...1: the bands pull inward and the core spins up once a scanner has locked on.
    public var tighten: Float
    /// 0...1: progress of the success animation. Anything above 0 stops the data at once; 1 is the resting end state.
    public var completion: Float

    public init(motionTime: Double = 0, symbolPhase: Double = 0, tighten: Float = 0, completion: Float = 0) {
        self.motionTime = motionTime
        self.symbolPhase = symbolPhase
        self.tighten = tighten
        self.completion = completion
    }
}

/// The particles of one halo and how they move.
///
/// Every cell owns a small swarm that drifts around the cell centre and spills a little into its neighbours, so no grid shows.
/// A scanner never tracks a particle: it averages each cell's area, which is why the swarms may wander freely. The decorative core
/// and dust stay dimmer than a dim cell and keep out of the bands' way.
///
/// The field is deterministic in its seed. The seed comes from the public rendezvous name, so each pairing has its own look
/// without revealing anything about the secret.
public struct HaloParticleField: Sendable {
    public static let cyan = SIMD3<Float>(95, 222, 236) / 255
    public static let violet = SIMD3<Float>(214, 122, 255) / 255
    /// Anchors are the only warm thing in a halo (red and green well above blue); that is how a scanner finds them.
    public static let anchor = SIMD3<Float>(255, 206, 112) / 255

    private struct Swarmer { var u, v, phase, speed, weight, size: Float }
    private struct AnchorMote { var offset: SIMD2<Float>; var phase: Float }
    /// One point on the sphere, as a direction from the centre plus how it twinkles.
    private struct ShellPoint { var direction: SIMD3<Float>; var phase: Float; var size: Float; var sparkle: Bool }
    /// A bright head and a fading tail running along a great circle of the sphere.
    private struct Comet { var axisU: SIMD3<Float>; var axisV: SIMD3<Float>; var angle: Float; var speed: Float; var tone: Float }
    private struct Dust { var radius, angle, drift, depth: Float }

    private static let anchorMotes = 14
    private static let shellCount = 12000
    private static let cometCount = 16
    private static let cometTail = 26
    private static let dustCount = 280

    private let swarm: [Swarmer]
    private let anchors: [AnchorMote]
    private let shell: [ShellPoint]
    private let comets: [Comet]
    private let dust: [Dust]
    private let swirl: Float
    private let coreTilt: Float
    private let coreSpin: Float

    public let spriteCount: Int

    public init(seed: UInt32) {
        var random = SplitMix64(seed: UInt64(seed) &* 0x9E37_79B9 &+ 0x48_414C_4F)
        swirl = Float(0.10 + 0.06 * random.unit()) * (random.unit() < 0.5 ? -1 : 1)
        coreTilt = Float(0.55 + 0.40 * random.unit())
        coreSpin = Float(0.25 + 0.15 * random.unit())

        swarm = (0..<(HaloLayout.cellCount * HaloLayout.particlesPerCell)).map { _ in
            Swarmer(
                u: Float(random.triangular() * 0.55), v: Float(random.triangular() * 0.22),
                phase: Float(random.unit() * 2 * .pi), speed: Float(0.6 + 1.4 * random.unit()),
                weight: Float(0.55 + 0.45 * random.unit()), size: Float(0.6 + 0.8 * random.unit())
            )
        }
        anchors = (0..<(3 * Self.anchorMotes)).map { _ in
            AnchorMote(
                offset: SIMD2(Float(random.triangular()), Float(random.triangular())) * 0.028,
                phase: Float(random.unit() * 2 * .pi)
            )
        }
        let golden = Float.pi * (3 - sqrtf(5))
        shell = (0..<Self.shellCount).map { index in
            let y = 1 - 2 * (Float(index) + 0.5) / Float(Self.shellCount)
            let ring = sqrtf(max(0, 1 - y * y))
            let theta = Float(index) * golden
            // A small random shake breaks the regular spiral of a Fibonacci lattice, which would otherwise show as moire at the rim.
            let rough = SIMD3(Float(random.triangular()), Float(random.triangular()), Float(random.triangular())) * 0.012
            let raw = SIMD3(ring * cosf(theta), y, ring * sinf(theta)) + rough
            return ShellPoint(
                direction: raw / sqrtf((raw * raw).sum()),
                phase: Float(random.unit() * 2 * .pi), size: Float(0.75 + 0.5 * random.unit()), sparkle: random.unit() < 0.045
            )
        }
        comets = (0..<Self.cometCount).map { _ in
            // A random great circle: two perpendicular unit vectors spanning its plane.
            var axis = SIMD3(Float(random.triangular()), Float(random.triangular()), Float(random.triangular()))
            if (axis * axis).sum() < 0.05 { axis = SIMD3(0, 1, 0) }
            let normal = axis / sqrtf((axis * axis).sum())
            let helper = abs(normal.y) < 0.9 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
            let u0 = SIMD3(
                normal.y * helper.z - normal.z * helper.y, normal.z * helper.x - normal.x * helper.z, normal.x * helper.y - normal.y * helper.x
            )
            let u = u0 / sqrtf((u0 * u0).sum())
            let v = SIMD3(
                normal.y * u.z - normal.z * u.y, normal.z * u.x - normal.x * u.z, normal.x * u.y - normal.y * u.x
            )
            return Comet(
                axisU: u, axisV: v, angle: Float(random.unit() * 2 * .pi),
                speed: Float(0.35 + 0.55 * random.unit()) * (random.unit() < 0.5 ? -1 : 1), tone: Float(random.unit())
            )
        }
        dust = (0..<Self.dustCount).map { _ in
            Dust(
                radius: Float(0.15 + 0.95 * random.unit()), angle: Float(random.unit() * 2 * .pi),
                drift: Float(0.05 + 0.18 * random.unit()), depth: Float(random.unit())
            )
        }
        spriteCount = swarm.count + anchors.count + shell.count + comets.count * Self.cometTail + dust.count
    }

    /// Writes every sprite for one frame into `buffer`, which must hold `spriteCount` sprites. Does not allocate.
    public func write(levels: HaloLevels, appearance: HaloAppearance, into buffer: UnsafeMutableBufferPointer<HaloSprite>) {
        precondition(buffer.count >= spriteCount, "sprite buffer too small")
        let time = Float(appearance.motionTime)
        let live = 1 - appearance.completion
        let rotation = swirl * time
        var out = 0

        // Data swarms.
        let dim = HaloLevels.dimLevel
        let band = Float(HaloLayout.bandWidth)
        for (cellIndex, cell) in HaloLayout.cells.enumerated() {
            let level = levels.luminance[cellIndex]
            let hue = levels.hue[cellIndex]
            let color = Self.cyan + (Self.violet - Self.cyan) * hue
            let strength = (level - dim) / (1 - dim)
            let centre = Float(cell.angle) + rotation
            let span = Float(cell.span)
            let ringRadius = Float(cell.radius) * (1 - 0.03 * appearance.tighten)
            let base = cellIndex * HaloLayout.particlesPerCell
            for index in 0..<HaloLayout.particlesPerCell {
                let particle = swarm[base + index]
                let wobble = time * particle.speed + particle.phase
                let angle = centre + (particle.u + 0.2 * sinf(wobble)) * span
                let radius = ringRadius + band * (particle.v + 0.16 * cosf(wobble * 1.3))
                buffer[out] = HaloSprite(
                    position: SIMD2(radius * sinf(angle), -radius * cosf(angle)),
                    radius: 0.0050 * particle.size * (0.8 + 0.3 * strength),
                    alpha: live * level * particle.weight,
                    color: color
                )
                out += 1
            }
        }

        // Anchors turn with the data, so the scanner can undo the swirl.
        for (index, mote) in anchors.enumerated() {
            let angle = Float(HaloLayout.anchorAngles[index / Self.anchorMotes]) + rotation
            let radius = Float(HaloLayout.anchorRadius)
            let twinkle = 0.85 + 0.15 * sinf(time * 2 + mote.phase)
            buffer[out] = HaloSprite(
                position: SIMD2(radius * sinf(angle), -radius * cosf(angle)) + mote.offset,
                radius: 0.0085, alpha: live * twinkle, color: Self.anchor
            )
            out += 1
        }

        // The sphere. It fills the halo, seen pole-on at the data bands' scale, and turns on a tilted axis that slowly wobbles, so
        // the surface streams across the view and near points pass in front of far ones. Every point stays far dimmer than a dim
        // data cell: it adds light to both cells of a pair alike and only softens, never flips, a comparison.
        let breath = 1 + 0.03 * cosf(Float(appearance.symbolPhase) * 2 * .pi)
        let size = breath * (1 - 0.55 * appearance.completion) * (1 - 0.025 * appearance.tighten)
        let spin = -time * (coreSpin + 0.9 * appearance.tighten) + 0.6
        let tilt = coreTilt + 0.28 * sinf(time * 0.21)
        let (sinSpin, cosSpin, sinTilt, cosTilt) = (sinf(spin), cosf(spin), sinf(tilt), cosf(tilt))
        @inline(__always) func turn(_ p: SIMD3<Float>) -> SIMD3<Float> {
            let x = p.x * cosSpin + p.z * sinSpin
            let z0 = -p.x * sinSpin + p.z * cosSpin
            return SIMD3(x, p.y * cosTilt - z0 * sinTilt, p.y * sinTilt + z0 * cosTilt)
        }
        let glow = 1 + 1.6 * appearance.completion
        let bandRadii = HaloLayout.rings.map { Float($0.radius) * (1 - 0.03 * appearance.tighten) }
        // Where the data bands lie the sphere steps back a little, so the bright cells stand out of it as streaks; in the core and at
        // the rim, where nothing is encoded, it shows at full strength. The picture reads as a dotted globe with bright streaks on it.
        @inline(__always) func clearance(_ radius: Float) -> Float {
            var nearest: Float = 1
            for ring in bandRadii { nearest = min(nearest, abs(radius - ring)) }
            let t = min(1, max(0, (nearest - 0.058) / 0.032))
            return 0.30 + 0.70 * t * t * (3 - 2 * t)
        }
        for point in shell {
            let p = turn(point.direction)
            let front = (p.z + 1) / 2
            let rim = powf(1 - abs(p.z), 3)
            // Colour drifts across the surface in slow bands: cyan to violet, the way the reference swirls.
            let band = 0.5 + 0.5 * sinf(2.3 * atan2f(point.direction.z, point.direction.x) + 3.1 * point.direction.y + time * 0.35)
            let place = SIMD2(p.x, p.y) * size
            let open = clearance((place * place).sum().squareRoot())
            var alpha = (0.13 + 0.42 * front * front + 0.30 * rim) * open
            var radius = (0.0038 + 0.0030 * front) * point.size
            if point.sparkle {
                let twinkle = 0.5 + 0.5 * sinf(time * 2.1 + point.phase)
                alpha += 0.42 * twinkle * (0.3 + 0.7 * front) * open
                radius *= 1 + 0.45 * twinkle
            }
            buffer[out] = HaloSprite(
                position: place, radius: radius, alpha: min(0.85, alpha * glow),
                color: Self.cyan + (Self.violet - Self.cyan) * band
            )
            out += 1
        }

        // Comets: bright heads that run along the surface with a fading tail, the streaks in the reference.
        for comet in comets {
            let head = comet.angle + time * comet.speed
            let direction: Float = comet.speed < 0 ? 1 : -1
            for step in 0..<Self.cometTail {
                let along = head + direction * Float(step) * 0.04
                let p = turn(comet.axisU * cosf(along) + comet.axisV * sinf(along))
                let fade = 1 - Float(step) / Float(Self.cometTail)
                let front = (p.z + 1) / 2
                let place = SIMD2(p.x, p.y) * size
                let open = 0.3 + 0.7 * clearance((place * place).sum().squareRoot())
                buffer[out] = HaloSprite(
                    position: place,
                    radius: 0.0040 + 0.0030 * fade,
                    alpha: min(0.6, 0.6 * powf(fade, 1.6) * (0.25 + 0.75 * front) * open * glow),
                    color: Self.cyan + (Self.violet - Self.cyan) * comet.tone + SIMD3(0.18, 0.18, 0.18) * fade
                )
                out += 1
            }
        }

        // Dust drifts across everything, far below the brightness of a dim cell.
        for mote in dust {
            let angle = mote.angle + time * mote.drift
            let radius = mote.radius * (1 + 0.04 * sinf(time * 0.7 + mote.angle))
            buffer[out] = HaloSprite(
                position: SIMD2(radius * cosf(angle), radius * sinf(angle)),
                radius: 0.005, alpha: (0.04 + 0.07 * mote.depth) * (0.4 + 0.6 * live),
                color: SIMD3(0.56, 0.72, 0.79)
            )
            out += 1
        }
    }
}
