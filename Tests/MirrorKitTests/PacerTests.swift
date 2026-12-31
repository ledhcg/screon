import MirrorKit
import Testing

@Suite("Mirror pacer")
struct PacerTests {
    /// Sends for `seconds` over a line of `capacity` bits per second and returns the final rate and the worst delay of the second half.
    private func run(capacity: Double, delay: Double, seconds: Double, start: Double = 15_000_000, pacer given: MirrorPacer? = nil) -> (pacer: MirrorPacer, worst: Double) {
        var pacer = given ?? MirrorPacer(bitrate: start, framesPerSecond: 60)
        var lineFree = 0.0, worst = 0.0, sequence: UInt32 = 0, now = 0.0
        var arrivals: [(sequence: UInt32, sent: Double, acknowledged: Double)] = []
        while now < seconds {
            now += 1.0 / 60
            while let first = arrivals.first, first.acknowledged <= now {
                arrivals.removeFirst()
                _ = pacer.acknowledged(sequence: first.sequence, at: first.acknowledged)
                if now > seconds / 2 { worst = max(worst, first.acknowledged - first.sent) }
            }
            guard pacer.canSend(at: now) else { continue }
            let bytes = Int(pacer.bitrate / 60 / 8)
            pacer.sent(sequence: sequence, bytes: bytes, at: now)
            lineFree = max(lineFree, now) + Double(bytes) * 8 / capacity
            arrivals.append((sequence, now, lineFree + delay))
            sequence += 1
        }
        return (pacer, worst)
    }

    @Test func aSlowLineLowersTheRateInsteadOfFallingBehind() {
        let result = run(capacity: 6_000_000, delay: 0.02, seconds: 30)
        #expect(result.pacer.bitrate < 9_000_000)
        #expect(result.pacer.bitrate > 3_500_000, "the line must be used, not only spared: \(result.pacer.bitrate)")
        #expect(result.worst < 0.25, "worst \(result.worst) s")
    }

    @Test func aFastLineIsUsed() {
        let result = run(capacity: 200_000_000, delay: 0.004, seconds: 30)
        #expect(result.pacer.bitrate > 40_000_000)
        #expect(result.worst < 0.03)
    }

    @Test func aDeadLineStopsSending() {
        var pacer = MirrorPacer(bitrate: 10_000_000, framesPerSecond: 60)
        var sent: UInt32 = 0
        while pacer.canSend(at: Double(sent) / 60), sent < 1000 {
            pacer.sent(sequence: sent, bytes: 20_000, at: Double(sent) / 60)
            sent += 1
        }
        #expect(sent <= 12)
        // Numbers that were never sent do not open the window again.
        #expect(pacer.acknowledged(sequence: 999_999, at: 1) == false)
        #expect(!pacer.canSend(at: 1))
        _ = pacer.acknowledged(sequence: sent - 1, at: 1)
        #expect(pacer.canSend(at: 1))
        #expect(pacer.picturesOnTheWay == 0)
    }

    @Test func theRateStaysInsideItsLimits() {
        #expect(MirrorPacer(bitrate: 1, framesPerSecond: 60).bitrate == 1_500_000)
        #expect(run(capacity: 100_000, delay: 0.3, seconds: 20).pacer.bitrate >= 1_500_000)
    }

    /// What sits in the encoder counts too, and a picture that never comes out gives its place back.
    @Test func picturesInTheEncoderCount() {
        var pacer = MirrorPacer(bitrate: 10_000_000, framesPerSecond: 60)
        pacer.sent(sequence: 0, bytes: 1000, at: -0.01)
        #expect(!pacer.canSend(at: 0), "one at a time until the first answer")
        _ = pacer.acknowledged(sequence: 0, at: 0)
        var began = 0
        while pacer.canSend(at: 0), began < 100 { pacer.began(at: 0); began += 1 }
        #expect((3...12).contains(began))
        #expect(!pacer.canSend(at: 0.1))
        var dropped = pacer
        dropped.encoderHolds(0)
        #expect(dropped.canSend(at: 0.1))
        #expect(pacer.canSend(at: 0.5))
    }

    /// One picture can be larger than all that should be on the way: then they go one at a time.
    @Test func hugePicturesGoOneAtATime() {
        var pacer = MirrorPacer(bitrate: 1_500_000, framesPerSecond: 60)
        pacer.sent(sequence: 0, bytes: 200_000, at: 0)
        #expect(!pacer.canSend(at: 0.01))
        _ = pacer.acknowledged(sequence: 0, at: 0.3)
        #expect(pacer.canSend(at: 0.3))
    }
}
