import Foundation

/// The orb: an airy globe of fine dust, drifting ridges and a bright rim, turning slowly in space. Brightness and colour are linear light.
///
/// The code is not drawn. It only shades the colour of stars that are there anyway, by as little as the scanner needs ("informed
/// embedding"): for every frame the field works out what a scanner would read from the natural picture, and changes only what is
/// missing. Red and green are traded against each other so that the brightness of a star never changes; brightness is what an eye would
/// notice first. The chips stay still on screen while the stars pass through them, so no star keeps a tell-tale colour.
///
/// The shape is the same for every code. A new code only changes the colours, so nothing jumps when it is refreshed.
public struct SphereParticleField: Sendable {
    /// The globe's radius in its own units. The success animation reaches a little further.
    public static let radius: Float = 1
    /// Seconds for one turn.
    static let turn = 38.0
    /// Length of the success animation in seconds (`HaloAppearance.completion` runs 0...1 over it).
    public static let successDuration = 1.9

    static let dustCount = 5_200
    static let shellCount = 5_600
    static let ridgeCount = 5
    private static let starsPerRidge = 1_150
    /// Stars before this one end up on the success ring, the others on the check mark.
    static var ringCount: Int { dustCount + shellCount }
    private static let waveCount = 3_000
    private static let brightest: Float = 0.8

    private static let mint = SIMD3<Float>(0.10, 1, 0.40)
    /// Where the light comes from.
    private static let key = SIMD3<Float>(-0.48, -0.58, 0.66)
    /// The check mark's corners.
    private static let check: [SIMD2<Float>] = [SIMD2(-0.39, 0.03), SIMD2(-0.11, 0.31), SIMD2(0.42, -0.29)]

    private enum Tone { static let dust = 0, shell = 1, ridge = 2, accent = 3 }

    private struct Star: Sendable {
        /// Place on the unit sphere. For a ridge star: longitude as (cos, 0, sin), its height comes from the ridge.
        var place: SIMD3<Float>
        var size: Float
        var light: Float
        /// Colour: `tone` of the palette, `blend` of the way to `toward`.
        var tone: Int
        var toward: Int
        var blend: Float
        /// Which ridge it rides on, or -1; where along it (0..<1) and how far beside it.
        var ridge = -1
        var along: Float = 0
        var beside: Float = 0
        /// Slow twinkle: turns per second, phase, depth.
        var pace: Float
        var phase: Float
        var depth: Float
        /// Where the star settles when pairing succeeds: on the ring, or on the check mark inside it.
        var home = SIMD2<Float>.zero
        /// How it looks there. Most stars become a grain of the shape, the rest fade into the dust around it.
        var homeLight: Float = 0
        var homeSize: Float = 0
        /// 0...1: how much of its own colour it keeps among the green.
        var homeTint: Float = 0
        /// 0...1: how late it leaves for `home`, so the shape condenses instead of snapping.
        var delay: Float = 0
    }

    private let stars: [Star]
    public var spriteCount: Int { stars.count + Self.waveCount }

    // Scratch space, kept so that a frame allocates nothing.
    private static let ridgeSteps = 128
    /// Height of each ridge along its length, as (cos, sin) of the latitude.
    private var ridgeLine = [SIMD2<Float>](repeating: .zero, count: ridgeCount * (ridgeSteps + 1))
    private var chipOfStar: [UInt16]
    private var weightOfStar: [Float]
    private var red = [Float](repeating: 0, count: VeilLayout.chipCount)
    private var blue = [Float](repeating: 0, count: VeilLayout.chipCount)
    private var green = [Float](repeating: 0, count: VeilLayout.chipCount)
    private var weight = [Float](repeating: 0, count: VeilLayout.chipCount)
    private var natural = [Float](repeating: 0, count: VeilLayout.chipCount)
    /// The redness each chip would have if it were like its surroundings, and how much bluer it is.
    private var usualRed = [Float](repeating: 0, count: VeilLayout.chipCount)
    private var extraBlue = [Float](repeating: 0, count: VeilLayout.chipCount)
    private var wanted = [Float](repeating: 0, count: VeilLayout.chipCount)
    private var redGain = [Float](repeating: 1, count: VeilLayout.chipCount)
    private var read = [Float](repeating: 0, count: VeilLayout.dataBits)
    private var room = [Float](repeating: 0, count: VeilLayout.dataBits)

    /// A few slow waves over the sphere, -1...1: where the surface is thin and where it gathers.
    private static func weather(_ p: SIMD3<Float>, _ shift: Float) -> Float {
        let a = sinf(2.1 * p.x + 1.3 * p.y + shift) * cosf(1.7 * p.z - 0.8 * p.x + 2 * shift)
        let b = sinf(3.4 * p.y - 2.2 * p.z + 1.7 * shift) * cosf(2.9 * p.x + 1.1 * p.y - shift)
        return 0.6 * a + 0.4 * b
    }

    public init() {
        var random = SplitMix64(seed: 0x4F52_4234)
        func unit() -> Float { Float(random.unit()) }
        func jitter() -> Float { Float(random.triangular()) }
        /// Mostly dim, some medium, a few bright, one in a hundred brilliant.
        func magnitude() -> Float {
            let roll = unit()
            return roll < 0.75 ? 0.45 + 0.45 * unit() : roll < 0.95 ? 1 + 0.7 * unit() : roll < 0.99 ? 2 + unit() : 3.4 + 1.4 * unit()
        }
        var sky: [Star] = []
        sky.reserveCapacity(18_000)
        let golden = Float.pi * (3 - sqrtf(5))

        for index in 0..<Self.dustCount {
            let y = 1 - 2 * (Float(index) + unit()) / Float(Self.dustCount), ring = sqrtf(max(0, 1 - y * y))
            let angle = Float(index) * golden + jitter() * 0.10
            let place = SIMD3(ring * cosf(angle), y, ring * sinf(angle)) * (1 - 0.05 * unit() * unit())
            sky.append(Star(
                place: place, size: 0.0021 + 0.0010 * unit(), light: 0.21 * magnitude(), tone: Tone.dust, toward: Tone.accent,
                blend: min(1, max(0, 0.5 * Self.weather(place, 0.4) + 0.35 * unit())), pace: 0.10 + 0.20 * unit(), phase: unit(), depth: 0.08
            ))
        }
        while sky.count < Self.ringCount {
            let y = 1 - 2 * unit(), ring = sqrtf(max(0, 1 - y * y)), angle = 2 * .pi * unit()
            let place = SIMD3(ring * cosf(angle), y, ring * sinf(angle)), dense = 0.5 + 0.5 * Self.weather(place, 1.9)
            guard unit() < 0.10 + 1.1 * dense * dense * dense else { continue } // wide thin places, a few thick ones
            let warm = Self.weather(place, 3.1)
            sky.append(Star(
                place: place * (1 - 0.03 * unit()), size: 0.0023 + 0.0018 * unit(), light: 0.36 * magnitude(), tone: Tone.shell,
                toward: Tone.accent, blend: warm > 0.22 ? 0.9 : 0, pace: 0.12 + 0.25 * unit(), phase: unit(), depth: 0.10
            ))
        }
        for ridge in 0..<Self.ridgeCount {
            // Uneven clusters along the ridge, with a thin stream between them.
            let clusters = (0..<13).map { _ in (at: unit(), wide: 0.010 + 0.035 * unit()) }
            for _ in 0..<Self.starsPerRidge {
                let cluster = clusters[Int(random.next() % UInt64(clusters.count))], gathered = unit() < 0.62
                let along = gathered ? cluster.at + cluster.wide * jitter() : unit(), bright = magnitude()
                let longitude = along * 2 * .pi
                sky.append(Star(
                    place: SIMD3(cosf(longitude), 0, sinf(longitude)), size: 0.0025 + 0.0021 * unit() + (bright > 3 ? 0.0026 : bright > 1.9 ? 0.0010 : 0),
                    light: (gathered ? 1.05 : 0.50) * bright, tone: ridge % 2 == 1 ? Tone.accent : Tone.ridge, toward: Tone.dust,
                    blend: 0.25 * unit() * unit(), ridge: ridge, along: along - along.rounded(.down),
                    beside: jitter() * (gathered ? 0.060 : 0.085), pace: 0.15 + 0.35 * unit(), phase: unit(), depth: bright > 3 ? 0.20 : 0.12
                ))
            }
        }
        Self.settle(&sky)
        stars = sky
        chipOfStar = [UInt16](repeating: 0, count: sky.count)
        weightOfStar = [Float](repeating: 0, count: sky.count)
    }

    /// Gives every star its place in the ring or the check mark. The shapes are made of loose grains, not strokes: they gather towards the
    /// middle of the line and thin out beside it, lie thicker in some places than in others, and no two are alike.
    private static func settle(_ sky: inout [Star]) {
        var random = SplitMix64(seed: 0x53_5543)
        func unit() -> Float { Float(random.unit()) }
        /// Bell-shaped, -1...1, with long thin flanks.
        func scatter() -> Float {
            let bell = Float(random.triangular() + random.triangular()) / 2
            return unit() < 0.80 ? bell : bell * 2.6
        }
        func grain() -> (light: Float, size: Float) {
            let roll = unit()
            return roll < 0.70 ? (0.10 + 0.25 * unit(), 0.0026 + 0.0010 * unit())
                : roll < 0.94 ? (0.40 + 0.30 * unit(), 0.0032 + 0.0012 * unit()) : (0.80, 0.0044 + 0.0022 * unit())
        }
        let short = check[1] - check[0], long = check[2] - check[1]
        let shortLength = sqrtf((short * short).sum()), longLength = sqrtf((long * long).sum()), bend = shortLength / (shortLength + longLength)
        for index in sky.indices {
            let onCheck = index >= ringCount, isGrain = unit() < (onCheck ? 0.26 : 0.30)
            sky[index].delay = unit()
            sky[index].homeTint = unit() < 0.16 ? 0.35 + 0.45 * unit() : 0.12 * unit()
            (sky[index].homeLight, sky[index].homeSize) = isGrain ? grain() : (0.018 + 0.05 * unit() * unit(), 0.0024)
            if onCheck {
                let along = unit(), first = along < bend
                let direction = first ? short / shortLength : long / longLength
                let point = (first ? check[0] : check[1]) + (first ? short : long) * (first ? along / bend : (along - bend) / (1 - bend))
                // Fuller in the middle of the stroke, tapering off at both ends.
                let body = 0.040 + 0.024 * sinf(.pi * min(1, max(0, along)))
                let beside = scatter() * (isGrain ? body : 0.16)
                sky[index].home = point + SIMD2(-direction.y, direction.x) * beside + direction * scatter() * 0.03
                sky[index].delay = 0.35 + 0.65 * along // the stroke is drawn from its short end to its long one
            } else {
                var angle = unit() * 2 * .pi
                // Clumps and thin places around the ring, like the ridges the stars come from.
                let thick = 0.5 + 0.30 * sinf(3 * angle + 0.7) + 0.20 * sinf(7 * angle + 2.1)
                if isGrain, unit() > 0.45 + 0.75 * thick { angle += 0.35 * unit() }
                let radius = 0.90 + scatter() * (isGrain ? 0.050 + 0.030 * thick : 0.20)
                sky[index].home = SIMD2(cosf(angle), sinf(angle)) * radius
            }
        }
    }

    // MARK: Drawing

    private struct Rotation {
        let c, s: Float
        init(_ angle: Float) { c = cosf(angle); s = sinf(angle) }
        func apply(_ p: SIMD2<Float>) -> SIMD2<Float> { SIMD2(c * p.x - s * p.y, s * p.x + c * p.y) }
    }

    private static func ease(_ value: Float) -> Float {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }

    /// `time` as an angle for something that takes `period` seconds, exact however long the app has been running.
    private static func angle(_ time: Double, _ period: Double) -> Float {
        Float(time.truncatingRemainder(dividingBy: period) / period * 2 * .pi)
    }

    /// Lets the ridges breathe: long waves of different, unrelated periods, so the movement never visibly repeats.
    private mutating func shapeRidges(_ time: Double) {
        let latitudes: [Float] = [-0.80, -0.38, 0.06, 0.46, 0.86]
        for ridge in 0..<Self.ridgeCount {
            let phase = Float(ridge) * 1.31, sway = Self.angle(time, 23 + Double(ridge) * 3.7)
            let roll = Self.angle(time, 31 - Double(ridge) * 2.3), breath = 1 + 0.10 * sinf(Self.angle(time, 9 + Double(ridge) * 1.1))
            for step in 0...Self.ridgeSteps {
                let t = Float(step) / Float(Self.ridgeSteps) * 2 * .pi
                let wave = 0.34 * sinf(t + phase + 0.25 * sinf(sway)) + 0.24 * sinf(2 * t + phase + 0.5 * sinf(roll))
                    + 0.08 * sinf(3 * t - phase + sway) + 0.030 * sinf(7 * t + roll)
                let latitude = latitudes[ridge] + wave * breath
                ridgeLine[ridge * (Self.ridgeSteps + 1) + step] = SIMD2(cosf(latitude), sinf(latitude))
            }
        }
    }

    /// Writes one frame.
    ///
    /// - Parameters:
    ///   - signal: what to hide, or nil for an orb that carries nothing. Ignored as soon as `appearance.completion` is above 0.
    ///   - strength: see `VeilTransmitter.strength(age:)`.
    public mutating func write(
        signal: VeilSignal?, strength: Float = 0, colors: OrbColors = OrbPalette.glacierGold.colors, appearance: HaloAppearance,
        into buffer: UnsafeMutableBufferPointer<HaloSprite>
    ) {
        precondition(buffer.count >= spriteCount)
        let time = appearance.motionTime.isFinite ? appearance.motionTime : 0
        let spin = Rotation(Self.angle(time, Self.turn)), tilt = Rotation(0.26), roll = Rotation(-0.36)
        // Each ridge drifts over the surface at its own pace.
        let drifts = (0..<Self.ridgeCount).map { Rotation(Self.angle(time, Self.turn) + Self.angle(time, [610, 850, 700, 940, 760][$0])) }
        shapeRidges(time)
        let tones = [colors.dust, colors.shell, colors.ridge, colors.accent]
        let clock = Float(time.truncatingRemainder(dividingBy: 1000)) // every pace is a multiple of 1/1000 Hz, so this never jumps
        let finishing = appearance.completion > 0
        let hidden = finishing ? nil : signal
        if hidden != nil {
            for chip in red.indices { red[chip] = 0; green[chip] = 0; blue[chip] = 0 }
        }
        for (index, star) in stars.enumerated() {
            var place = star.place, turn = spin
            if star.ridge >= 0 {
                let at = star.along * Float(Self.ridgeSteps), step = min(Self.ridgeSteps - 1, Int(at)), row = star.ridge * (Self.ridgeSteps + 1) + step
                let line = ridgeLine[row] + (ridgeLine[row + 1] - ridgeLine[row]) * (at - Float(step))
                // A small step beside the ridge, along the meridian.
                let up = SIMD2(line.x - star.beside * line.y, line.y + star.beside * line.x)
                place = SIMD3(up.x * star.place.x, up.y, up.x * star.place.z) / max(1, sqrtf((up * up).sum()))
                turn = drifts[star.ridge]
            }
            let turned = turn.apply(SIMD2(place.x, -place.z)) // about the vertical axis
            let leaned = tilt.apply(SIMD2(place.y, -turned.y))
            let flat = roll.apply(SIMD2(turned.x, leaned.x)), depth = leaned.y
            let edge = 1 - abs(depth), rim = edge * edge * edge * sqrtf(max(0, edge))
            let lit = max(0, flat.x * Self.key.x + flat.y * Self.key.y + depth * Self.key.z)
            // The far side fades into the near one, or stars would flash as they come round the edge.
            let near = Self.ease((depth + 0.22) / 0.44)
            let shade = 0.13 + (0.19 + 0.40 * lit * lit) * near + 1.75 * rim
            let twinkle = 1 + star.depth * sinf(2 * .pi * (star.pace * clock + star.phase))
            let glow = star.ridge >= 0 ? 1 + 0.35 * appearance.tighten : 1
            let color = tones[star.tone] + (tones[star.toward] - tones[star.tone]) * star.blend
            // No star is brighter than the screen can show: what is above that would be cut off, and its colour with it. It gets larger
            // instead, but not by much: a big soft dot is a blur.
            let light = min(Self.brightest * 2, star.light * shade * twinkle * glow), size = star.size * (0.88 + 0.20 * depth)
            let sprite = HaloSprite(
                position: flat, radius: light > Self.brightest ? size * sqrtf(light / Self.brightest) : size, alpha: min(Self.brightest, light),
                color: color
            )
            buffer[index] = sprite
            guard hidden != nil else { continue }
            let spot = ChipMap.spot(at: flat)
            chipOfStar[index] = spot.chip
            weightOfStar[index] = spot.weight
            if spot.weight > 0 {
                let energy = spot.weight * sprite.alpha * sprite.radius * sprite.radius * 10_000
                red[Int(spot.chip)] += energy * sprite.color.x
                green[Int(spot.chip)] += energy * sprite.color.y
                blue[Int(spot.chip)] += energy * sprite.color.z
            }
        }
        if let hidden {
            embed(hidden, strength: strength.isFinite ? max(0, strength) : 0)
            for index in stars.indices where weightOfStar[index] > 0 {
                let chip = Int(chipOfStar[index]), share = weightOfStar[index]
                // Clamp the trade as a pair so even a mixed or clipped star keeps its luminance.
                let color = buffer[index].color, ratio: Float = 0.2126 / 0.7152
                let delta = color.x * (redGain[chip] - 1) * share
                let trade = max(max(-color.x, (color.y - 1.3) / ratio), min(delta, 1.3 - color.x, color.y / ratio))
                buffer[index].color.x += trade
                buffer[index].color.y -= ratio * trade
            }
        }
        if finishing { celebrate(appearance, time: clock, spin: spin, into: buffer) }
        for index in 0..<Self.waveCount {
            buffer[stars.count + index] = finishing ? Self.shockwave(index, clock: Self.clock(appearance) - Self.burstAt) : HaloSprite()
        }
    }

    // MARK: Hiding the signal

    /// Finds the smallest change of redness that makes every bit read as `signal` asks. It uses the very measure the scanner uses
    /// (`VeilMeasure`): dark chips count for less, and a chip far off the average counts only so much.
    private mutating func embed(_ signal: VeilSignal, strength: Float) {
        var light: Float = 0
        for chip in red.indices { light += red[chip] + green[chip] }
        light /= Float(red.count)
        var tint = VeilTint()
        var sum: Float = 0, total: Float = 0
        let (starts, neighbours) = VeilLayout.neighbours
        for chip in natural.indices {
            let here = red[chip] + green[chip]
            natural[chip] = here > 0 ? red[chip] / here : 0
            weight[chip] = VeilMeasure.weight(light: here, average: light)
            var near = SIMD3<Float>.zero
            for index in starts[chip]..<starts[chip + 1] { near += SIMD3(red[neighbours[index]], green[neighbours[index]], blue[neighbours[index]]) }
            let colour = VeilMeasure.colour(SIMD3(red[chip], green[chip], blue[chip]), near)
            usualRed[chip] = natural[chip] - colour.red
            extraBlue[chip] = colour.blue
            tint.add(colour.blue, colour.red, weight[chip])
            total += weight[chip]
        }
        guard total > 0 else {
            for chip in redGain.indices { redGain[chip] = 1 }
            return
        }
        let slope = tint.slope
        for chip in usualRed.indices {
            usualRed[chip] += slope * extraBlue[chip]
            sum += weight[chip] * (natural[chip] - usualRed[chip])
        }
        let usual = total / Float(weight.count)
        for chip in wanted.indices { wanted[chip] = natural[chip] }
        func missing(_ have: Float, _ want: Float) -> Float {
            if abs(want) < 1e-5 || have * (want > 0 ? 1 : -1) >= abs(want) { return 0 }
            return want - have
        }
        // Some chips cannot go as far as asked; the others of the same bit make up for it in the next round.
        for _ in 0..<4 {
            let middle = sum / total
            for bit in read.indices { read[bit] = 0; room[bit] = 0 }
            var sync: Float = 0, syncRoom: Float = 0
            for (index, chip) in VeilLayout.chips.enumerated() {
                let value = chip.sign * weight[index] * VeilMeasure.limited(wanted[index] - usualRed[index] - middle)
                if chip.bit < 0 {
                    sync += value
                    syncRoom += weight[index]
                } else {
                    read[chip.bit] += value
                    room[chip.bit] += weight[index]
                }
            }
            let syncShift = missing(sync, signal.sync * strength * usual * 0.9 * Float(VeilLayout.syncChips)) / max(1e-3, syncRoom)
            sum = 0
            for (index, chip) in VeilLayout.chips.enumerated() {
                let shift = chip.bit < 0 ? syncShift : missing(
                    read[chip.bit], signal.data[chip.bit] * strength * usual * Float(VeilLayout.chipsPerBit)
                ) / max(0.02, room[chip.bit])
                // Gold with much less red turns green, which an eye does notice.
                let from = natural[index], low = max(from - 0.24, 0.62 * from / (1 - 0.38 * from)), high = min(0.90, from + 0.24)
                wanted[index] = min(high, max(low, wanted[index] + chip.sign * shift))
                sum += weight[index] * (wanted[index] - usualRed[index])
            }
        }
        for chip in redGain.indices {
            guard red[chip] > 0, green[chip] > 0 else {
                redGain[chip] = 1
                continue
            }
            // Trade red for green at equal luminance (Rec. 709).
            let bright = 0.2126 * red[chip] + 0.7152 * green[chip], share = wanted[chip]
            let scale = bright / (0.2126 * share + 0.7152 * (1 - share))
            redGain[chip] = min(8, scale * share / red[chip])
        }
    }

    /// Which chip a spot of the disc belongs to and how much, looked up instead of searched.
    private enum ChipMap {
        static let side = 512
        static let half: Float = 1.05

        static let spots: [(chip: UInt16, weight: Float)] = {
            var spots = [(chip: UInt16, weight: Float)](repeating: (0, 0), count: side * side)
            let soft = 0.008, unit = Double(half) * 2 / Double(side)
            for (index, chip) in VeilLayout.chips.enumerated() {
                let centre = (chip.position + Double(half)) / unit, reach = Int((VeilLayout.patch + soft) / unit) + 2
                for y in (Int(centre.y) - reach)...(Int(centre.y) + reach) {
                    for x in (Int(centre.x) - reach)...(Int(centre.x) + reach) {
                        let away = SIMD2(Double(x) + 0.5, Double(y) + 0.5) * unit - Double(half) - chip.position
                        let distance = (away * away).sum().squareRoot()
                        let weight = Float(min(1, max(0, (VeilLayout.patch + soft - distance) / (2 * soft))))
                        if weight > spots[y * side + x].weight { spots[y * side + x] = (UInt16(index), weight) }
                    }
                }
            }
            return spots
        }()

        @inline(__always)
        static func spot(at point: SIMD2<Float>) -> (chip: UInt16, weight: Float) {
            let place = (point / half + 1) * Float(side) / 2
            return spots[min(side - 1, max(0, Int(place.y))) * side + min(side - 1, max(0, Int(place.x)))]
        }
    }

    // MARK: Success

    /// When the orb has drawn its breath and bursts.
    private static let burstAt: Float = 0.34

    private static func clock(_ appearance: HaloAppearance) -> Float { min(1, max(0, appearance.completion)) * Float(successDuration) }

    /// The orb draws a breath, bursts, and its stars condense into a ring with a check mark.
    private func celebrate(_ appearance: HaloAppearance, time: Float, spin: Rotation, into buffer: UnsafeMutableBufferPointer<HaloSprite>) {
        let clock = Self.clock(appearance)
        let gather = Self.ease(clock / Self.burstAt), release = max(0, min(1, clock - Self.burstAt))
        let reach = (1 - 0.30 * gather * (1 - release)) * (1 + 0.42 * sinf(.pi * sqrtf(release)))
        let whirl = Rotation(1.5 * (1 - (1 - release) * (1 - release)))
        let flash = 1 + 1.4 * gather * expf(-max(0, clock - Self.burstAt) * 4.5)
        for (index, star) in stars.enumerated() {
            var sprite = buffer[index]
            let settle = Self.ease((clock - Self.burstAt - 0.10 - 0.50 * star.delay) / 0.72)
            // Once in place the grains stay alive: the ring turns with the globe, and every grain sways and glimmers at its own pace.
            let sway = 2 * .pi * (star.pace * time + star.phase), onCheck = index >= Self.ringCount
            let home = (onCheck ? star.home : spin.apply(star.home) * (1 + 0.012 * sinf(sway * 0.5)))
                + SIMD2(cosf(sway), sinf(sway * 0.8 + 1)) * (onCheck ? 0.0045 : 0.006)
            let loose = whirl.apply(sprite.position) * reach
            sprite.position = loose + (home - loose) * settle
            sprite.radius += (star.homeSize - sprite.radius) * settle
            let settled = star.homeLight * (1 + 2.2 * star.depth * sinf(sway))
            sprite.alpha = sprite.alpha * flash + (settled - sprite.alpha * flash) * settle
            let green = Self.mint + (sprite.color - Self.mint) * star.homeTint
            sprite.color += (green - sprite.color) * max(settle, 0.55 * release)
            buffer[index] = sprite
        }
    }

    /// The ring of light the burst throws off.
    private static func shockwave(_ index: Int, clock: Float) -> HaloSprite {
        let t = min(1, max(0, clock / 0.85)), angle = Float(index) * 2.399_963
        let hash = sinf(Float(index) * 12.9898) * 43_758.547, ragged = hash - hash.rounded(.down) - 0.5
        let radius = 0.50 + 0.80 * (1 - (1 - t) * (1 - t) * (1 - t)) + ragged * (0.03 + 0.10 * t)
        let light: Float = t > 0 && t < 1 ? 0.22 * (1 - t) * (1 - t) : 0
        return HaloSprite(position: SIMD2(cosf(angle), sinf(angle)) * radius, radius: 0.0050, alpha: light, color: mint)
    }
}
