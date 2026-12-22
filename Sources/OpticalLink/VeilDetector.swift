import Foundation

/// Finds an orb in a picture and measures the symbol hidden in it.
///
/// Nothing in the picture marks the code, so the order is: the outline of the globe gives place, size and tilt; turning the known
/// synchronisation pattern until it correlates gives the rotation; adding up the chips of each bit gives 144 soft values. After that the
/// orb is followed from picture to picture. A find counts as real only once its pattern keeps the beat of the symbols and names them in
/// the right order, which chance does not do.
struct VeilDetector: Sendable {
    struct Reading: Sendable {
        let look: VeilLook
        let pose: VeilPose
        /// False while the find may still be chance.
        let confirmed: Bool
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
    /// Movement since the picture before, in pixels per second.
    private var speed = SIMD2<Double>.zero
    /// Outline and pose in the last picture with a clear signal, and the light that counted as globe there.
    private var anchor: (outline: VeilPose, pose: VeilPose)?
    private var rim = 55.0
    private var missed = 0
    private var search = 0
    /// How well the pattern fitted at each rotation in the last pictures without a find.
    private var sweeps: [(time: Double, scores: [Double])] = []
    /// What the orb being followed showed lately.
    private var trail: [VeilLook] = []
    private var confirmed = false
    /// Set when a find turned out to be chance: what was read since this time means nothing.
    private(set) var retracted: Double?
    /// A valid outline gets one bounded sweep per picture. Give legacy codes
    /// a chance after a sweep cycle, or immediately when there is no outline.
    private(set) var searchingGlobe = false

    mutating func reset() {
        tracked = nil
        anchor = nil
        speed = .zero
        missed = 0
        search = 0
        sweeps = []
        trail = []
        confirmed = false
        retracted = nil
        searchingGlobe = false
    }

    /// Reads one picture taken at `time` (seconds, any origin). `centre` and `radius` say roughly where a globe would be: anywhere inside it
    /// is close enough.
    mutating func read(_ image: HaloImage, centre: SIMD2<Double>, radius: Double, time: Double) -> Reading? {
        searchingGlobe = false
        retracted = nil
        guard image.width * image.height <= Self.maxPixels, centre.x.isFinite, centre.y.isFinite, radius.isFinite, radius > 8, time.isFinite
        else { return nil }
        load(image)
        if let pose = tracked, let last = trail.last, time > last.time, time - last.time < 0.5 {
            searchingGlobe = true
            measureDark(centre: pose.centre, radius: pose.scale)
            return follow(pose, after: time - last.time, at: time)
        }
        if tracked != nil { lose() }
        measureDark(centre: centre, radius: radius)
        let level = level(centre, radius)
        guard let outline = outline(from: centre, radius: radius, level: level) else { return nil }
        searchingGlobe = true
        measureDark(centre: outline.centre, radius: outline.scale)
        var best: (score: Double, pose: VeilPose, look: VeilLook)?
        for candidate in candidates(outline, time: time) {
            let pose = climb(candidate, rounds: 4)
            guard let look = look(at: pose, time: time), abs(look.sync) > 0.2 else { continue }
            let mark = Self.markScore(look), score = mark + Double(abs(look.sync))
            if mark > 0.66, score > best?.score ?? 0 { best = (score, pose, look) }
        }
        guard let best else {
            searchingGlobe = search != 0
            return nil
        }
        tracked = best.pose
        anchor = (outline, best.pose)
        rim = level
        trail = [best.look]
        return Reading(look: best.look, pose: best.pose, confirmed: false)
    }

    /// Finds the orb again near where it was, and decides whether it still is one.
    private mutating func follow(_ pose: VeilPose, after gap: Double, at time: Double) -> Reading? {
        // A hand that moves keeps moving for a moment.
        let ahead = pose.shifted(speed.x * gap, speed.y * gap)
        var start = abs(correlation(ahead)) > abs(correlation(pose)) ? ahead : pose
        // The outline does not depend on the hidden signal: it still shows the way when the signal is weak or between two symbols.
        let edge = outline(from: pose.centre, radius: pose.scale, level: rim)
        if let edge, let before = anchor {
            let moved = edge.centre - before.outline.centre, grown = edge.scale / before.outline.scale
            if (moved * moved).sum().squareRoot() < 0.4 * pose.scale, abs(grown - 1) < 0.1 {
                let led = before.pose.shifted(moved.x, moved.y).stretched(grown, grown)
                if abs(correlation(led)) > abs(correlation(start)) - 0.08 { start = led }
            }
        }
        guard var look = look(at: start, time: time) else {
            missed += 1
            if missed >= 8 { lose() }
            return nil
        }
        var next = start
        if let last = trail.last, last.sync * look.sync > 0, Self.likeness(last, look) > 0.4 {
            // Still the same symbol. All of its chips tell where the globe is, not only those of the pattern, and noise cannot pull so many.
            let both = VeilLook(time: time, sync: look.sync, bits: zip(last.bits, look.bits).map { $0 + $1 })
            next = climb(start, rounds: 1, step: 0.4, expecting: both)
        } else {
            next = climb(start, rounds: 2, step: 0.5)
            if let found = self.look(at: next, time: time), abs(found.sync) > 0.3 { next = climb(next, rounds: 1, step: 0.4, expecting: found) }
        }
        if let sharper = self.look(at: next, time: time) { look = sharper }
        if abs(look.sync) > 0.2 {
            let moved = (next.centre - pose.centre) / gap
            speed = (speed + moved) / 2
            tracked = next
            missed = 0
            if let edge { anchor = (edge, next) }
        } else {
            // Between two symbols there is nothing to hold on to: keep going the same way.
            tracked = start
            missed += 1
        }
        trail.append(look)
        if trail.count > 40 { trail.removeFirst() }
        let evidence = VeilReceiver.Evidence(trail[...]), age = time - trail[0].time
        if let evidence, evidence.rhythm > 0.6, evidence.certainty > 4, age > 0.1 { confirmed = true }
        // What is not an orb must not keep the search waiting; what was one may be hard to see for a moment.
        let rhythm = evidence?.rhythm ?? 0, certainty = evidence?.certainty ?? 0
        let doubtful = confirmed ? age > 0.3 && trail.count >= 6 && (rhythm < 0.5 || certainty < 3)
            : trail.count >= 4 && (certainty < 2.9 || age > 0.16 && rhythm < 0.6 || age > 0.5)
        if missed >= 12 || doubtful {
            if !confirmed { retracted = trail[0].time }
            lose()
            return nil
        }
        return Reading(look: look, pose: next, confirmed: confirmed)
    }

    /// -1...1: how alike the bits of two looks are.
    private static func likeness(_ a: VeilLook, _ b: VeilLook) -> Float {
        var product: Float = 0, first: Float = 0, second: Float = 0
        for (x, y) in zip(a.bits, b.bits) {
            product += x * y
            first += x * x
            second += y * y
        }
        return first > 0 && second > 0 ? product / (first * second).squareRoot() : 0
    }

    private mutating func lose() {
        tracked = nil
        anchor = nil
        speed = .zero
        missed = 0
        trail = []
        confirmed = false
    }

    /// 0...1: how much the mark in a look resembles the likeliest one its synchronisation sign allows.
    private static func markScore(_ look: VeilLook) -> Double {
        let bits = look.bits.prefix(VeilFrame.indexBits), energy = bits.reduce(Float(0)) { $0 + $1 * $1 }
        guard energy > 0 else { return 0 }
        let best = stride(from: look.sync > 0 ? 0 : 1, to: VeilFrame.symbolCount, by: 2).map { symbol in
            zip(VeilFrame.marks[symbol], bits).reduce(Float(0)) { $0 + $1.0 * $1.1 }
        }.max() ?? 0
        return Double(best / (energy * Float(VeilFrame.indexBits)).squareRoot())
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
            guard let seen = light(centre + chip.position * radius, reach),
                  let near = light(centre + chip.surroundings * radius, radius * VeilLayout.around) else { continue }
            let sum = seen.x + seen.y, colour = VeilMeasure.colour(seen, near)
            if sum > 15 { tint.add(colour.blue, colour.red, sum / (sum + 50)) }
        }
        slope = tint.slope
    }

    /// Light around a point in all three channels, the dark taken off.
    @inline(__always)
    private func light(_ point: SIMD2<Double>, _ reach: Double) -> SIMD3<Float>? {
        guard let r = mean(red, point, reach), let g = mean(green, point, reach), let b = mean(blue, point, reach) else { return nil }
        return SIMD3(Float(max(0, r - darkRed)), Float(max(0, g - darkGreen)), Float(max(0, b - darkBlue)))
    }

    /// Weighted, centred and limited redness of `chips` (`VeilMeasure`). Nil unless all of them are in the picture.
    private func values(_ pose: VeilPose, _ chips: [VeilLayout.Chip]) -> [Float]? {
        let reach = VeilLayout.patch * 0.90 * pose.scale, wide = VeilLayout.around * pose.scale
        var weights = [Float](), shares = [Float]()
        weights.reserveCapacity(chips.count)
        shares.reserveCapacity(chips.count)
        var total: Float = 0
        for chip in chips {
            guard let seen = light(pose.map(chip.position), reach), let near = light(pose.map(chip.surroundings), wide) else { return nil }
            let sum = seen.x + seen.y, colour = VeilMeasure.colour(seen, near)
            weights.append(sum)
            shares.append(colour.red - slope * colour.blue)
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

    /// Light that counts as part of the globe. Next to a bright one a finger or a reflection is dark, and must not be taken for it; so the
    /// limit follows the middle of the globe, by turns more and less, because its rim is not equally bright everywhere.
    private func level(_ centre: SIMD2<Double>, _ radius: Double) -> Double {
        let seen = (0..<48).compactMap { index -> Double? in
            let angle = Double(index) * 2.4, away = radius * 0.6 * (Double(index) / 48).squareRoot()
            return glow(centre + SIMD2(cos(angle), sin(angle)) * away, max(1.5, radius * 0.04))
        }.sorted()
        guard !seen.isEmpty else { return 55 }
        return max(55, seen[seen.count / 2] * [0.45, 0.2, 0.7][search % 3])
    }

    /// The circle most rays agree on, from `start` somewhere inside the globe.
    ///
    /// Along a ray there are several places where light ends: ridges inside the globe, its rim, words under it, the edge of a window. No
    /// single one can be trusted, but only the rim lies on one circle for nearly all rays. So three places at a time are taken for a
    /// circle, and the circle that most rays pass with an end of light wins.
    private func roughCircle(from start: SIMD2<Double>, radius: Double, level: Double) -> (centre: SIMD2<Double>, radius: Double)? {
        let box = max(1.5, radius * 0.02), step = max(1, radius * 0.015), rays = 60
        var ends: [[SIMD2<Double>]] = []
        for ray in 0..<rays {
            let angle = Double(ray) * 2 * .pi / Double(rays), direction = SIMD2(cos(angle), sin(angle))
            var distance = radius * 0.2, dark = 0.0, last = 0.0
            var found: [SIMD2<Double>] = []
            while distance < radius * 1.7, let light = glow(start + direction * distance, box) {
                if light > level {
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
            // Light that goes on to the end of the ray, or of the picture, has not ended.
            ends.append(Array(found.suffix(6)))
        }
        var random = SplitMix64(seed: 0x5249_4D)
        var best: (centre: SIMD2<Double>, radius: Double)?, votes = Double(rays) * 0.25
        for _ in 0..<400 {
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
                // A tilted globe is an ellipse: near misses count too, only much less, or a circle drawn halfway to a glare would win.
                if near < 0.10 { score += near < 0.02 ? 1 : 0.6 - near * 6 }
            }
            if score > votes { (best, votes) = ((centre, size), score) }
        }
        return best
    }

    /// The outline of the globe: the ellipse through the places where its rim ends, found around `roughCircle` and fitted three times.
    private func outline(from start: SIMD2<Double>, radius: Double, level: Double) -> VeilPose? {
        guard let rough = roughCircle(from: start, radius: radius, level: level) else { return nil }
        var centre = rough.centre, size = rough.radius
        var best: VeilPose?
        for _ in 0..<3 {
            var edge: [SIMD2<Double>] = []
            let box = max(1.5, size * 0.018), step = max(1, size * 0.012)
            for ray in 0..<72 {
                let angle = Double(ray) * .pi / 36, direction = SIMD2(cos(angle), sin(angle))
                var distance = size * 0.8, dark = 0.0, last = 0.0
                while distance < size * 1.22, let light = glow(centre + direction * distance, box) {
                    if light > level {
                        last = distance
                        dark = 0
                    } else {
                        dark += step
                        if dark > size * 0.11, last > 0 { break }
                    }
                    distance += step
                }
                if last > 0, dark > size * 0.05 { edge.append(centre + direction * (last - box * 0.5)) }
            }
            // Words, a window edge, a glare or a hand can stand in for the rim on many rays. No average of them helps, so again the ellipse
            // through five of the places that most of the others agree with wins, and only those are fitted.
            guard edge.count > 24, let fit = Self.agreed(edge) else { return best }
            best = fit
            guard let found = best, found.scale > 20, found.scale < Double(max(width, height)) else { return nil }
            centre = found.centre
            size = found.scale
        }
        return best
    }

    /// The ellipse that most of `points` lie on.
    private static func agreed(_ points: [SIMD2<Double>]) -> VeilPose? {
        var random = SplitMix64(seed: 0x4F56_414C), best: VeilPose?, most = 0.0
        for attempt in 0..<160 {
            // The first try takes them all: most pictures have nothing in the way.
            let chosen = attempt == 0 ? points : (0..<5).map { part in
                points[(attempt * 7 + part * points.count / 5 + Int(random.next() % UInt64(points.count / 5))) % points.count]
            }
            guard let fit = VeilPose.ellipse(through: chosen), HaloPose(fit).anisotropy < 1.7 else { continue }
            let score = points.reduce(0.0) { $0 + max(0, 1 - fit.distance(of: $1) / 0.03) }
            if score > most { (best, most) = (fit, score) }
        }
        for _ in 0..<2 {
            guard let fit = best else { return nil }
            let close = points.filter { fit.distance(of: $0) < 0.025 }
            guard close.count > 16, let finer = VeilPose.ellipse(through: close) else { break }
            best = finer
        }
        return best
    }

    /// The most promising rotations of the outline. Views from the front come first; one set of leanings per picture after that, so that no
    /// single picture takes long.
    private mutating func candidates(_ outline: VeilPose, time: Double) -> [VeilPose] {
        let phase = search
        search = (search + 1) % 5
        // The same sweep in every picture, kept: at the right rotation the pattern comes and goes with the symbols. Stripes and stains stay.
        let base = outline.stretched(0.985, 0.985), steps = 180
        let poses = (0..<steps).map { base.turned(Double($0) * 2 * .pi / Double(steps)) }, scores = poses.map(coarse)
        sweeps.removeAll { time - $0.time > 0.7 }
        sweeps.append((time, scores))
        var found: [(score: Double, pose: VeilPose)] = zip(scores, poses).compactMap { abs($0) > 0.22 ? (abs($0), $1) : nil }
        if sweeps.count >= 6, time - sweeps[0].time > 0.25 {
            for step in 0..<steps {
                guard let beat = Beat(sweeps.map { ($0.time - sweeps[0].time, $0.scores[step]) }), beat.strength > 0.5 else { continue }
                // A wave in many pictures says more than one picture can.
                found.append((beat.amplitude * beat.strength * 2, poses[step]))
            }
        }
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
        // Neighbouring rotations climb to the same place: one of them is enough.
        var chosen: [VeilPose] = []
        for (_, pose) in found where chosen.count < 5 {
            let angle = atan2(pose.c, pose.a)
            if chosen.allSatisfy({ abs(remainder(angle - atan2($0.c, $0.a), 2 * .pi)) > 0.12 }) { chosen.append(pose) }
        }
        return chosen
    }

    // MARK: Pattern

    /// Integer boxes for the rotation sweep. Refinement uses fractional edges.
    private func coarse(_ pose: VeilPose) -> Double {
        let size = pose.scale * VeilLayout.patch * 0.90
        guard size >= 1, size < Double(min(width, height)) / 2 else { return 0 }
        let half = Int(size.rounded()), wide = Int((pose.scale * VeilLayout.around).rounded()), row = width + 1
        var sum: Float = 0, square: Float = 0, product: Float = 0, total: Float = 0, balance: Float = 0
        @inline(__always) func light(_ place: SIMD2<Double>, _ half: Int) -> SIMD3<Float>? {
            let p = pose.map(place) + 0.5
            guard p.x >= Double(half), p.y >= Double(half), p.x < Double(width - half), p.y < Double(height - half) else { return nil }
            let i = (Int(p.y) - half) * row + Int(p.x) - half, j = i + 2 * half * row, area = Double(4 * half * half)
            @inline(__always) func value(_ table: [UInt32], _ dark: Double) -> Float {
                let v = table[j + 2 * half] &- table[j] &- table[i + 2 * half] &+ table[i]
                return Float(max(0, Double(v) / area - dark))
            }
            return SIMD3(value(red, darkRed), value(green, darkGreen), value(blue, darkBlue))
        }
        for chip in VeilLayout.sync {
            guard let seen = light(chip.position, half), let near = light(chip.surroundings, wide) else { return 0 }
            let colour = VeilMeasure.colour(seen, near), w = (seen.x + seen.y) / (seen.x + seen.y + 40), v = colour.red - slope * colour.blue
            sum += w * v
            square += w * v * v
            balance += w * chip.sign
            product += w * chip.sign * v
            total += w
        }
        let variance = total * square - sum * sum
        return variance > 1e-6 ? Double((product - balance * sum / total) / variance.squareRoot()) : 0
    }

    /// Correlation (-1...1) of the picture with the synchronisation pattern or, when a look is given, with all of the symbol it shows.
    private func correlation(_ pose: VeilPose, expecting look: VeilLook? = nil) -> Double {
        let chips = look == nil ? VeilLayout.sync : VeilLayout.chips
        guard let values = values(pose, chips) else { return 0 }
        var product: Float = 0, sum: Float = 0, square: Float = 0
        for (chip, value) in zip(chips, values) {
            let expected = look.map { chip.bit < 0 ? ($0.sync > 0 ? 1 : -1) : ($0.bits[chip.bit] > 0 ? 1 : -1) } ?? Float(1)
            product += chip.sign * expected * value
            sum += value
            square += value * value
        }
        let count = Float(chips.count), variance = square / count - (sum / count) * (sum / count)
        return variance > 1e-9 ? Double(product / (count * variance.squareRoot())) : 0
    }

    /// Nudges the pose in its eight degrees of freedom as long as the correlation grows.
    private func climb(_ start: VeilPose, rounds: Int, step first: Double = 1, expecting look: VeilLook? = nil) -> VeilPose {
        func value(_ pose: VeilPose) -> Double { look == nil ? abs(correlation(pose)) : correlation(pose, expecting: look) }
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

    /// The soft values at `pose`. Nil when part of the globe is outside the picture.
    private func look(at pose: VeilPose, time: Double) -> VeilLook? {
        guard let values = values(pose, VeilLayout.data) else { return nil }
        var bits = [Float](repeating: 0, count: VeilLayout.dataBits)
        for (chip, value) in zip(VeilLayout.data, values) { bits[chip.bit] += chip.sign * value }
        return VeilLook(time: time, sync: Float(correlation(pose)), bits: bits)
    }
}
