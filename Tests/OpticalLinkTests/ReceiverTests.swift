import Testing
@testable import OpticalLink

/// What a perfect camera would measure for the given cell levels.
func idealSamples(_ levels: HaloLevels, colour: Float = 1) -> [CellSample] {
    (0..<HaloLayout.cellCount).map { cell in
        let rgb = HaloParticleField.cyan + (HaloParticleField.violet - HaloParticleField.cyan) * levels.hue[cell]
        return CellSample(luminance: levels.luminance[cell] * 0.2, chroma: colour * (rgb.x - rgb.y) / (rgb.x + rgb.y))
    }
}

func steadySamples(_ transmitter: HaloTransmitter, frame: Int, colour: Float = 1) -> [CellSample] {
    var levels = HaloLevels()
    levels.set(from: transmitter.frame(at: frame), to: transmitter.frame(at: frame), mix: 1)
    return idealSamples(levels, colour: colour)
}

@Suite("Frames and receiver")
struct ReceiverTests {
    let message = syntheticMessage(seed: 40)
    var transmitter: HaloTransmitter { HaloTransmitter(message: message) }

    @Test func everyFrameDecodesFromIdealSamples() {
        for frame in 0..<31 {
            let decoded = HaloFrameDecoder.decode(steadySamples(transmitter, frame: frame))
            #expect(decoded?.seed == UInt8(frame))
            #expect(decoded?.strength == .corrected)
        }
    }

    @Test func framesAreVisuallyBalanced() {
        // The mask keeps bright and dim, cyan and violet close to even whatever the payload: no large uniform patch.
        for frame in 0..<31 {
            let symbol = transmitter.frame(at: frame)
            let bright = (0..<112).filter { symbol.luminanceBit($0) }.count
            let violet = (0..<112).filter { symbol.hueBit($0) }.count
            #expect((30...82).contains(bright), "frame \(frame): \(bright)")
            #expect((30...82).contains(violet), "frame \(frame): \(violet)")
        }
    }

    @Test func completesFromAnyStartingFrame() {
        for start in stride(from: 0, to: 31, by: 3) {
            var receiver = HaloReceiver()
            var result: HaloReceiver.Event = .unreadable
            var used = 0
            while used < 10 {
                result = receiver.ingest(steadySamples(transmitter, frame: start + used))
                used += 1
                if case .complete = result { break }
            }
            #expect(result == .complete(message), "start \(start)")
            #expect(used <= 7)
        }
    }

    @Test func repairsSevenWrongBytesInOneFrame() {
        var samples = steadySamples(transmitter, frame: 3)
        // Swap the two cells of every pair in seven byte-sized groups: confident, and wrong.
        for byte in [0, 2, 5, 9, 13, 17, 26] {
            let pairs = byte < 14 ? Array((byte * 8)..<(byte * 8 + 8)) : Array(((byte - 14) * 8)..<((byte - 14) * 8 + 8))
            for pair in pairs {
                if byte < 14 {
                    let first = samples[2 * pair].luminance
                    samples[2 * pair].luminance = samples[2 * pair + 1].luminance
                    samples[2 * pair + 1].luminance = first
                } else {
                    let first = samples[2 * pair].chroma
                    samples[2 * pair].chroma = samples[2 * pair + 1].chroma
                    samples[2 * pair + 1].chroma = first
                }
            }
        }
        let decoded = HaloFrameDecoder.decode(samples)
        #expect(decoded?.seed == 3)
        #expect(decoded?.strength == .corrected)
    }

    @Test func aGlareThatBlanksAQuarterOfTheHaloIsRepairedAsErasures() {
        var samples = steadySamples(transmitter, frame: 6)
        for pair in 20..<48 { // 28 pairs: parts of 4 luminance bytes and the 4 hue bytes over them
            samples[2 * pair] = CellSample(luminance: 0.9, chroma: 0)
            samples[2 * pair + 1] = CellSample(luminance: 0.9, chroma: 0)
        }
        #expect(HaloFrameDecoder.decode(samples)?.seed == 6)
    }

    @Test func withoutColourAFrameMustBeSeenTwice() {
        var receiver = HaloReceiver()
        let grey = steadySamples(transmitter, frame: 0, colour: 0)
        #expect(HaloFrameDecoder.decode(grey)?.strength == .plain)
        #expect(receiver.ingest(grey) == .unreadable)
        #expect(receiver.collected == 0)
        #expect(receiver.ingest(grey) == .progress)
        #expect(receiver.collected == 1)
    }

    @Test func completesWithoutColourAtAll() {
        var receiver = HaloReceiver()
        var result: HaloReceiver.Event = .unreadable
        for frame in 0..<7 {
            for _ in 0..<2 { result = receiver.ingest(steadySamples(transmitter, frame: frame, colour: 0)) }
        }
        #expect(result == .complete(message))
    }

    @Test func framesCaughtMidFadeAreDiscarded() {
        var levels = HaloLevels()
        levels.set(from: transmitter.frame(at: 0), to: transmitter.frame(at: 1), mix: 0.5)
        #expect(HaloFrameDecoder.decode(idealSamples(levels)) == nil)
    }

    @Test func noiseOnEverySampleIsTolerated() {
        var random = TestRandom(seed: 41)
        var receiver = HaloReceiver()
        var result: HaloReceiver.Event = .unreadable
        for frame in 0..<12 {
            let samples = steadySamples(transmitter, frame: frame).map { sample in
                CellSample(
                    luminance: max(0, sample.luminance * Float.random(in: 0.8...1.2, using: &random)),
                    chroma: sample.chroma + Float.random(in: -0.12...0.12, using: &random)
                )
            }
            result = receiver.ingest(samples)
            if case .complete = result { break }
        }
        #expect(result == .complete(message))
    }

    @Test func aFrameFromAnotherMessageResetsInsteadOfMixing() {
        var receiver = HaloReceiver()
        let other = HaloTransmitter(message: syntheticMessage(seed: 77))
        for frame in 0..<4 { _ = receiver.ingest(steadySamples(transmitter, frame: frame)) }
        #expect(receiver.collected == 4)
        // Frame 4 of the other message completes the rank with a foreign block: the message checksum must throw the mixture away.
        #expect(receiver.ingest(steadySamples(other, frame: 4)) == .unreadable)
        #expect(receiver.collected == 0)

        // A foreign combination that contradicts what was collected is caught even before the rank is full.
        for frame in 0..<3 { _ = receiver.ingest(steadySamples(transmitter, frame: frame)) }
        #expect(receiver.ingest(steadySamples(other, frame: 6)) == .unreadable) // seed 6 combines blocks 0 and 1
        #expect(receiver.collected == 0)
    }

    @Test func hostileSamplesNeverCrashAndNeverComplete() {
        var random = TestRandom(seed: 42)
        var receiver = HaloReceiver()
        let poison: [Float] = [.nan, .infinity, -.infinity, .greatestFiniteMagnitude, -1, 0, 1e-30]
        for round in 0..<3000 {
            let count = round % 50 == 0 ? Int.random(in: 0...400, using: &random) : HaloLayout.cellCount
            let samples = (0..<count).map { _ -> CellSample in
                if Int.random(in: 0..<10, using: &random) == 0 {
                    return CellSample(luminance: poison.randomElement(using: &random) ?? 0, chroma: poison.randomElement(using: &random) ?? 0)
                }
                return CellSample(luminance: Float.random(in: 0...1, using: &random), chroma: Float.random(in: -1...1, using: &random))
            }
            if case .complete = receiver.ingest(samples) { Issue.record("random samples produced a message") }
        }
    }

    @Test func timelineFadesThenHolds() {
        let early = HaloTimeline.position(at: 0.005)
        #expect(early.index == 0)
        #expect(early.mix < 0.1)
        let steady = HaloTimeline.position(at: 0.1)
        #expect(steady.index == 0)
        #expect(steady.mix == 1)
        #expect(HaloTimeline.symbolRate == 8)
        #expect(HaloTimeline.position(at: 0.125).index == 1)
        #expect(HaloTimeline.position(at: 0.999).index == 7)
        #expect(HaloTimeline.position(at: -5).index == 0)
    }
}
