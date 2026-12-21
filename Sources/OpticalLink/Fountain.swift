/// A small fountain code over the five 12-byte blocks of a pairing message.
///
/// Every frame carries the XOR of a subset of the source blocks; the frame's seed names the subset. A scanner that misses frames
/// does not wait for the same ones to come round again: any five frames whose subsets are linearly independent rebuild the message.
/// The first five seeds are the plain blocks, so a clean scan finishes in five frames.
enum Fountain {
    static let sourceBlocks = 5
    static let seedCount = 31

    /// Subset of source blocks (bit i = block i) for each seed: singles, everything, then pairs, triples and quads interleaved.
    static let subsets: [UInt8] = [
        1, 2, 4, 8, 16, 31, 3, 12, 17, 6, 24, 7, 28, 19, 14, 25,
        5, 10, 20, 9, 18, 21, 11, 22, 13, 26, 15, 30, 29, 27, 23,
    ]

    static func block(seed: UInt8, source: [[UInt8]]) -> [UInt8] {
        let subset = subsets[Int(seed)]
        var block = [UInt8](repeating: 0, count: HaloFrame.blockLength)
        for index in 0..<sourceBlocks where subset & (1 << UInt8(index)) != 0 {
            for byte in 0..<HaloFrame.blockLength { block[byte] ^= source[index][byte] }
        }
        return block
    }

    /// Incremental Gaussian elimination over GF(2).
    struct Solver: Sendable {
        enum Outcome: Equatable, Sendable {
            /// A new independent combination.
            case useful
            /// Already implied by what was received.
            case redundant
            /// Contradicts what was received: one of the accepted frames was wrong.
            case inconsistent
        }

        /// `rows[i]` has its lowest set bit at position i.
        private var rows = [(subset: UInt8, block: [UInt8])?](repeating: nil, count: Fountain.sourceBlocks)

        var rank: Int { rows.reduce(0) { $0 + ($1 == nil ? 0 : 1) } }

        mutating func add(seed: UInt8, block: [UInt8]) -> Outcome {
            guard Int(seed) < Fountain.seedCount, block.count == HaloFrame.blockLength else { return .inconsistent }
            var subset = Fountain.subsets[Int(seed)]
            var block = block
            for index in 0..<Fountain.sourceBlocks where subset & (1 << UInt8(index)) != 0 {
                guard let row = rows[index] else {
                    rows[index] = (subset, block)
                    return .useful
                }
                subset ^= row.subset
                for byte in block.indices { block[byte] ^= row.block[byte] }
            }
            return block.allSatisfy { $0 == 0 } ? .redundant : .inconsistent
        }

        /// The five source blocks joined, once the rank is full.
        func solved() -> [UInt8]? {
            var resolved = [[UInt8]?](repeating: nil, count: Fountain.sourceBlocks)
            // Back-substitute from the last row: row i only mentions blocks i and above.
            for index in stride(from: Fountain.sourceBlocks - 1, through: 0, by: -1) {
                guard let row = rows[index] else { return nil }
                var block = row.block
                for other in (index + 1)..<Fountain.sourceBlocks where row.subset & (1 << UInt8(other)) != 0 {
                    guard let known = resolved[other] else { return nil }
                    for byte in block.indices { block[byte] ^= known[byte] }
                }
                resolved[index] = block
            }
            return resolved.flatMap { $0 ?? [] }
        }
    }
}
