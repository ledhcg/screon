/// The classic rate 1/2, constraint length 7 convolutional code (generators 171 and 133 octal) with a zero tail, decoded by the Viterbi
/// algorithm from soft values: a bit seen faintly counts for little instead of being guessed.
enum Convolution {
    private static let states = 64
    static let tail = 6
    /// The two output values for each `state << 1 | input`.
    private static let output: [(Float, Float)] = (0..<128).map { word in
        ((word & 0o171).nonzeroBitCount & 1 == 1 ? 1 : -1, (word & 0o133).nonzeroBitCount & 1 == 1 ? 1 : -1)
    }

    static func encode(_ bits: [Bool]) -> [Float] {
        var word = 0
        var result: [Float] = []
        result.reserveCapacity((bits.count + tail) * 2)
        for bit in bits + [Bool](repeating: false, count: tail) {
            word = (word << 1 | (bit ? 1 : 0)) & 127
            result.append(output[word].0)
            result.append(output[word].1)
        }
        return result
    }

    /// The likeliest `count` bits for `soft` (positive means 1). Any input gives some answer; the checksum decides whether it is one.
    static func decode(_ soft: [Float], count: Int) -> [Bool] {
        let steps = count + tail
        precondition(soft.count == steps * 2)
        let never = -Float.greatestFiniteMagnitude
        var metric = [Float](repeating: never, count: states), next = metric
        metric[0] = 0
        var origin = [UInt8](repeating: 0, count: steps * states)
        for step in 0..<steps {
            for index in next.indices { next[index] = never }
            for state in 0..<states where metric[state] > never {
                for input in 0...(step < count ? 1 : 0) {
                    let word = state << 1 | input, target = word & 63
                    let value = metric[state] + soft[2 * step] * output[word].0 + soft[2 * step + 1] * output[word].1
                    if value > next[target] {
                        next[target] = value
                        origin[step * states + target] = UInt8(state)
                    }
                }
            }
            swap(&metric, &next)
        }
        var state = 0
        var bits = [Bool](repeating: false, count: steps)
        for step in stride(from: steps - 1, through: 0, by: -1) {
            bits[step] = state & 1 == 1
            state = Int(origin[step * states + state])
        }
        return Array(bits[..<count])
    }
}

/// One symbol of the hidden signal: `seed (6 bits) | block (48) | CRC-12 (12)`, coded into 144 bits.
///
/// The 53 meaningful bytes of a pairing message and one check byte make nine blocks. Each symbol carries the XOR of the blocks its seed
/// names, so any nine independent symbols rebuild the message, whichever ones the camera missed.
enum VeilFrame {
    static let blockLength = 6
    static let sourceBlocks = 9
    static let seedCount = 63
    private static let messageLength = 53
    private static let infoBits = 66
    /// How much the soft values must look like the codeword found in them. Noise that slips past the checksum does not.
    private static let agreementFloor: Float = 0.42

    struct Decoded: Equatable, Sendable {
        let seed: UInt8
        let block: [UInt8]
    }

    static func encode(seed: UInt8, block: [UInt8]) -> [Float] {
        var bits: [Bool] = []
        bits.reserveCapacity(infoBits)
        func put(_ value: UInt16, _ count: Int) {
            for shift in stride(from: count - 1, through: 0, by: -1) { bits.append(value >> UInt16(shift) & 1 == 1) }
        }
        put(UInt16(seed), 6)
        for byte in block { put(UInt16(byte), 8) }
        put(crc12([seed] + block), 12)
        return Convolution.encode(bits)
    }

    static func decode(_ soft: [Float]) -> Decoded? {
        guard soft.count == VeilLayout.dataBits, soft.allSatisfy(\.isFinite) else { return nil }
        let bits = Convolution.decode(soft, count: infoBits)
        func take(_ start: Int, _ count: Int) -> UInt16 { bits[start..<(start + count)].reduce(0) { $0 << 1 | ($1 ? 1 : 0) } }
        let seed = UInt8(take(0, 6)), block = (0..<blockLength).map { UInt8(take(6 + 8 * $0, 8)) }
        guard Int(seed) < seedCount, take(54, 12) == crc12([seed] + block) else { return nil }
        var product: Float = 0, energy: Float = 0
        for (clean, seen) in zip(encode(seed: seed, block: block), soft) {
            product += clean * seen
            energy += seen * seen
        }
        guard energy > 0, product / (energy * Float(soft.count)).squareRoot() > agreementFloor else { return nil }
        return Decoded(seed: seed, block: block)
    }

    /// Source blocks per seed (bit i = block i): the nine plain blocks, then mixtures of three to six.
    static let subsets: [UInt16] = {
        var list = (0..<sourceBlocks).map { UInt16(1) << UInt16($0) }
        var random = SplitMix64(seed: 0x466F_756E_7461_696E)
        while list.count < seedCount {
            let subset = UInt16(truncatingIfNeeded: random.next()) & 0x1FF
            if (3...6).contains(subset.nonzeroBitCount), !list.contains(subset) { list.append(subset) }
        }
        return list
    }()

    static func pack(_ message: PairingMessage) -> [UInt8] {
        let bytes = Array(message.encoded()[..<messageLength])
        return bytes + [UInt8(truncatingIfNeeded: Checksum.crc16(bytes))]
    }

    static func unpack(_ bytes: [UInt8]) -> PairingMessage? {
        guard bytes.count == messageLength + 1 else { return nil }
        var full = Array(bytes[..<messageLength])
        guard UInt8(truncatingIfNeeded: Checksum.crc16(full)) == bytes[messageLength] else { return nil }
        // The reserved bytes are not sent; put them and the checksum that covers them back.
        full += [UInt8](repeating: 0, count: PairingMessage.encodedLength - 2 - messageLength)
        let crc = Checksum.crc16(full)
        return try? PairingMessage(decoding: full + [UInt8(crc >> 8), UInt8(crc & 0xFF)])
    }

    static func crc12(_ bytes: [UInt8]) -> UInt16 {
        var crc: UInt16 = 0xABC
        for byte in bytes {
            for shift in stride(from: 7, through: 0, by: -1) {
                let feedback = (crc >> 11 ^ UInt16(byte >> UInt8(shift))) & 1
                crc = crc << 1 & 0xFFF
                if feedback == 1 { crc ^= 0x80F }
            }
        }
        return crc
    }
}

/// Collects symbols until the message can be rebuilt (Gaussian elimination over GF(2)). Everything that comes in is untrusted.
struct VeilReceiver: Sendable {
    enum Event: Equatable, Sendable { case progress, repeated, rejected, complete(PairingMessage) }

    /// `rows[i]` has its lowest set bit at position i.
    private var rows = [(subset: UInt16, block: [UInt8])?](repeating: nil, count: VeilFrame.sourceBlocks)

    var collected: Int { rows.reduce(0) { $0 + ($1 == nil ? 0 : 1) } }

    mutating func reset() { self = VeilReceiver() }

    mutating func ingest(_ frame: VeilFrame.Decoded) -> Event {
        guard Int(frame.seed) < VeilFrame.seedCount, frame.block.count == VeilFrame.blockLength else { return .rejected }
        var subset = VeilFrame.subsets[Int(frame.seed)], block = frame.block
        for index in 0..<VeilFrame.sourceBlocks where subset >> UInt16(index) & 1 == 1 {
            guard let row = rows[index] else {
                rows[index] = (subset, block)
                guard collected == VeilFrame.sourceBlocks else { return .progress }
                if let message = solved().flatMap(VeilFrame.unpack) { return .complete(message) }
                reset()
                return .rejected
            }
            subset ^= row.subset
            for byte in block.indices { block[byte] ^= row.block[byte] }
        }
        if block.allSatisfy({ $0 == 0 }) { return .repeated }
        reset() // contradicts what was read before: one of them was wrong, and there is no telling which
        return .rejected
    }

    private func solved() -> [UInt8]? {
        var blocks = [[UInt8]?](repeating: nil, count: VeilFrame.sourceBlocks)
        for index in stride(from: VeilFrame.sourceBlocks - 1, through: 0, by: -1) {
            guard let row = rows[index] else { return nil }
            var block = row.block
            for other in (index + 1)..<VeilFrame.sourceBlocks where row.subset >> UInt16(other) & 1 == 1 {
                guard let known = blocks[other] else { return nil }
                for byte in block.indices { block[byte] ^= known[byte] }
            }
            blocks[index] = block
        }
        return blocks.flatMap { $0 ?? [] }
    }
}
