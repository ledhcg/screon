import Foundation

/// Decides when the next picture may be encoded and how many bits it may take.
///
/// A picture that waits in a send buffer is late for everybody behind it. So nothing waits: only a few pictures are ever on their way, and
/// while the network is busy the newest picture of the screen replaces the older one *before* it is encoded. Nothing encoded is thrown
/// away, so no picture ever refers to one that is missing.
///
/// The rate follows the delay, not the loss: a queue somewhere on the way shows as acknowledgements that take longer than the best ones of
/// the last seconds. That is noticed long before TCP loses anything.
public struct MirrorPacer: Sendable {
    public struct Limits: Sendable {
        public var minBitrate = 1_500_000.0
        public var maxBitrate = 60_000_000.0
        public init() {}
    }

    private struct Sent { let sequence: UInt32; let bytes: Int; let at: Double }

    /// The encoder answers within a few frames or has dropped the picture without a word.
    private static let encoderPatience = 0.25
    /// How much may wait on the way beyond what fills one round trip, in seconds.
    private static let spare = 0.05

    public private(set) var bitrate: Double
    private let limits: Limits
    private let framesPerSecond: Double
    /// When the pictures were handed to the encoder that have not come out of it. They count like sent ones: otherwise a queue grows unseen
    /// between the encoder and the network.
    private var encoding: [Double] = []
    private var onTheWay: [Sent] = []
    private var bytesOnTheWay = 0
    private var usualBytes = 0.0
    /// Best round trip of this period and of the one before, so an old value from a better network expires.
    private var best = (now: Double.infinity, before: Double.infinity)
    private var periodStart = 0.0
    private var queueing = 0.0
    /// What arrived and how long the line was busy with it, both fading: together the speed of the line.
    private var delivered = (bits: 0.0, seconds: 0.0)
    private var lastArrival = -Double.infinity
    private var lastDecrease = -Double.infinity
    private var lastIncrease = 0.0
    private var bytesSinceIncrease = 0

    public init(bitrate: Double, framesPerSecond: Int, limits: Limits = Limits()) {
        self.limits = limits
        self.framesPerSecond = Double(framesPerSecond)
        self.bitrate = min(max(bitrate, limits.minBitrate), limits.maxBitrate)
    }

    private var roundTrip: Double {
        let value = min(best.now, best.before)
        return value.isFinite ? value : 0.03
    }

    private var lineSpeed: Double { delivered.seconds > 0 ? delivered.bits / delivered.seconds : bitrate }

    /// Enough pictures to fill one round trip, and two to spare for a radio that sends in bursts.
    public var window: Int { min(max(Int((roundTrip * framesPerSecond).rounded(.up)) + 2, 3), 12) }
    public var picturesOnTheWay: Int { onTheWay.count }

    public func canSend(at now: Double) -> Bool {
        let inEncoder = encoding.count { now - $0 <= Self.encoderPatience }
        let pictures = onTheWay.count + inEncoder
        guard pictures > 0 else { return true }
        // Nothing is known yet about the line or the size of the pictures, and the first one is the largest: one at a time.
        guard delivered.seconds > 0 else { return false }
        // Pictures differ in size a hundredfold, so counting them is not enough on a slow line.
        let bytes = Double(bytesOnTheWay) + Double(inEncoder) * usualBytes
        return pictures < window && bytes * 8 < max(bitrate, lineSpeed) * (roundTrip + Self.spare)
    }

    /// A picture was handed to the encoder.
    public mutating func began(at now: Double) {
        encoding.removeAll { now - $0 > Self.encoderPatience }
        encoding.append(now)
    }

    /// The encoder drops pictures itself to keep its rate. Those give their place back at once: only the last `count` are still in it.
    public mutating func encoderHolds(_ count: Int) { encoding.removeFirst(max(0, encoding.count - max(count, 0))) }

    /// A picture came out of the encoder and is queued for the network. `began` is when it went in; anything older was dropped by the encoder.
    public mutating func sent(sequence: UInt32, bytes: Int, at now: Double, began: Double? = nil) {
        if let began { encoding.removeAll { $0 <= began + 0.000_01 } }
        onTheWay.append(Sent(sequence: sequence, bytes: bytes, at: now))
        bytesOnTheWay += bytes
        bytesSinceIncrease += bytes
        usualBytes += (Double(bytes) - usualBytes) * (usualBytes == 0 ? 1 : 0.2)
    }

    /// Returns true when `bitrate` changed.
    public mutating func acknowledged(sequence: UInt32, at now: Double) -> Bool {
        // A number that was never sent is ignored: the viewer cannot open the window with it.
        guard let index = onTheWay.firstIndex(where: { $0.sequence == sequence }) else { return false }
        let picture = onTheWay[index]
        let arrivedBits = Double(onTheWay[...index].reduce(0) { $0 + $1.bytes }) * 8
        bytesOnTheWay -= Int(arrivedBits / 8)
        onTheWay.removeSubrange(...index)

        let busy = max(0.0005, now - max(lastArrival, picture.at + (best.now.isFinite ? roundTrip : 0)))
        delivered = (bits: delivered.bits * 0.9 + arrivedBits, seconds: delivered.seconds * 0.9 + busy)
        lastArrival = now

        // A large picture takes longer without any queue. Its own time on the wire is not counted against the network.
        let trip = max(0.0005, now - picture.at - Double(picture.bytes) * 8 / lineSpeed)
        if now - periodStart > 5 {
            best = (now: .infinity, before: best.now)
            periodStart = now
        }
        best.now = min(best.now, trip)
        queueing += (trip - roundTrip - queueing) * 0.2

        if queueing > max(0.025, roundTrip * 0.3) {
            // A short queue is allowed and says nothing by itself: the rate is wrong only when it is more than the line carries.
            let carried = lineSpeed * 0.85
            guard now - lastDecrease > 0.4, carried < bitrate else { return false }
            lastDecrease = now
            restartProbe(at: now)
            return change(to: max(bitrate * 0.5, carried))
        }
        guard now - lastDecrease > 1, now - lastIncrease > 0.5 else { return false }
        // Only a rate that is really used says that the network can take it.
        let used = Double(bytesSinceIncrease) * 8 / (now - lastIncrease)
        restartProbe(at: now)
        return used > bitrate * 0.6 ? change(to: bitrate * 1.1) : false
    }

    private mutating func restartProbe(at now: Double) {
        lastIncrease = now
        bytesSinceIncrease = 0
    }

    private mutating func change(to wanted: Double) -> Bool {
        let next = min(max(wanted, limits.minBitrate), limits.maxBitrate)
        defer { bitrate = next }
        return next != bitrate
    }
}
