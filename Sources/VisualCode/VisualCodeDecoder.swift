import Foundation

/// Reads one frame of a visual code from a camera picture.
///
/// Steps: make a black-and-white copy with a local threshold, find the three finder patterns by their 1 : 1 : 3 : 1 : 1 stripes, work out
/// which is which from their geometry (so the code may be turned any way), find the alignment pattern near where the corner is
/// expected, fit a perspective transform from the four, then read every cell's brightness against a threshold taken from the finders'
/// own bright and dark stripes. The checksum of the frame has the last word: anything that does not pass is `nil`.
///
/// Nothing here trusts the picture: sizes are bounded, every index is checked, and any step that fails gives `nil`.
public enum VisualCodeDecoder {
    public static func decode(_ image: LumaImage) -> VisualCodeFrame? {
        guard let geometry = locate(image) else { return nil }
        return read(image, geometry: geometry)
    }

    // MARK: Locating

    struct Candidate {
        var x: Double
        var y: Double
        var module: Double
        var votes: Int
    }

    /// Where the code is: the transform from cell coordinates to picture coordinates, and the module size.
    struct Geometry {
        var transform: [Double]  // 8 numbers of a homography, the ninth being 1
        var module: Double
    }

    static func locate(_ image: LumaImage) -> Geometry? {
        let width = image.width, height = image.height
        let bright = binarize(image)
        let finders = merge(scan(bright, width: width, height: height, weights: [1, 1, 3, 1, 1], region: (0, 0, width, height), step: 2))
        guard finders.count >= 3, let chosen = chooseCorners(finders) else { return nil }
        // A stripe measured along a row is longer than a cell when the code is turned, so the cell size comes from the distances.
        let provisionalCell = hypot(chosen.1.x - chosen.0.x, chosen.1.y - chosen.0.y) / (Double(VisualCodeLayout.size) - 2 * VisualCodeLayout.finderCentre)
        guard provisionalCell >= 1.5 else { return nil }
        let topLeft = centred(chosen.0, in: bright, width: width, height: height, reach: 1.9 * provisionalCell)
        let topRight = centred(chosen.1, in: bright, width: width, height: height, reach: 1.9 * provisionalCell)
        let bottomLeft = centred(chosen.2, in: bright, width: width, height: height, reach: 1.9 * provisionalCell)

        let finderCentre = VisualCodeLayout.finderCentre
        let far = Double(VisualCodeLayout.size) - finderCentre
        let span = far - finderCentre
        let alignmentCell = VisualCodeLayout.alignmentCentre
        let ratio = (alignmentCell - finderCentre) / span
        // Where the alignment pattern should be if the code were a parallelogram.
        var alignment = (
            x: topLeft.x + ratio * (topRight.x - topLeft.x) + ratio * (bottomLeft.x - topLeft.x),
            y: topLeft.y + ratio * (topRight.y - topLeft.y) + ratio * (bottomLeft.y - topLeft.y)
        )
        let module = provisionalCell
        let radius = max(4, 3.5 * module)
        let region = (
            max(0, Int(alignment.x - radius)), max(0, Int(alignment.y - radius)),
            min(width, Int(alignment.x + radius) + 1), min(height, Int(alignment.y + radius) + 1)
        )
        if region.2 > region.0, region.3 > region.1 {
            let found = merge(scan(bright, width: width, height: height, weights: [1, 1, 1, 1, 1], region: region, step: 1))
            let near = found
                .filter { $0.module > module * 0.5 && $0.module < module * 1.8 }
                .min { hypot($0.x - alignment.x, $0.y - alignment.y) < hypot($1.x - alignment.x, $1.y - alignment.y) }
            if let near, hypot(near.x - alignment.x, near.y - alignment.y) <= radius {
                let exact = centred(near, in: bright, width: width, height: height, reach: 1.0 * module)
                alignment = (exact.x, exact.y)
            }
        }
        let source: [(Double, Double)] = [(finderCentre, finderCentre), (far, finderCentre), (finderCentre, far), (alignmentCell, alignmentCell)]
        let target: [(Double, Double)] = [(topLeft.x, topLeft.y), (topRight.x, topRight.y), (bottomLeft.x, bottomLeft.y), alignment]
        guard let transform = homography(from: source, to: target) else { return nil }
        return Geometry(transform: transform, module: hypot(topRight.x - topLeft.x, topRight.y - topLeft.y) / span)
    }

    /// Moves a candidate to the centre of mass of the bright pixels around it (within `reach` pixels): the row and column scans find a
    /// centre to the pixel, which is too coarse to sample a dot reliably when the code is turned.
    static func centred(_ candidate: Candidate, in bin: [UInt8], width: Int, height: Int, reach: Double) -> Candidate {
        var result = candidate
        for _ in 0..<3 {
            var sumX = 0.0, sumY = 0.0, count = 0.0
            let x0 = max(0, Int(result.x - reach)), x1 = min(width - 1, Int(result.x + reach))
            let y0 = max(0, Int(result.y - reach)), y1 = min(height - 1, Int(result.y + reach))
            guard x0 <= x1, y0 <= y1 else { return result }
            for y in y0...y1 {
                for x in x0...x1 where bin[y * width + x] == 1 {
                    let dx = Double(x) + 0.5 - result.x, dy = Double(y) + 0.5 - result.y
                    if dx * dx + dy * dy <= reach * reach { sumX += Double(x) + 0.5; sumY += Double(y) + 0.5; count += 1 }
                }
            }
            guard count > 0 else { return result }
            result.x = sumX / count
            result.y = sumY / count
        }
        return result
    }

    /// A copy of the picture where 1 means brighter than the average of its surroundings.
    static func binarize(_ image: LumaImage) -> [UInt8] {
        let width = image.width, height = image.height
        var integral = [Int32](repeating: 0, count: (width + 1) * (height + 1))
        for y in 0..<height {
            var row: Int32 = 0
            for x in 0..<width {
                row += Int32(image.pixels[y * width + x])
                integral[(y + 1) * (width + 1) + x + 1] = integral[y * (width + 1) + x + 1] + row
            }
        }
        let half = max(6, min(width, height) / 20)
        var result = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            let y0 = max(0, y - half), y1 = min(height, y + half + 1)
            for x in 0..<width {
                let x0 = max(0, x - half), x1 = min(width, x + half + 1)
                let sum = integral[y1 * (width + 1) + x1] - integral[y0 * (width + 1) + x1] - integral[y1 * (width + 1) + x0] + integral[y0 * (width + 1) + x0]
                let area = Int32((x1 - x0) * (y1 - y0))
                // Brighter than the local average by a margin: a flat area is dark, so noise on a plain plate is not a pattern.
                result[y * width + x] = Int32(image.pixels[y * width + x]) * area > sum + 6 * area ? 1 : 0
            }
        }
        return result
    }

    /// Finds `bright, dark, bright, dark, bright` stripes in the ratio `weights`, in rows of `region`, then checks them downwards and sideways.
    static func scan(
        _ bin: [UInt8], width: Int, height: Int, weights: [Double], region: (Int, Int, Int, Int), step: Int
    ) -> [Candidate] {
        let total = weights.reduce(0, +)
        var found: [Candidate] = []
        var y = region.1
        while y < region.3 {
            var runs: [(color: UInt8, start: Int, length: Int)] = []
            var x = region.0
            while x < region.2 {
                let color = bin[y * width + x]
                let start = x
                while x < region.2, bin[y * width + x] == color { x += 1 }
                runs.append((color, start, x - start))
            }
            if runs.count >= 5 {
                for i in 0...(runs.count - 5) where runs[i].color == 1 {
                    let lengths = (0..<5).map { Double(runs[i + $0].length) }
                    guard let module = module(of: lengths, weights: weights, total: total) else { continue }
                    let centreX = Double(runs[i + 2].start) + lengths[2] / 2
                    guard let vertical = refine(bin, width: width, height: height, x: Int(centreX), y: y, weights: weights, vertical: true, hint: module),
                          let horizontal = refine(
                            bin, width: width, height: height, x: Int(centreX), y: Int(vertical.centre), weights: weights, vertical: false, hint: module)
                    else { continue }
                    found.append(Candidate(x: horizontal.centre, y: vertical.centre, module: (vertical.module + horizontal.module) / 2, votes: 1))
                }
            }
            y += step
        }
        return found
    }

    /// The module size when five run lengths fit `weights`, else `nil`.
    static func module(of lengths: [Double], weights: [Double], total: Double) -> Double? {
        let module = lengths.reduce(0, +) / total
        guard module >= 1.5 else { return nil }
        for (length, weight) in zip(lengths, weights) {
            let tolerance = weight == 1 ? 0.6 * module : 1.1 * module
            if abs(length - weight * module) > tolerance { return nil }
        }
        return module
    }

    /// Walks through a candidate's centre along a column or a row and checks that the stripes there fit too.
    static func refine(
        _ bin: [UInt8], width: Int, height: Int, x: Int, y: Int, weights: [Double], vertical: Bool, hint: Double
    ) -> (centre: Double, module: Double)? {
        guard x >= 0, x < width, y >= 0, y < height, bin[y * width + x] == 1 else { return nil }
        let limit = Int(hint * 8) + 2
        let (dx, dy) = vertical ? (0, 1) : (1, 0)
        func run(_ sx: Int, _ sy: Int, _ stepX: Int, _ stepY: Int, color: UInt8) -> (length: Int, endX: Int, endY: Int) {
            var cx = sx, cy = sy, length = 0
            while length < limit, cx >= 0, cx < width, cy >= 0, cy < height, bin[cy * width + cx] == color {
                cx += stepX
                cy += stepY
                length += 1
            }
            return (length, cx, cy)
        }
        let up = run(x, y, -dx, -dy, color: 1)
        let down = run(x + dx, y + dy, dx, dy, color: 1)
        let centreRun = up.length + down.length
        let darkBefore = run(up.endX, up.endY, -dx, -dy, color: 0)
        let brightBefore = run(darkBefore.endX, darkBefore.endY, -dx, -dy, color: 1)
        let darkAfter = run(down.endX, down.endY, dx, dy, color: 0)
        let brightAfter = run(darkAfter.endX, darkAfter.endY, dx, dy, color: 1)
        let lengths = [brightBefore.length, darkBefore.length, centreRun, darkAfter.length, brightAfter.length].map(Double.init)
        let total = weights.reduce(0, +)
        guard let module = module(of: lengths, weights: weights, total: total) else { return nil }
        let startOfCentre = (vertical ? y : x) - up.length + 1
        return (Double(startOfCentre) + Double(centreRun) / 2, module)
    }

    /// Candidates found on several rows are one pattern: average them, and count how many rows saw it.
    static func merge(_ candidates: [Candidate]) -> [Candidate] {
        var groups: [Candidate] = []
        for candidate in candidates {
            if let index = groups.firstIndex(where: { hypot($0.x - candidate.x, $0.y - candidate.y) < max(3, $0.module * 2.5) }) {
                var group = groups[index]
                let votes = Double(group.votes)
                group.x = (group.x * votes + candidate.x) / (votes + 1)
                group.y = (group.y * votes + candidate.y) / (votes + 1)
                group.module = (group.module * votes + candidate.module) / (votes + 1)
                group.votes += 1
                groups[index] = group
            } else {
                groups.append(candidate)
            }
        }
        return groups.filter { $0.votes >= 2 }.sorted { $0.votes > $1.votes }.prefix(10).map { $0 }
    }

    /// Of the candidates, the three that make the corners of a square, as (top left, top right, bottom left).
    static func chooseCorners(_ candidates: [Candidate]) -> (Candidate, Candidate, Candidate)? {
        var best: (score: Double, corners: (Candidate, Candidate, Candidate))?
        for a in 0..<candidates.count {
            for b in (a + 1)..<candidates.count {
                for c in (b + 1)..<candidates.count {
                    let trio = [candidates[a], candidates[b], candidates[c]]
                    guard let corners = orient(trio) else { continue }
                    let score = Double(trio.map(\.votes).reduce(0, +))
                    if best == nil || score > best!.score { best = (score, corners) }
                }
            }
        }
        return best?.corners
    }

    /// Puts three finders in order if they form a right-angled corner with two sides of about the same length.
    static func orient(_ trio: [Candidate]) -> (Candidate, Candidate, Candidate)? {
        let modules = trio.map(\.module)
        guard let smallest = modules.min(), let largest = modules.max(), largest <= smallest * 1.7 else { return nil }
        func distance(_ p: Candidate, _ q: Candidate) -> Double { hypot(p.x - q.x, p.y - q.y) }
        // The corner is the one opposite the longest side.
        let sides = [distance(trio[1], trio[2]), distance(trio[0], trio[2]), distance(trio[0], trio[1])]
        guard let longest = sides.indices.max(by: { sides[$0] < sides[$1] }) else { return nil }
        let corner = trio[longest]
        let others = trio.indices.filter { $0 != longest }.map { trio[$0] }
        let u = (x: others[0].x - corner.x, y: others[0].y - corner.y)
        let v = (x: others[1].x - corner.x, y: others[1].y - corner.y)
        let lu = hypot(u.x, u.y), lv = hypot(v.x, v.y)
        guard lu > 0, lv > 0, abs(lu - lv) / max(lu, lv) < 0.35 else { return nil }
        guard abs(u.x * v.x + u.y * v.y) / (lu * lv) < 0.45 else { return nil }  // within about 27° of a right angle
        // Top right comes clockwise after top left when y points down.
        return u.x * v.y - u.y * v.x > 0 ? (corner, others[0], others[1]) : (corner, others[1], others[0])
    }

    // MARK: Transform

    /// The homography taking `source` points to `target` points (four of each), or `nil` when they are degenerate.
    static func homography(from source: [(Double, Double)], to target: [(Double, Double)]) -> [Double]? {
        guard source.count == 4, target.count == 4 else { return nil }
        var matrix = [[Double]](repeating: [Double](repeating: 0, count: 9), count: 8)
        for i in 0..<4 {
            let (u, v) = source[i], (x, y) = target[i]
            matrix[2 * i] = [u, v, 1, 0, 0, 0, -u * x, -v * x, x]
            matrix[2 * i + 1] = [0, 0, 0, u, v, 1, -u * y, -v * y, y]
        }
        for column in 0..<8 {
            guard let pivot = (column..<8).max(by: { abs(matrix[$0][column]) < abs(matrix[$1][column]) }), abs(matrix[pivot][column]) > 1e-9 else {
                return nil
            }
            matrix.swapAt(column, pivot)
            for row in 0..<8 where row != column {
                let factor = matrix[row][column] / matrix[column][column]
                if factor == 0 { continue }
                for k in column..<9 { matrix[row][k] -= factor * matrix[column][k] }
            }
        }
        let solution = (0..<8).map { matrix[$0][8] / matrix[$0][$0] }
        return solution.allSatisfy(\.isFinite) ? solution : nil
    }

    static func map(_ h: [Double], _ u: Double, _ v: Double) -> (x: Double, y: Double)? {
        let w = h[6] * u + h[7] * v + 1
        guard abs(w) > 1e-9 else { return nil }
        return ((h[0] * u + h[1] * v + h[2]) / w, (h[3] * u + h[4] * v + h[5]) / w)
    }

    // MARK: Reading

    static func read(_ image: LumaImage, geometry: Geometry) -> VisualCodeFrame? {
        let h = geometry.transform
        let offsets: [(Double, Double)] = [(0, 0), (-0.12, 0), (0.12, 0), (0, -0.12), (0, 0.12)]
        /// Brightness at the centre of a cell (cell coordinates are continuous, `row + 0.5` is the middle).
        func sample(row: Int, column: Int) -> Double? {
            var sum = 0.0
            for (du, dv) in offsets {
                guard let p = map(h, Double(column) + 0.5 + du, Double(row) + 0.5 + dv) else { return nil }
                // Check as numbers first: converting an infinite, NaN or huge value to Int traps, and a transform fitted to a hostile
                // picture can produce any of them.
                guard p.x.isFinite, p.y.isFinite, p.x >= -0.5, p.y >= -0.5, p.x < Double(image.width) - 0.5, p.y < Double(image.height) - 0.5
                else { return nil }
                let x = Int(p.x.rounded()), y = Int(p.y.rounded())
                // Rounding can move a value that passed the check to the pixel just outside (-0.5 rounds to -1): check the integers too.
                guard x >= 0, x < image.width, y >= 0, y < image.height else { return nil }
                sum += Double(image.value(x: x, y: y))
            }
            return sum / Double(offsets.count)
        }

        // The finders' own stripes tell what bright and dark look like here, near each corner.
        let brightCells = [(0, 3), (6, 3), (3, 0), (3, 6), (3, 3)]
        let darkCells = [(1, 3), (5, 3), (3, 1), (3, 5)]
        var levels: [Double] = []
        for origin in VisualCodeLayout.finderOrigins {
            var bright = 0.0, dark = 0.0
            for (r, c) in brightCells { guard let value = sample(row: origin.row + r, column: origin.column + c) else { return nil }; bright += value }
            for (r, c) in darkCells { guard let value = sample(row: origin.row + r, column: origin.column + c) else { return nil }; dark += value }
            bright /= Double(brightCells.count)
            dark /= Double(darkCells.count)
            guard bright - dark >= 24 else { return nil }
            levels.append((bright + dark) / 2)
        }
        let size = Double(VisualCodeLayout.size)
        let span = size - 2 * VisualCodeLayout.finderCentre
        func threshold(row: Int, column: Int) -> Double {
            let fx = (Double(column) + 0.5 - VisualCodeLayout.finderCentre) / span
            let fy = (Double(row) + 0.5 - VisualCodeLayout.finderCentre) / span
            return levels[0] + fx * (levels[1] - levels[0]) + fy * (levels[2] - levels[0])
        }

        var matrix = VisualCodeMatrix()
        var wrong = 0, checked = 0
        for row in 0..<VisualCodeLayout.size {
            for column in 0..<VisualCodeLayout.size {
                guard let value = sample(row: row, column: column) else { return nil }
                let bit: UInt8 = value > threshold(row: row, column: column) ? 1 : 0
                matrix[row, column] = bit
                if let expected = expectedValue(row: row, column: column) {
                    checked += 1
                    if bit != expected { wrong += 1 }
                }
            }
        }
        // The fixed patterns must read back as they are drawn: if many cells differ, this is not the code.
        guard checked > 0, Double(wrong) / Double(checked) <= 0.12 else { return nil }
        return VisualCodeEncoder.parse(matrix)
    }

    /// What a finder or alignment cell must show, or `nil` for a data cell or a separator.
    static func expectedValue(row: Int, column: Int) -> UInt8? {
        for origin in VisualCodeLayout.finderOrigins {
            let r = row - origin.row, c = column - origin.column
            if r >= 0, r < VisualCodeLayout.finderSize, c >= 0, c < VisualCodeLayout.finderSize { return VisualCodeLayout.finderValue(row: r, column: c) }
        }
        let r = row - VisualCodeLayout.alignmentOrigin, c = column - VisualCodeLayout.alignmentOrigin
        if r >= 0, r < VisualCodeLayout.alignmentSize, c >= 0, c < VisualCodeLayout.alignmentSize {
            return VisualCodeLayout.alignmentValue(row: r, column: c)
        }
        return nil
    }
}
