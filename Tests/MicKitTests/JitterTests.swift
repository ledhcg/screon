import CMicAudio
import Foundation
import Testing

private struct SplitMix: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

private struct Outcome {
    var samples: [Float] = []
    var latencies: [Float] = []
    var stats = mic_stats()
}

/// A sender whose clock is off by `ppm` and whose blocks each arrive `delay(i)` seconds late (nil: lost), read 128 samples at a time.
private func simulate(seconds: Double, ppm: Double, frequency: Double = 1000, delay: (Int) -> Double?) -> Outcome {
    let jitter = mic_jitter_create()
    defer { mic_jitter_destroy(jitter) }
    mic_jitter_reset(jitter)
    let size = Int(MIC_BLOCK), step = Double(size) / 48000 / (1 + ppm * 1e-6)
    var arrivals: [(time: Double, block: Int)] = []
    for block in 0..<Int(seconds / step) { if let late = delay(block) { arrivals.append((Double(block + 1) * step + late, block)) } }
    arrivals.sort { $0.time < $1.time }
    var outcome = Outcome(), next = 0
    var buffer = [Float](repeating: 0, count: 128)
    for read in 0..<Int(seconds * 48000 / 128) {
        while next < arrivals.count, arrivals[next].time <= Double(read * 128) / 48000 {
            let block = arrivals[next].block
            mic_jitter_write(jitter, UInt64(block), (0..<size).map { Float(0.5 * sin(2 * .pi * frequency * Double(block * size + $0) / 48000)) })
            next += 1
        }
        mic_jitter_read(jitter, &buffer, 128)
        outcome.samples += buffer
        outcome.latencies.append(mic_jitter_stats_peek(jitter).latency_ms)
    }
    outcome.stats = mic_jitter_stats(jitter)
    return outcome
}

@Suite("Microphone jitter buffer")
struct JitterTests {
    @Test func aCleanNetworkIsQuick() throws {
        let outcome = simulate(seconds: 20, ppm: 0) { _ in 0.002 }
        #expect(outcome.stats.underruns == 0 && outcome.stats.lost_blocks == 0)
        #expect(try #require(outcome.latencies.suffix(1000).max()) < 20)
    }

    @Test(arguments: [-300.0, 300])
    func followsAClockThatDrifts(_ ppm: Double) throws {
        let outcome = simulate(seconds: 60, ppm: ppm) { _ in 0.002 }
        #expect(outcome.stats.underruns == 0)
        #expect(try #require(outcome.latencies.suffix(1000).max()) < 25)
    }

    @Test(arguments: [UInt64(1), 2, 3])
    func adaptsToAShakyNetwork(_ seed: UInt64) throws {
        var random = SplitMix(state: seed)
        let outcome = simulate(seconds: 40, ppm: 50) { _ in Double.random(in: 0.002...0.040, using: &random) }
        #expect(outcome.stats.underruns < 8)
        #expect(try #require(outcome.latencies.dropFirst(2000).max()) < 120)
    }

    @Test func aGapDoesNotClick() {
        let outcome = simulate(seconds: 8, ppm: 0, frequency: 200) { (1000..<1060).contains($0) ? nil : 0.002 }
        let steps = zip(outcome.samples, outcome.samples.dropFirst()).map { abs($1 - $0) }
        #expect(steps.max() ?? 1 < 0.03)
    }

    /// Numbers come from another device: none may reach outside the buffer or stop it for good.
    @Test func wildBlockNumbersAreHarmless() {
        let jitter = mic_jitter_create()
        defer { mic_jitter_destroy(jitter) }
        mic_jitter_reset(jitter)
        let block = [Float](repeating: 0.5, count: Int(MIC_BLOCK))
        var buffer = [Float](repeating: 0, count: 512)
        let top = UInt64(UInt32.max) * 4 + 3
        for number in [0, 5, top, 1, top - 1, 1 << 33, top] {
            mic_jitter_write(jitter, number, block)
            mic_jitter_read(jitter, &buffer, 512)
            #expect(buffer.allSatisfy { $0.isFinite && abs($0) <= 1 })
        }
        mic_jitter_reset(jitter)
        for number in 0..<UInt64(40) { mic_jitter_write(jitter, number, block) }
        for _ in 0..<8 { mic_jitter_read(jitter, &buffer, 512) }
        #expect(mic_jitter_stats_peek(jitter).peak > 0.4)
    }

    @Test func theQueueKeepsOrderAndRefusesTooMuch() {
        let queue = mic_fifo_create(16)
        defer { mic_fifo_destroy(queue) }
        #expect(mic_fifo_write(queue, (0..<20).map(Float.init), 20) == 16)
        var out = [Float](repeating: -1, count: 20)
        #expect(mic_fifo_read(queue, &out, 20) == 16)
        #expect(Array(out.prefix(16)) == (0..<16).map(Float.init))
    }
}
