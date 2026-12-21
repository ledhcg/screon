import Testing
@testable import OpticalLink

@Suite("Reed-Solomon")
struct ReedSolomonTests {
    let code = ReedSolomon(parityCount: 14)

    @Test func matchesThePublishedQRExample() {
        #expect(ReedSolomon(parityCount: 10).parity(for: qrDataCodewords) == qrErrorCodewords)
    }

    @Test(arguments: reedSolomonVectors.indices)
    func parityMatchesPython(index: Int) {
        let vector = reedSolomonVectors[index]
        #expect(code.parity(for: bytes(hex: vector.data)) == bytes(hex: vector.parity))
    }

    @Test func cleanWordIsReturnedUnchanged() throws {
        let data = bytes(hex: reedSolomonVectors[0].data)
        let word = data + code.parity(for: data)
        #expect(try code.correct(word) == word)
    }

    @Test func repairsEveryMixOfErrorsAndErasuresWithinCapacity() throws {
        var random = TestRandom(seed: 11)
        for _ in 0..<600 {
            let data = (0..<14).map { _ in UInt8.random(in: 0...255, using: &random) }
            let word = data + code.parity(for: data)
            let erasureCount = Int.random(in: 0...14, using: &random)
            let errorCount = Int.random(in: 0...((14 - erasureCount) / 2), using: &random)
            let positions = Array(word.indices.shuffled(using: &random).prefix(erasureCount + errorCount))
            var damaged = word
            for position in positions { damaged[position] ^= UInt8.random(in: 1...255, using: &random) }
            let repaired = try code.correct(damaged, erasures: Array(positions.prefix(erasureCount)))
            #expect(repaired == word, "erasures \(erasureCount), errors \(errorCount)")
        }
    }

    @Test func erasedBytesThatWereActuallyRightStillDecode() throws {
        let data = bytes(hex: reedSolomonVectors[1].data)
        let word = data + code.parity(for: data)
        #expect(try code.correct(word, erasures: Array(0..<14)) == word)
    }

    /// Past its capacity the code must fail or land on some valid word, never crash and never return garbage that fails its own check.
    @Test func damageBeyondCapacityNeverCrashes() {
        var random = TestRandom(seed: 12)
        var failures = 0
        for _ in 0..<800 {
            let word = (0..<28).map { _ in UInt8.random(in: 0...255, using: &random) }
            let erasures = Array((0..<28).shuffled(using: &random).prefix(Int.random(in: 0...14, using: &random)))
            if let repaired = try? code.correct(word, erasures: erasures) {
                #expect(code.parity(for: Array(repaired[..<14])) == Array(repaired[14...]))
            } else {
                failures += 1
            }
        }
        #expect(failures > 700, "random words are almost never within reach of a valid one")
    }

    @Test func hostileErasureListsAreRejected() {
        let word = [UInt8](repeating: 1, count: 28)
        #expect(throws: ReedSolomon.Failure.uncorrectable) { try code.correct(word, erasures: [28]) }
        #expect(throws: ReedSolomon.Failure.uncorrectable) { try code.correct(word, erasures: [-1]) }
        #expect(throws: ReedSolomon.Failure.uncorrectable) { try code.correct(word, erasures: [3, 3]) }
        #expect(throws: ReedSolomon.Failure.uncorrectable) { try code.correct(word, erasures: Array(0..<15)) }
        #expect(throws: ReedSolomon.Failure.uncorrectable) { try code.correct([1, 2, 3]) }
        #expect(throws: ReedSolomon.Failure.uncorrectable) { try code.correct([UInt8](repeating: 0, count: 256)) }
    }
}

@Suite("Checksums")
struct ChecksumTests {
    @Test func crc16MatchesTheCatalogueCheckValue() {
        #expect(Checksum.crc16(Array("123456789".utf8)) == 0x29B1)
    }

    @Test func crc10MatchesPython() {
        #expect(Checksum.crc10(Array("123456789".utf8)) == 0x058)
        #expect(Checksum.crc10([UInt8](repeating: 0, count: 13)) == 0x390, "an all-zero frame must not check out as zero")
    }
}

@Suite("Pairing message")
struct PairingMessageTests {
    @Test func roundTrips() throws {
        for role in [PairingMessage.Role.mac, .device] {
            let message = syntheticMessage(seed: 1, role: role)
            let encoded = message.encoded()
            #expect(encoded.count == PairingMessage.encodedLength)
            #expect(try PairingMessage(decoding: encoded) == message)
        }
    }

    @Test func rejectsEverySingleBitFlip() {
        let encoded = syntheticMessage(seed: 2).encoded()
        for bit in 0..<(encoded.count * 8) {
            var damaged = encoded
            damaged[bit / 8] ^= 0x80 >> UInt8(bit % 8)
            #expect(throws: OpticalLinkError.self) { try PairingMessage(decoding: damaged) }
        }
    }

    @Test func rejectsWrongLengthVersionAndRole() {
        let encoded = syntheticMessage(seed: 3).encoded()
        #expect(throws: OpticalLinkError.malformed("length")) { try PairingMessage(decoding: Array(encoded.dropLast())) }
        #expect(throws: OpticalLinkError.malformed("length")) { try PairingMessage(decoding: []) }
        #expect(throws: OpticalLinkError.malformed("version")) { try PairingMessage(decoding: resealed(encoded, first: 0x21)) }
        #expect(throws: OpticalLinkError.malformed("role")) { try PairingMessage(decoding: resealed(encoded, first: 0x1F)) }
        #expect(throws: OpticalLinkError.malformed("field length")) {
            try PairingMessage(role: .mac, secret: [1], rendezvous: [], fingerprint: [], commitment: [])
        }
    }

    @Test func descriptionNeverShowsTheSecret() {
        let message = syntheticMessage(seed: 4)
        let hex = message.secret.map { String($0, radix: 16) }.joined()
        for text in ["\(message)", String(reflecting: message)] {
            #expect(text.contains("redacted"))
            #expect(!text.contains(hex))
            #expect(!text.contains("\(message.secret[0]), \(message.secret[1])"))
        }
    }

    private func resealed(_ encoded: [UInt8], first: UInt8) -> [UInt8] {
        var body = Array(encoded.dropLast(2))
        body[0] = first
        let crc = Checksum.crc16(body)
        return body + [UInt8(crc >> 8), UInt8(crc & 0xFF)]
    }
}

@Suite("Fountain")
struct FountainTests {
    private func source(_ seed: UInt64) -> [[UInt8]] {
        var random = TestRandom(seed: seed)
        return (0..<5).map { _ in (0..<12).map { _ in UInt8.random(in: 0...255, using: &random) } }
    }

    @Test func everyNonEmptySubsetAppearsExactlyOnce() {
        #expect(Fountain.subsets.count == Fountain.seedCount)
        #expect(Set(Fountain.subsets) == Set(1...31))
        #expect(Array(Fountain.subsets.prefix(5)) == [1, 2, 4, 8, 16], "a clean scan needs only the first five frames")
    }

    @Test func anyOrderOfFramesRebuildsTheSource() {
        var random = TestRandom(seed: 21)
        for round in 0..<300 {
            let source = source(UInt64(round))
            var solver = Fountain.Solver()
            var used = 0
            for seed in (0..<31).shuffled(using: &random) {
                used += 1
                let outcome = solver.add(seed: UInt8(seed), block: Fountain.block(seed: UInt8(seed), source: source))
                #expect(outcome != .inconsistent)
                if solver.rank == 5 { break }
            }
            #expect(solver.solved() == source.flatMap { $0 })
            #expect(used <= 12, "random frames should reach full rank quickly, took \(used)")
        }
    }

    @Test func anyWindowOfTheTransmitOrderSolvesWithinSevenFrames() {
        let source = source(99)
        for start in 0..<31 {
            var solver = Fountain.Solver()
            var used = 0
            while solver.rank < 5 {
                let seed = UInt8((start + used) % 31)
                _ = solver.add(seed: seed, block: Fountain.block(seed: seed, source: source))
                used += 1
            }
            #expect(used <= 7, "starting at frame \(start) took \(used)")
            #expect(solver.solved() == source.flatMap { $0 })
        }
    }

    @Test func aWrongBlockIsNoticedOnceItContradictsTheOthers() {
        let source = source(5)
        var solver = Fountain.Solver()
        for seed in 0..<5 { _ = solver.add(seed: UInt8(seed), block: source[seed]) }
        var wrong = Fountain.block(seed: 9, source: source)
        wrong[3] ^= 1
        #expect(solver.add(seed: 9, block: wrong) == .inconsistent)
        #expect(solver.add(seed: 9, block: Fountain.block(seed: 9, source: source)) == .redundant)
    }

    @Test func hostileSeedsAndSizesAreRefused() {
        var solver = Fountain.Solver()
        #expect(solver.add(seed: 31, block: [UInt8](repeating: 0, count: 12)) == .inconsistent)
        #expect(solver.add(seed: 255, block: [UInt8](repeating: 0, count: 12)) == .inconsistent)
        #expect(solver.add(seed: 0, block: [1, 2, 3]) == .inconsistent)
        #expect(solver.rank == 0)
        #expect(solver.solved() == nil)
    }
}
