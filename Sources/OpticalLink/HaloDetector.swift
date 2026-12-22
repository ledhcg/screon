import Foundation

/// A borrowed 8-bit BGRA image, as a camera delivers it. The memory must stay valid while the value is in use.
public struct HaloImage {
    public static let maxDimension = 8192

    public let width: Int
    public let height: Int
    public let bytesPerRow: Int
    public let pixels: UnsafeRawBufferPointer

    /// Returns nil unless the dimensions are sane and every pixel they describe lies inside `pixels`.
    public init?(width: Int, height: Int, bytesPerRow: Int, pixels: UnsafeRawBufferPointer) {
        guard (16...Self.maxDimension).contains(width), (16...Self.maxDimension).contains(height),
              bytesPerRow >= width * 4, bytesPerRow <= Self.maxDimension * 8,
              (height - 1) * bytesPerRow + width * 4 <= pixels.count
        else { return nil }
        self.width = width
        self.height = height
        self.bytesPerRow = bytesPerRow
        self.pixels = pixels
    }

    /// The square of half-side `reach` around `centre`, clipped to the image, sharing this image's memory. Nil when nothing usable is left.
    func cropped(around centre: SIMD2<Double>, reach: Double) -> (image: HaloImage, origin: SIMD2<Double>)? {
        guard centre.x.isFinite, centre.y.isFinite, reach.isFinite, reach > 0, reach <= Double(Self.maxDimension) else { return nil }
        func range(_ middle: Double, _ limit: Int) -> Range<Int>? {
            let low = max(0, middle - reach), high = min(Double(limit), middle + reach)
            guard high - low >= 16 else { return nil }
            return Int(low)..<Int(high)
        }
        guard let columns = range(centre.x, width), let rows = range(centre.y, height) else { return nil }
        let start = rows.lowerBound * bytesPerRow + columns.lowerBound * 4
        let length = (rows.count - 1) * bytesPerRow + columns.count * 4
        guard start + length <= pixels.count,
              let image = HaloImage(width: columns.count, height: rows.count, bytesPerRow: bytesPerRow,
                                    pixels: UnsafeRawBufferPointer(rebasing: pixels[start..<(start + length)]))
        else { return nil }
        return (image, SIMD2(Double(columns.lowerBound), Double(rows.lowerBound)))
    }
}

/// The circle the user is asked to put the orb in, in image pixels. Only an orb inside it is read: a code elsewhere in the picture
/// (another screen, a phone being raised) must not pair just because the camera happens to see it.
public struct HaloAim: Sendable, Equatable {
    public enum Placement: Sendable, Equatable { case inside, offCentre, tooFar, tooClose }

    public let centre: SIMD2<Double>
    public let radius: Double

    public init(centre: SIMD2<Double>, radius: Double) {
        self.centre = centre
        self.radius = radius
    }

    /// How far past the circle the orb may reach. It takes a steady aim to start and a little less to keep going, so a trembling hand
    /// does not flip between reading and not reading.
    static let slack = 1.06, heldSlack = 1.16
    /// An orb smaller than this share of the circle is still too far away to count as "in" it.
    static let smallest = 0.45
    /// How much around the circle is looked at, in radii: enough to notice an orb just outside and say which way to move.
    static let reach = 1.5

    /// Radius of a globe's outline in the units of a `HaloPose`.
    static let outline = 1.08

    /// `held`: an orb is already being read.
    public func placement(of pose: HaloPose, held: Bool = false) -> Placement {
        let limit = radius * (held ? Self.heldSlack : Self.slack)
        // A tilted orb is an ellipse; its long axis is what has to fit.
        let extent = Self.outline * pose.scale * pose.anisotropy.squareRoot()
        guard extent <= limit else { return .tooClose }
        let away = pose.centre - centre
        guard (away * away).sum().squareRoot() + extent <= limit else { return .offCentre }
        return extent < radius * Self.smallest ? .tooFar : .inside
    }
}

/// Where a halo sits in an image: `image = (a*x + b*y + tx, c*x + d*y + ty)` for a point (x, y) in halo units.
///
/// An affine map, exact for a halo seen head-on at any rotation and distance and a good approximation for a tilted one at arm's
/// length, where perspective across a hand-sized code is small.
public struct HaloPose: Sendable, Equatable {
    public let a, b, c, d, tx, ty: Double
    /// Pixels per halo radius.
    public var scale: Double { (a * d - b * c).magnitude.squareRoot() }
    /// Ratio of the longest to the shortest stretch: 1 head-on, larger when tilted or when the anchors were matched wrongly.
    public let anisotropy: Double
    public var centre: SIMD2<Double> { SIMD2(tx, ty) }

    /// The same view in an image whose origin lies at `-offset`.
    func moved(by offset: SIMD2<Double>) -> HaloPose {
        HaloPose(a: a, b: b, c: c, d: d, tx: tx + offset.x, ty: ty + offset.y, anisotropy: anisotropy)
    }

    @inline(__always)
    func map(_ point: SIMD2<Double>) -> SIMD2<Double> {
        SIMD2(a * point.x + b * point.y + tx, c * point.x + d * point.y + ty)
    }
}

/// Finds halos in camera images and measures their cells.
///
/// The three anchors stand out against the less saturated gold ridges: find compact warm blobs, try every way of naming three
/// of them as the anchors, and keep the namings whose implied view is the least distorted. The caller confirms a candidate by
/// decoding it; a wrong one cannot pass the error-correcting code and checksum.
public struct HaloDetector: Sendable {
    public static let maxCandidates = 4
    private static let maxGrid = 256
    private static let maxBlobs = 8
    /// A naming of the anchors that needs more stretch than this is not a halo seen from in front.
    private static let maxAnisotropy = 1.8
    private static let minScale = 30.0

    private struct Blob { var mass: Float; var x: Float; var y: Float }

    private var warmth: [Float] = []
    private var weightedX: [Float] = []
    private var weightedY: [Float] = []
    private var visited: [Bool] = []
    private var stack: [Int32] = []

    /// Inverse of the matrix whose columns are anchor1 - anchor0 and anchor2 - anchor0.
    private static let modelInverse: (Double, Double, Double, Double) = {
        let m = HaloLayout.anchorPoints
        let u = m[1] - m[0], v = m[2] - m[0]
        let det = u.x * v.y - v.x * u.y
        return (v.y / det, -v.x / det, -u.y / det, u.x / det)
    }()

    private static let cellCentres: [SIMD2<Double>] = HaloLayout.cells.map { HaloLayout.point(radius: $0.radius, angle: $0.angle) }
    private static let cellHalfSize: [Double] = HaloLayout.cells.map { 0.40 * min($0.span * $0.radius, HaloLayout.bandWidth) }

    public init() {}

    /// Candidate poses, most plausible first. Empty when the image shows no three warm points that could be anchors.
    public mutating func poses(in image: HaloImage) -> [HaloPose] {
        let blobs = warmBlobs(in: image)
        guard blobs.count >= 3 else { return [] }
        let inverse = Self.modelInverse
        let origin = HaloLayout.anchorPoints[0]
        var found: [HaloPose] = []
        for i in blobs.indices {
            for j in blobs.indices where j != i {
                for k in blobs.indices where k != i && k != j {
                    let p0 = SIMD2(Double(blobs[i].x), Double(blobs[i].y))
                    let u = SIMD2(Double(blobs[j].x), Double(blobs[j].y)) - p0
                    let v = SIMD2(Double(blobs[k].x), Double(blobs[k].y)) - p0
                    let a = u.x * inverse.0 + v.x * inverse.2, b = u.x * inverse.1 + v.x * inverse.3
                    let c = u.y * inverse.0 + v.y * inverse.2, d = u.y * inverse.1 + v.y * inverse.3
                    let det = a * d - b * c
                    // A negative determinant is a mirror image; a camera never produces one.
                    guard det > Self.minScale * Self.minScale else { continue }
                    let energy = a * a + b * b + c * c + d * d
                    let spread = max(0, energy * energy - 4 * det * det).squareRoot()
                    let smallest = (energy - spread) / 2
                    guard smallest > 0 else { continue }
                    let anisotropy = ((energy + spread) / 2 / smallest).squareRoot()
                    guard anisotropy <= Self.maxAnisotropy else { continue }
                    let tx = p0.x - (a * origin.x + b * origin.y), ty = p0.y - (c * origin.x + d * origin.y)
                    guard tx >= 0, ty >= 0, tx < Double(image.width), ty < Double(image.height) else { continue }
                    found.append(HaloPose(a: a, b: b, c: c, d: d, tx: tx, ty: ty, anisotropy: anisotropy))
                }
            }
        }
        found.sort { $0.anisotropy < $1.anisotropy }
        return Array(found.prefix(Self.maxCandidates))
    }

    /// Averages every cell's area under `pose`. `samples` is resized to 224 on first use and reused afterwards.
    public func sample(_ image: HaloImage, pose: HaloPose, into samples: inout [CellSample]) {
        if samples.count != HaloLayout.cellCount {
            samples = [CellSample](repeating: CellSample(), count: HaloLayout.cellCount)
        }
        let scale = pose.scale
        for index in 0..<HaloLayout.cellCount {
            let centre = pose.map(Self.cellCentres[index])
            samples[index] = CellSample()
            guard centre.x.isFinite, centre.y.isFinite else { continue }
            let half = max(1, Self.cellHalfSize[index] * scale)
            let minX = max(0, Int((centre.x - half).rounded())), maxX = min(image.width - 1, Int((centre.x + half).rounded()))
            let minY = max(0, Int((centre.y - half).rounded())), maxY = min(image.height - 1, Int((centre.y + half).rounded()))
            guard minX <= maxX, minY <= maxY else { continue }
            let step = max(1, Int(half / 5))
            var red = 0, green = 0, blue = 0, count = 0
            var y = minY
            while y <= maxY {
                let row = y * image.bytesPerRow
                var x = minX
                while x <= maxX {
                    let offset = row + x * 4
                    blue += Int(image.pixels[offset])
                    green += Int(image.pixels[offset + 1])
                    red += Int(image.pixels[offset + 2])
                    count += 1
                    x += step
                }
                y += step
            }
            guard count > 0 else { continue }
            let n = Float(count)
            samples[index] = CellSample(
                luminance: Float(red + green + blue) / (765 * n),
                chroma: Float(red - green) / (Float(red + green) + 16 * n)
            )
        }
    }

    // MARK: Anchor search

    private mutating func warmBlobs(in image: HaloImage) -> [Blob] {
        let block = max(1, (max(image.width, image.height) + Self.maxGrid - 1) / Self.maxGrid)
        let columns = (image.width + block - 1) / block, rows = (image.height + block - 1) / block
        let cells = columns * rows
        if warmth.count != cells {
            warmth = [Float](repeating: 0, count: cells)
            weightedX = warmth
            weightedY = warmth
            visited = [Bool](repeating: false, count: cells)
            stack.reserveCapacity(cells)
        }
        let stride = max(1, block / 3)
        var peak: Float = 0
        for row in 0..<rows {
            for column in 0..<columns {
                var sum = 0, sumX = 0, sumY = 0, count = 0
                var y = row * block
                let endY = min(image.height, y + block), endX = min(image.width, (column + 1) * block)
                while y < endY {
                    var x = column * block
                    let line = y * image.bytesPerRow
                    while x < endX {
                        let offset = line + x * 4
                        let blue = Int(image.pixels[offset]), green = Int(image.pixels[offset + 1]), red = Int(image.pixels[offset + 2])
                        let warm = min(red, green) - blue - 20
                        if warm > 0 {
                            sum += warm
                            sumX += warm * x
                            sumY += warm * y
                        }
                        count += 1
                        x += stride
                    }
                    y += stride
                }
                let index = row * columns + column
                let average = count > 0 ? Float(sum) / Float(count) : 0
                warmth[index] = average
                weightedX[index] = sum > 0 ? Float(sumX) / Float(sum) : 0
                weightedY[index] = sum > 0 ? Float(sumY) / Float(sum) : 0
                visited[index] = false
                peak = max(peak, average)
            }
        }
        guard peak >= 2 else { return [] }
        let threshold = max(1, peak * 0.1)
        let maxSide = max(3, min(columns, rows) / 10)

        var blobs: [Blob] = []
        for start in 0..<cells where !visited[start] && warmth[start] >= threshold {
            var mass: Float = 0, x: Float = 0, y: Float = 0
            var minColumn = columns, maxColumn = 0, minRow = rows, maxRow = 0
            stack.removeAll(keepingCapacity: true)
            stack.append(Int32(start))
            visited[start] = true
            while let top = stack.popLast() {
                let index = Int(top), row = index / columns, column = index % columns
                mass += warmth[index]
                x += warmth[index] * weightedX[index]
                y += warmth[index] * weightedY[index]
                minColumn = min(minColumn, column); maxColumn = max(maxColumn, column)
                minRow = min(minRow, row); maxRow = max(maxRow, row)
                for neighbourRow in max(0, row - 1)...min(rows - 1, row + 1) {
                    for neighbourColumn in max(0, column - 1)...min(columns - 1, column + 1) {
                        let neighbour = neighbourRow * columns + neighbourColumn
                        if !visited[neighbour], warmth[neighbour] >= threshold {
                            visited[neighbour] = true
                            stack.append(Int32(neighbour))
                        }
                    }
                }
            }
            // Anchors are small. A lamp, a face or a wooden desk is warm too, but spreads over a large area.
            guard maxColumn - minColumn < maxSide, maxRow - minRow < maxSide, mass > 0 else { continue }
            blobs.append(Blob(mass: mass, x: x / mass, y: y / mass))
        }
        blobs.sort { $0.mass > $1.mass }
        return Array(blobs.prefix(Self.maxBlobs))
    }
}

/// The whole receiving side: feed it camera images, read back progress and, eventually, the message.
public struct HaloScanner: Sendable {
    public struct Status: Sendable, Equatable {
        /// A valid frame was read from this image.
        public var locked = false
        /// UI hint only. An unverified candidate never grants a lock.
        public var moveCloser = false
        /// A real orb was seen, but not inside the aiming circle: what is wrong with where it is. Nothing was read from it.
        public var misplaced: HaloAim.Placement?
        /// Where the halo was found, when one was read.
        public var pose: HaloPose?
        /// Independent frames collected, out of `needed`.
        public var collected = 0
        public var needed = HaloScanner.needed
        public var message: PairingMessage?
    }

    /// Steps of progress until a message is read.
    public static let needed = VeilReceiver.steps

    private var veil = VeilDetector()
    private var veilReceiver = VeilReceiver()
    // Orbs and halos drawn by versions before the hidden signal are still read.
    private var detector = HaloDetector()
    private var receiver = HaloReceiver()
    private var rectifier = OrbRectifier()
    private var smallFrames = 0
    private var pictures = 0
    /// Images since the last one that was read, while frames are being collected.
    private var idleFrames = 0
    /// Give up on a half-read message after this many images without reading (about 1.5 s): the user has moved on.
    static let patience = 45
    private var samples: [CellSample] = []

    public init() {}

    public mutating func reset() {
        veil.reset()
        veilReceiver.reset()
        receiver.reset()
        rectifier.reset()
        smallFrames = 0
        idleFrames = 0
    }

    /// Reads one image. With an `aim`, only an orb inside that circle counts.
    ///
    /// - Parameter time: when the image was taken, in seconds from any origin. Pictures may be lost, but their times have to be right: they say
    ///   which symbol a picture shows.
    public mutating func process(_ image: HaloImage, aim: HaloAim? = nil, time: Double) -> Status {
        guard let aim else { return scan(image, aim: nil, origin: .zero, time: time) }
        // Looking only around the circle also keeps lamps and other screens in the picture from competing with the orb's anchors.
        guard let view = image.cropped(around: aim.centre, reach: aim.radius * HaloAim.reach) else {
            var status = Status()
            forgetIfAbandoned(locked: false)
            status.collected = collected
            return status
        }
        return scan(view.image, aim: aim, origin: view.origin, time: time)
    }

    /// Progress out of `needed`, whichever kind of orb is being read.
    private var collected: Int {
        max(veilReceiver.collected, receiver.collected * Self.needed / HaloReceiver.needed)
    }

    private mutating func forgetIfAbandoned(locked: Bool) {
        idleFrames = locked || collected == 0 ? 0 : idleFrames + 1
        if idleFrames >= Self.patience {
            veilReceiver.reset()
            receiver.reset()
            idleFrames = 0
        }
    }

    private mutating func scan(_ image: HaloImage, aim: HaloAim?, origin: SIMD2<Double>, time: Double) -> Status {
        var status = Status()
        if readVeil(image, aim: aim, origin: origin, time: time, into: &status) { return status }
        // Two searches on one picture take too long. While a globe is being looked for, every other picture goes to the older codes.
        pictures &+= 1
        if veil.searchingGlobe, receiver.collected == 0, pictures % 2 == 0 {
            forgetIfAbandoned(locked: false)
            status.collected = collected
            return status
        }
        let poses = detector.poses(in: image)
        var match: OrbRectifier.Match?
        for pose in poses {
            detector.sample(image, pose: pose, into: &samples)
            if let frame = HaloFrameDecoder.decode(samples) {
                match = (pose, frame)
                if frame.strength == .corrected { break }
            }
        }
        // A second reading of the same camera buffer cannot confirm a plain frame.
        if match == nil {
            match = rectifier.match(image, poses: poses)
        }
        if let aim, let found = match {
            let placement = aim.placement(of: found.pose.moved(by: origin), held: collected > 0)
            if placement != .inside {
                // Seen but not aimed at: say so and take nothing from it.
                status.misplaced = placement
                match = nil
            }
        }
        if let match {
            let event = receiver.ingest(decoded: match.frame)
            if event != .unreadable {
                status.locked = true
                status.pose = match.pose.moved(by: origin)
            }
            if case .complete(let message) = event { status.message = message }
        }
        // The narrowest projected axis determines how many pixels a cell spans.
        // Wait for persistent low resolution and suppress the hint on progress.
        let candidate = status.pose ?? poses.first
        if status.locked {
            smallFrames = 0
        } else if let candidate, candidate.scale / candidate.anisotropy.squareRoot() < 85 {
            smallFrames = min(16, smallFrames + 1)
        } else {
            smallFrames = max(0, smallFrames - 2)
        }
        status.moveCloser = smallFrames >= 10 || status.misplaced == .tooFar
        if status.message == nil { forgetIfAbandoned(locked: status.locked) }
        status.collected = collected
        return status
    }

    /// Looks for a hidden signal. True when one was found, whether or not the orb was where it should be.
    private mutating func readVeil(_ image: HaloImage, aim: HaloAim?, origin: SIMD2<Double>, time: Double, into status: inout Status) -> Bool {
        let size = SIMD2(Double(image.width), Double(image.height))
        let centre = aim.map { $0.centre - origin } ?? size / 2, radius = aim.map { $0.radius * 0.85 } ?? size.min() * 0.36
        let reading = veil.read(image, centre: centre, radius: radius, time: time)
        if let since = veil.retracted { veilReceiver.forget(since: since) }
        guard let reading else { return false }
        let pose = HaloPose(reading.pose).moved(by: origin)
        let placement = aim?.placement(of: pose, held: collected > 0) ?? .inside
        if placement == .inside { status.message = veilReceiver.ingest(reading.look) }
        // Until the find is certain nothing is said about it.
        guard reading.confirmed || status.message != nil else {
            status.collected = receiver.collected * Self.needed / HaloReceiver.needed
            return true
        }
        if placement == .inside {
            status.locked = true
            status.pose = pose
        } else {
            status.misplaced = placement
        }
        smallFrames = 0
        status.moveCloser = placement == .tooFar
        if status.message == nil { forgetIfAbandoned(locked: status.locked) }
        status.collected = status.message == nil ? collected : Self.needed
        return true
    }
}

extension HaloPose {
    /// The same view in halo units, perspective left out.
    init(_ pose: VeilPose) {
        let unit = 1 / (HaloAim.outline * pose.k), c = pose.centre
        let a = pose.a * unit, b = pose.b * unit, c1 = pose.c * unit, d = pose.d * unit
        let det = a * d - b * c1, energy = a * a + b * b + c1 * c1 + d * d
        let spread = max(0, energy * energy - 4 * det * det).squareRoot(), smallest = max(1e-9, (energy - spread) / 2)
        self.init(a: a, b: b, c: c1, d: d, tx: c.x, ty: c.y, anisotropy: ((energy + spread) / 2 / smallest).squareRoot())
    }
}
