import Foundation

/// Where the hidden signal of an orb lives: 672 small patches ("chips") scattered over the globe's disc like the seeds of a sunflower, so
/// they form no ring, row or repeating figure. Units are globe radii, y down (screen convention).
///
/// Every data bit is spread over four chips far apart, two of which gain a little red and two lose some. A scanner that knows the
/// pattern adds them up; an eye that does not sees stars of slightly different colours, which the globe has anyway.
enum VeilLayout {
    static let dataBits = 144
    static let chipsPerBit = 4
    static let syncChips = 96
    static let chipCount = dataBits * chipsPerBit + syncChips
    /// Beyond this radius nothing is hidden: the scanner finds the globe by its rim.
    static let reach = 0.90
    /// Radius of the patch a chip is measured over.
    static let patch = 0.029

    /// Half side of the square around a chip that says what colour is usual there.
    static let around = 0.13

    struct Chip: Sendable {
        let position: SIMD2<Double>
        /// Middle of that square: at the chip, but far enough from the rim to have only globe in it.
        let surroundings: SIMD2<Double>
        /// The data bit it carries, or -1 for the synchronisation pattern.
        let bit: Int
        let sign: Float
    }

    static let chips: [Chip] = {
        let golden = Double.pi * (3 - 5.0.squareRoot())
        var places = (0..<chipCount).map { index -> SIMD2<Double> in
            let radius = reach * ((Double(index) + 0.5) / Double(chipCount)).squareRoot(), angle = Double(index) * golden
            return SIMD2(radius * cos(angle), radius * sin(angle))
        }
        // A fixed, public shuffle. It is not a key: it only spreads each bit, so glare or a fingerprint hides a part of a bit at most.
        var random = SplitMix64(seed: 0x5665_696C_4F72_6231)
        for index in stride(from: places.count - 1, to: 0, by: -1) {
            places.swapAt(index, Int(random.next() % UInt64(index + 1)))
        }
        let flips = (0..<dataBits).map { _ in random.next() & 1 == 0 ? Float(1) : -1 }
        return places.enumerated().map { index, place in
            let away = (place * place).sum().squareRoot(), inner = place * min(1, 0.77 / max(1e-9, away))
            if index < syncChips { return Chip(position: place, surroundings: inner, bit: -1, sign: index % 2 == 0 ? 1 : -1) }
            let bit = (index - syncChips) % dataBits, turn = (index - syncChips) / dataBits
            return Chip(position: place, surroundings: inner, bit: bit, sign: (turn % 2 == 0 ? 1 : -1) * flips[bit])
        }
    }()

    /// The chips in the surroundings of each chip: `list[starts[i]..<starts[i + 1]]`.
    static let neighbours: (starts: [Int], list: [Int]) = {
        let reach = around * 2 / Double.pi.squareRoot()
        var starts = [0], list: [Int] = []
        for chip in chips {
            list += chips.indices.filter { index in
                let gap = chips[index].position - chip.surroundings
                return (gap * gap).sum() < reach * reach
            }
            starts.append(list.count)
        }
        return (starts, list)
    }()

    static let sync = Array(chips[..<syncChips])
    static let data = Array(chips[syncChips...])
}

/// How much one chip counts and what it says. The orb and the scanner must agree on this exactly, so it exists once.
enum VeilMeasure {
    /// 0...1: a chip as bright as the average one counts about three quarters, a dark one hardly at all.
    @inline(__always)
    static func weight(light: Float, average: Float) -> Float {
        average > 0 && light > 0 ? light / (light + 0.35 * average) : 0
    }

    /// How much redder a chip is than its surroundings, and how much bluer. A reflection, a shadow or a tinted corner of the picture changes
    /// both alike, so it drops out here.
    @inline(__always)
    static func colour(_ chip: SIMD3<Float>, _ surroundings: SIMD3<Float>) -> (red: Float, blue: Float) {
        (chip.x / max(1e-6, chip.x + chip.y) - surroundings.x / max(1e-6, surroundings.x + surroundings.y),
         VeilTint.blue(chip.x, chip.y, chip.z) - VeilTint.blue(surroundings.x, surroundings.y, surroundings.z))
    }

    /// Redness relative to the average, held within limits: one golden star must not outvote three quiet chips.
    @inline(__always)
    static func limited(_ value: Float) -> Float { max(-0.22, min(0.22, value)) }
}

/// Blue relative to luminance is unchanged by the red/green trade. Use it to
/// estimate how much of the red share belongs to the artwork in this frame.
struct VeilTint {
    private var n: Float = 0, x: Float = 0, y: Float = 0
    private var xx: Float = 0, xy: Float = 0

    static func blue(_ r: Float, _ g: Float, _ b: Float) -> Float {
        min(4, b / max(1e-8, g + (0.2126 / 0.7152) * r))
    }

    mutating func add(_ blue: Float, _ share: Float, _ weight: Float) {
        n += weight
        x += weight * blue
        y += weight * share
        xx += weight * blue * blue
        xy += weight * blue * share
    }

    var slope: Float {
        guard n > 0 else { return 0 }
        // Regularise near-monochrome frames so blue noise has little influence.
        let value = (xy - x * y / n) / max(1e-6, xx - x * x / n + 0.005 * n)
        return value.isFinite ? min(1, max(-1, value)) : 0
    }
}
