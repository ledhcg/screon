import Foundation

/// Finds an orb in a picture and reads the symbol hidden in it.
///
/// Nothing in the picture marks the code, so the order is: the outline of the globe gives place, size and tilt; turning the known
/// synchronisation pattern until it correlates gives the rotation; adding up the chips of each bit gives 144 soft values; and only a
/// valid checksum says that any of it was real. After the first symbol the position is known and the search is skipped.
struct VeilDetector: Sendable {
    struct Reading: Sendable {
        let frame: VeilFrame.Decoded
        let pose: VeilPose
    }

    /// More pixels than this are not looked at: the summed tables would take too much memory. A camera picture has under a million.
    private static let maxPixels = 4_000_000

    /// sRGB to linear light, 0...4095. Light adds up only in linear values.
    private static let linear: [UInt32] = (0..<256).map { value in
        let v = Double(value) / 255
        return UInt32(((v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)) * 4095).rounded())
    }

    private var width = 0
    private var height = 0
    /// Summed-area tables. They may wrap around; differences over a patch come out right all the same.
    private var red: [UInt32] = []
    private var green: [UInt32] = []
    private var blue: [UInt32] = []
    /// The light of the dark around the globe (reflections, a grey room): it carries nothing and is taken off.
    private var darkRed = 0.0
    private var darkGreen = 0.0
    private var darkBlue = 0.0
    private var slope: Float = 0

    private var tracked: VeilPose?
    private var missed = 0
    private var search = 0
    /// A valid outline gets one bounded sweep per picture. Give legacy codes
    /// a chance after a sweep cycle, or immediately when there is no outline.
    private(set) var searchingGlobe = false
    /// Evidence for the symbol on screen, added up over the pictures that show it.
    private var evidence = [Float](repeating: 0, count: VeilLayout.dataBits)
    private var evidenceBefore = [Float](repeating: 0, count: VeilLayout.dataBits)
    private var polarity = 0.0

    mutating func reset() {
        tracked = nil
        missed = 0
        search = 0
        searchingGlobe = false
        polarity = 0
    }

    /// Reads one picture. `centre` and `radius` say roughly where a globe would be: anywhere inside it is close enough.
    mutating func read(_ image: HaloImage, centre: SIMD2<Double>, radius: Double) -> Reading? {
        searchingGlobe = false
        guard image.width * image.height <= Self.maxPixels, centre.x.isFinite, centre.y.isFinite, radius.isFinite, radius > 8 else { return nil }
        load(image)
        measureDark(centre: centre, radius: radius)
        if let pose = tracked {
            searchingGlobe = true
            if let frame = decode(at: pose) { return keep(frame, pose) }
            let better = climb(pose, rounds: 3, step: 0.6)
            if let frame = decode(at: better, again: true) { return keep(frame, better) }
            missed += 1
            if missed >= 8 { tracked = nil }
            return nil
        }
        missed = 0
        guard let outline = outline(from: centre, radius: radius) else { return nil }
        searchingGlobe = true
        for candidate in candidates(outline) {
            let pose = climb(candidate, rounds: 4)
            if let frame = decode(at: pose, fresh: true) { return keep(frame, pose) }
        }
        searchingGlobe = search != 0
        return nil
    }

    // MARK: Light

    private mutating func load(_ image: HaloImage) {
        width = image.width
        height = image.height
        let row = width + 1, count = row * (height + 1)
        if red.count != count {
            red = [UInt32](repeating: 0, count: count)
            green = [UInt32](repeating: 0, count: count)
            blue = [UInt32](repeating: 0, count: count)
        }
        let table = Self.linear, pixels = image.pixels
        red.withUnsafeMutableBufferPointer { red in
            green.withUnsafeMutableBufferPointer { green in
                blue.withUnsafeMutableBufferPointer { blue in
                    table.withUnsafeBufferPointer { table in
                        for y in 0..<height {
                            var sumBlue: UInt32 = 0
                            var sumRed: UInt32 = 0, sumGreen: UInt32 = 0
                            var above = y * row + 1, offset = y * image.bytesPerRow
                            for _ in 0..<width {
                                sumBlue &+= table[Int(pixels[offset])]
                                blue[above + row] = blue[above] &+ sumBlue
                                sumRed &+= table[Int(pixels[offset + 2])]
                                sumGreen &+= table[Int(pixels[offset + 1])]
                                red[above + row] = red[above] &+ sumRed
                                green[above + row] = green[above] &+ sumGreen
                                above += 1
                                offset += 4
                            }
                        }
                    }
                }
            }
        }
    }

    /// Mean of a table over the square of half side `reach` around `centre`, edges cut mid-pixel. Nil unless all of it is in the picture.
    @inline(__always)
    private func mean(_ table: [UInt32], _ centre: SIMD2<Double>, _ reach: Double) -> Double? {
        let left = centre.x - reach, right = centre.x + reach, top = centre.y - reach, bottom = centre.y + reach
        guard left >= 0, top >= 0, right < Double(width), bottom < Double(height), reach > 0 else { return nil }
        let row = width + 1, base = table[Int(top) * row + Int(left)]
        @inline(__always) func value(_ index: Int) -> Double { Double(Int32(bitPattern: table[index] &- base)) }
        @inline(__always) func at(_ x: Double, _ y: Double) -> Double {
            let column = Int(x), line = Int(y), fx = x - Double(column), fy = y - Double(line), index = line * row + column
            return (value(index) * (1 - fx) + value(index + 1) * fx) * (1 - fy)
                + (value(index + row) * (1 - fx) + value(index + row + 1) * fx) * fy
        }
        return (at(right, bottom) - at(left, bottom) - at(right, top) + at(left, top)) / (4 * reach * reach)
    }

    private mutating func measureDark(centre: SIMD2<Double>, radius: Double) {
        var samples: [(green: Double, red: Double, blue: Double)] = []
        for step in 0..<24 {
            let angle = Double(step) * .pi / 12, point = centre + SIMD2(cos(angle), sin(angle)) * radius * 1.32
            if let r = mean(red, point, 3), let g = mean(green, point, 3), let b = mean(blue, point, 3) { samples.append((g, r, b)) }
        }
        samples.sort { $0.green < $1.green }
        let quiet = samples.isEmpty ? nil : samples[samples.count / 4]
        darkGreen = quiet?.green ?? 0
        darkRed = quiet?.red ?? 0
        darkBlue = quiet?.blue ?? 0
        // Estimate once per picture, independently of the unknown rotation.
        var tint = VeilTint()
        let reach = max(1, radius * VeilLayout.patch)
        for chip in VeilLayout.data {
            let p = centre + chip.position * radius
            guard let r = mean(red, p, reach), let g = mean(green, p, reach), let b = mean(blue, p, reach) else { continue }
            let x = Float(max(0, r - darkRed)), y = Float(max(0, g - darkGreen)), z = Float(max(0, b - darkBlue))
            if x + y > 15 { tint.add(VeilTint.blue(x, y, z), x / (x + y), (x + y) / (x + y + 50)) }
        }
        slope = tint.slope
    }

    /// Light of one chip in all three channels, the dark taken off.
    @inline(__always)
    private func light(_ pose: VeilPose, _ place: SIMD2<Double>, _ reach: Double) -> SIMD3<Float>? {
        let point = pose.map(place)
        guard let r = mean(red, point, reach), let g = mean(green, point, reach), let b = mean(blue, point, reach) else { return nil }
        return SIMD3(Float(max(0, r - darkRed)), Float(max(0, g - darkGreen)), Float(max(0, b - darkBlue)))
    }

    /// Weighted, centred and limited redness of `chips` (`VeilMeasure`). Nil unless all of them are in the picture.
    private func values(_ pose: VeilPose, _ chips: [VeilLayout.Chip]) -> [Float]? {
        let reach = VeilLayout.patch * 0.90 * pose.scale
        var weights = [Float](), shares = [Float]()
        weights.reserveCapacity(chips.count)
        shares.reserveCapacity(chips.count)
        var total: Float = 0
        for chip in chips {
            guard let seen = light(pose, chip.position, reach) else { return nil }
            let sum = seen.x + seen.y
            weights.append(sum)
            // A few units of light are noise, not colour.
            let tint = VeilTint.blue(seen.x, seen.y, seen.z)
            shares.append(seen.x / max(1, sum) - slope * tint)
            total += sum
        }
        let average = total / Float(chips.count)
        guard average > 4 else { return nil }
        var weighed: Float = 0, weight: Float = 0
        for index in weights.indices {
            weights[index] = VeilMeasure.weight(light: weights[index], average: average)
            weighed += weights[index] * shares[index]
            weight += weights[index]
        }
        let middle = weighed / weight
        for index in shares.indices { shares[index] = weights[index] * VeilMeasure.limited(shares[index] - middle) }
        return shares
    }

    // MARK: Shape

    /// Brightness of red and green around a place, the dark taken off. Nil outside the picture.
    @inline(__always)
    private func glow(_ place: SIMD2<Double>, _ reach: Double) -> Double? {
        guard let r = mean(red, place, reach), let g = mean(green, place, reach) else { return nil }
        return r + g - darkRed - darkGreen
    }

    /// The circle most rays agree on, from `start` somewhere inside the globe.
    ///
    /// Along a ray there are several places where light ends: ridges inside the globe, its rim, words under it, the edge of a window. No
    /// single one can be trusted, but only the rim lies on one circle for nearly all rays. So three places at a time are taken for a
    /// circle, and the circle that most rays pass with an end of light wins.
    private func roughCircle(from start: SIMD2<Double>, radius: Double) -> (centre: SIMD2<Double>, radius: Double)? {
        let box = max(1.5, radius * 0.02), step = max(1, radius * 0.015), rays = 60
        var ends: [[SIMD2<Double>]] = []
        for ray in 0..<rays {
            let angle = Double(ray) * 2 * .pi / Double(rays), direction = SIMD2(cos(angle), sin(angle))
            var distance = radius * 0.2, dark = 0.0, last = 0.0
            var found: [SIMD2<Double>] = []
            while distance < radius * 1.7, let light = glow(start + direction * distance, box) {
                if light > 55 {
                    last = distance
                    dark = 0
                } else {
                    dark += step
                    if dark > radius * 0.09, last > 0 {
                        found.append(start + direction * (last - box * 0.5))
                        last = 0
                    }
                }
                distance += step
            }
            if last > 0 { found.append(start + direction * (last - box * 0.5)) }
            ends.append(Array(found.suffix(6)))
        }
        var random = SplitMix64(seed: 0x5249_4D)
        var best: (centre: SIMD2<Double>, radius: Double)?, votes = Double(rays) * 0.4
        for _ in 0..<220 {
            // Three rays roughly a third of a turn apart make a well-shaped triangle.
            let first = Int(random.next() % UInt64(rays)), points = (0..<3).compactMap { part -> SIMD2<Double>? in
                let ray = (first + part * rays / 3 + Int(random.next() % UInt64(rays / 6))) % rays
                return ends[ray].isEmpty ? nil : ends[ray][Int(random.next() % UInt64(ends[ray].count))]
            }
            guard points.count == 3 else { continue }
            let u = points[1] - points[0], v = points[2] - points[0], cross = 2 * (u.x * v.y - u.y * v.x)
            guard abs(cross) > radius * radius * 0.1 else { continue }
            let uu = (u * u).sum(), vv = (v * v).sum()
            let away = SIMD2(v.y * uu - u.y * vv, u.x * vv - v.x * uu) / cross, size = (away * away).sum().squareRoot(), centre = points[0] + away
            guard size > radius * 0.35, size < radius * 1.6 else { continue }
            var score = 0.0
            for ray in ends {
                var near = 1.0
                for point in ray {
                    let gap = point - centre
                    near = min(near, abs((gap * gap).sum().squareRoot() / size - 1))
                }
                // A tilted globe is an ellipse: near misses count too, only less.
                if near < 0.10 { score += 1 - near * 8 }
            }
            if score > votes { (best, votes) = ((centre, size), score) }
        }
        return best
    }

    /// The outline of the globe: the ellipse through the places where its rim ends, found around `roughCircle` and fitted three times.
    private func outline(from start: SIMD2<Double>, radius: Double) -> VeilPose? {
        guard let rough = roughCircle(from: start, radius: radius) else { return nil }
        var centre = rough.centre, size = rough.radius
        var best: VeilPose?
        for _ in 0..<3 {
            var edge: [SIMD2<Double>] = []
            let box = max(1.5, size * 0.018), step = max(1, size * 0.012)
            for ray in 0..<72 {
                let angle = Double(ray) * .pi / 36, direction = SIMD2(cos(angle), sin(angle))
                var distance = size * 0.8, dark = 0.0, last = 0.0
                while distance < size * 1.22, let light = glow(centre + direction * distance, box) {
                    if light > 55 {
                        last = distance
                        dark = 0
                    } else {
                        dark += step
                        if dark > size * 0.11, last > 0 { break }
                    }
                    distance += step
                }
                if last > 0 { edge.append(centre + direction * (last - box * 0.5)) }
            }
            // Words, a window edge or a hand can stand in for the rim on some rays: drop what does not fit and fit again.
            for attempt in 0..<4 {
                guard edge.count > 24, let fit = VeilPose.ellipse(through: edge) else { return best }
                best = fit
                if attempt == 3 { break }
                let miss = edge.map(fit.distance(of:)), limit = max(0.012, miss.sorted()[miss.count * 3 / 4] * 1.5)
                let kept = zip(edge, miss).filter { $0.1 <= limit }.map(\.0)
                if kept.count == edge.count || kept.count <= 24 { break }
                edge = kept
            }
            guard let found = best, found.scale > 20, found.scale < Double(max(width, height)) else { return nil }
            centre = found.centre
            size = found.scale
        }
        return best
    }

    /// The most promising rotations of the outline. Views from the front come first; one set of leanings per picture after that, so that no
    /// single picture takes long.
    private mutating func candidates(_ outline: VeilPose) -> [VeilPose] {
        let phase = search
        search = (search + 1) % 5
        var found: [(score: Double, pose: VeilPose)] = []
        func turnAll(_ pose: VeilPose, steps: Int) {
            for step in 0..<steps {
                let turned = pose.turned(Double(step) * 2 * .pi / Double(steps)), score = abs(coarse(turned))
                if score > 0.22 { found.append((score, turned)) }
                // A strong peak already lies within the refinement range.
                if score > 0.56 { break }
            }
        }
        if phase % 2 == 0 {
            let size = [0.994, 0.982, 1.008][phase / 2]
            turnAll(outline.stretched(size, size), steps: 180)
        } else {
            for step in 0..<2 {
                let angle = Double(phase / 2 + 2 * step) * .pi / 2
                turnAll(outline.leaned(SIMD2(cos(angle), sin(angle)) * 0.05), steps: 144)
            }
        }
        found.sort { $0.score > $1.score }
        return found.prefix(2).map(\.pose)
    }

    // MARK: Pattern

    /// Integer boxes for the rotation sweep. Refinement uses fractional edges.
    private func coarse(_ pose: VeilPose) -> Double {
        let size = pose.scale * VeilLayout.patch * 0.90
        guard size >= 1, size < Double(min(width, height)) / 2 else { return 0 }
        let half = Int(size.rounded()), row = width + 1, area = Double(4 * half * half)
        var sum: Float = 0, square: Float = 0, product: Float = 0, total: Float = 0, balance: Float = 0
        for chip in VeilLayout.sync {
            let p = pose.map(chip.position) + 0.5
            guard p.x >= Double(half), p.y >= Double(half), p.x < Double(width - half), p.y < Double(height - half) else { return 0 }
            let i = (Int(p.y) - half) * row + Int(p.x) - half, j = i + 2 * half * row
            @inline(__always) func light(_ table: [UInt32], _ dark: Double) -> Float {
                let v = table[j + 2 * half] &- table[j] &- table[i + 2 * half] &+ table[i]
                return Float(max(0, Double(v) / area - dark))
            }
            let r = light(red, darkRed), g = light(green, darkGreen), b = light(blue, darkBlue)
            let w = (r + g) / (r + g + 40)
            let v = r / max(1, r + g) - slope * VeilTint.blue(r, g, b)
            sum += w * v
            square += w * v * v
            balance += w * chip.sign
            product += w * chip.sign * v
            total += w
        }
        let variance = total * square - sum * sum
        return variance > 1e-6 ? Double((product - balance * sum / total) / variance.squareRoot()) : 0
    }

    /// Correlation (-1...1) of the picture with the synchronisation pattern or, when `symbol` is given, with that whole symbol.
    private func correlation(_ pose: VeilPose, symbol: [Float]? = nil) -> Double {
        let chips = symbol == nil ? VeilLayout.sync : VeilLayout.data
        guard let values = values(pose, chips) else { return 0 }
        var product: Float = 0, sum: Float = 0, square: Float = 0
        for (chip, value) in zip(chips, values) {
            product += chip.sign * (symbol?[chip.bit] ?? 1) * value
            sum += value
            square += value * value
        }
        let count = Float(chips.count), variance = square / count - (sum / count) * (sum / count)
        return variance > 1e-9 ? Double(product / (count * variance.squareRoot())) : 0
    }

    /// Nudges the pose in its eight degrees of freedom as long as the correlation grows.
    private func climb(_ start: VeilPose, rounds: Int, step first: Double = 1, symbol: [Float]? = nil) -> VeilPose {
        func value(_ pose: VeilPose) -> Double { symbol == nil ? abs(correlation(pose)) : correlation(pose, symbol: symbol) }
        var pose = start, score = value(pose), step = first
        for _ in 0..<rounds {
            var moved = false
            for axis in 0..<8 {
                for sign in [-1.0, 1] {
                    let e = sign * step, pixels = e * 0.012 * pose.scale
                    let next = switch axis {
                    case 0: pose.shifted(pixels, 0)
                    case 1: pose.shifted(0, pixels)
                    case 2: pose.turned(e * 0.016)
                    case 3: pose.stretched(1 + e * 0.014, 1 + e * 0.014)
                    case 4: pose.stretched(1 + e * 0.014, 1)
                    case 5: pose.sheared(e * 0.012)
                    case 6: pose.leaned(SIMD2(e * 0.012, 0))
                    default: pose.leaned(SIMD2(0, e * 0.012))
                    }
                    let reached = value(next)
                    if reached > score {
                        (pose, score) = (next, reached)
                        moved = true
                    }
                }
            }
            if !moved {
                step /= 2
                if step < 0.2 { break }
            }
        }
        return pose
    }

    /// - Parameters:
    ///   - fresh: a new find: evidence from elsewhere does not count.
    ///   - again: a second look at the same picture, which replaces the first.
    private mutating func decode(at pose: VeilPose, fresh: Bool = false, again: Bool = false) -> VeilFrame.Decoded? {
        let sync = correlation(pose)
        guard abs(sync) > (fresh ? 0.25 : 0.15) else { return nil }
        guard let values = values(pose, VeilLayout.data) else { return nil }
        var soft = [Float](repeating: 0, count: VeilLayout.dataBits)
        for (chip, value) in zip(VeilLayout.data, values) { soft[chip.bit] += chip.sign * value }

        if again { evidence = evidenceBefore } else { evidenceBefore = evidence }
        // The sync pattern turns over with every symbol: a new sign means a new symbol, and the old evidence is about the last one.
        if fresh || sync * polarity <= 0 {
            for bit in evidence.indices { evidence[bit] = 0 }
        }
        polarity = sync
        for bit in evidence.indices { evidence[bit] += soft[bit] * Float(abs(sync)) }
        return VeilFrame.decode(evidence) ?? (fresh ? nil : VeilFrame.decode(soft))
    }

    /// Once a symbol is known, its data chips tell where the globe is, not only the synchronisation ones.
    private mutating func keep(_ frame: VeilFrame.Decoded, _ pose: VeilPose) -> Reading {
        let exact = climb(pose, rounds: 1, step: 0.5, symbol: VeilFrame.encode(seed: frame.seed, block: frame.block))
        tracked = exact
        missed = 0
        return Reading(frame: frame, pose: exact)
    }
}
