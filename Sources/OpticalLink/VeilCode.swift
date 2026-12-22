import Foundation

/// The code behind the hidden signal: one long rateless code over the whole message.
///
/// The message and its checksum are 456 bits. Every symbol carries 128 parities of them, a different set for each of the 32 symbols, and 16
/// more bits that say which symbol it is. No symbol has to be read correctly by itself. The scanner adds up how sure it is of every
/// single parity, over all pictures, and solves for the message as soon as the sum allows: about four good symbols are enough, and many bad
/// ones do as well as a few good ones.
enum VeilFrame {
    static let symbolCount = 32
    static let indexBits = 16
    static let payloadBits = VeilLayout.dataBits - indexBits
    static let messageLength = 53
    static let infoBits = messageLength * 8 + 32
    /// Fewer symbols than this cannot hold the message.
    static let leastSymbols = (infoBits + payloadBits - 1) / payloadBits

    /// What marks each symbol: a biorthogonal code, any two words of which differ in at least half of their places.
    static let marks: [[Float]] = (0..<symbolCount).map { symbol in
        (0..<indexBits).map { place in ((symbol & 15 & place).nonzeroBitCount + (symbol >> 4)) % 2 == 0 ? 1 : -1 }
    }

    /// Which message bits each parity covers: `members[starts[j]..<starts[j + 1]]`.
    ///
    /// Mostly pairs and triples, which soft decoding likes; a few single bits to start from; a few long ones, so that symbols are
    /// independent of each other. Bits are dealt from shuffled decks: each is covered equally often, wherever a scan begins.
    static let graph: (starts: [Int], members: [Int]) = {
        var random = SplitMix64(seed: 0x5261_7465_6C65_7373)
        func shuffled(_ list: [Int]) -> [Int] {
            var list = list
            for index in stride(from: list.count - 1, to: 0, by: -1) { list.swapAt(index, Int(random.next() % UInt64(index + 1))) }
            return list
        }
        let sizes = shuffled([(1, 8), (2, 40), (3, 30), (5, 12), (9, 10)].flatMap { [Int](repeating: $0.0, count: $0.1) })
        var deck: [Int] = [], starts = [0], members: [Int] = []
        for symbol in 0..<symbolCount {
            for bit in 0..<payloadBits {
                var picked: [Int] = []
                while picked.count < sizes[(bit + 7 * symbol) % sizes.count] {
                    if deck.isEmpty { deck = shuffled(Array(0..<infoBits)) }
                    let next = deck.removeLast()
                    if !picked.contains(next) { picked.append(next) }
                }
                members += picked
                starts.append(members.count)
            }
        }
        return (starts, members)
    }()

    static func info(_ message: PairingMessage) -> [Bool] {
        let bytes = Array(message.encoded()[..<messageLength]), sum = crc32(bytes)
        return (bytes + (0..<4).map { UInt8(truncatingIfNeeded: sum >> UInt32(24 - 8 * $0)) })
            .flatMap { byte in (0..<8).map { byte >> UInt8(7 - $0) & 1 == 1 } }
    }

    /// The 144 values (-1 or 1) of one symbol.
    static func encode(_ info: [Bool], symbol: Int) -> [Float] {
        marks[symbol] + (0..<payloadBits).map { bit in
            let parity = symbol * payloadBits + bit
            return graph.members[graph.starts[parity]..<graph.starts[parity + 1]].reduce(false) { $0 != info[$1] } ? 1 : -1
        }
    }

    static func unpack(_ info: [Bool]) -> PairingMessage? {
        guard info.count == infoBits else { return nil }
        let bytes = (0..<(infoBits / 8)).map { index in info[(8 * index)..<(8 * index + 8)].reduce(UInt8(0)) { $0 << 1 | ($1 ? 1 : 0) } }
        var full = Array(bytes[..<messageLength])
        guard crc32(full) == bytes[messageLength...].reduce(UInt32(0), { $0 << 8 | UInt32($1) }) else { return nil }
        // The reserved bytes are not sent; put them and the checksum that covers them back.
        full += [UInt8](repeating: 0, count: PairingMessage.encodedLength - 2 - messageLength)
        let crc = Checksum.crc16(full)
        return try? PairingMessage(decoding: full + [UInt8(crc >> 8), UInt8(crc & 0xFF)])
    }

    static func crc32(_ bytes: some Sequence<UInt8>) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in bytes {
            for shift in stride(from: 7, through: 0, by: -1) {
                let feedback = (crc >> 31 ^ UInt32(byte >> UInt8(shift))) & 1
                crc = crc << 1 ^ (feedback == 1 ? 0x04C1_1DB7 : 0)
            }
        }
        return crc
    }
}

/// Solves for the message from soft parities: message passing first, then ordered statistics, which finishes what short codes leave open.
///
/// The work is bounded whatever comes in, and only an answer with a valid 32-bit checksum is ever returned. At most about 13 000 answers are
/// tried per call, so noise passes the checksum about three times in a million calls, and the message format refuses most of those.
enum VeilSolver {
    private static let rounds = 25
    /// Among this many least certain places, two may be wrong at once.
    private static let doubtful = 160

    /// What each message bit contributes to the checksum, and what an all-zero message gives. The checksum holds when the sum is 0.
    private static let syndrome: (none: UInt32, each: [UInt32]) = {
        func check(_ info: [Bool]) -> UInt32 {
            let bytes = (0..<(VeilFrame.infoBits / 8)).map { index in info[(8 * index)..<(8 * index + 8)].reduce(UInt8(0)) { $0 << 1 | ($1 ? 1 : 0) } }
            return VeilFrame.crc32(bytes[..<VeilFrame.messageLength]) ^ bytes[VeilFrame.messageLength...].reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        }
        let empty = [Bool](repeating: false, count: VeilFrame.infoBits), none = check(empty)
        return (none, empty.indices.map { index in
            var one = empty
            one[index] = true
            return check(one) ^ none
        })
    }()

    /// - Parameter soft: for each of the 32 symbols its 128 parities, positive for 1; empty for a symbol not seen.
    static func solve(_ soft: [[Float]]) -> [Bool]? {
        let count = VeilFrame.infoBits
        guard soft.count == VeilFrame.symbolCount, soft.allSatisfy({ $0.isEmpty || $0.count == VeilFrame.payloadBits }) else { return nil }
        var parities: [Int] = [], seen: [Float] = []
        for (symbol, values) in soft.enumerated() {
            for (bit, value) in values.enumerated() where value != 0 {
                guard value.isFinite else { return nil }
                parities.append(symbol * VeilFrame.payloadBits + bit)
                seen.append(value)
            }
        }
        guard parities.count >= count else { return nil }
        let belief = passMessages(parities, seen)
        guard belief.allSatisfy(\.isFinite) else { return nil }
        let plain = belief.map { $0 > 0 }
        if zip(plain, syndrome.each).reduce(syndrome.none, { $1.0 ? $0 ^ $1.1 : $0 }) == 0 { return plain }
        return orderedStatistics(parities, seen, belief)
    }

    /// Normalised min-sum, one parity after the other. Positive means 1 throughout.
    private static func passMessages(_ parities: [Int], _ seen: [Float]) -> [Float] {
        let (starts, members) = VeilFrame.graph
        var belief = [Float](repeating: 0, count: VeilFrame.infoBits)
        var sent = [Float](repeating: 0, count: parities.reduce(0) { $0 + starts[$1 + 1] - starts[$1] })
        for _ in 0..<rounds {
            var edge = 0
            for (parity, value) in zip(parities, seen) {
                let range = starts[parity]..<starts[parity + 1]
                var least = abs(value), second = Float.greatestFiniteMagnitude, at = -1, odd = value > 0
                for (offset, member) in range.enumerated() {
                    let other = belief[members[member]] - sent[edge + offset], size = abs(other)
                    if other > 0 { odd.toggle() }
                    if size < least { (second, least, at) = (least, size, offset) } else if size < second { second = size }
                }
                for (offset, member) in range.enumerated() {
                    let place = members[member], other = belief[place] - sent[edge + offset]
                    let size = range.count == 1 ? abs(value) : 0.8 * (offset == at ? second : least)
                    let update = odd != (other > 0) ? size : -size
                    belief[place] = other + update
                    sent[edge + offset] = update
                }
                edge += range.count
            }
        }
        return belief
    }

    /// Takes the most certain independent places as true, computes the message from them, and tries flipping one or two of them.
    private static func orderedStatistics(_ parities: [Int], _ seen: [Float], _ belief: [Float]) -> [Bool]? {
        let (starts, members) = VeilFrame.graph, count = VeilFrame.infoBits, words = (count + 63) / 64, stride = 2 * words
        /// A parity, or (below zero) a message bit, with everything known about it.
        var places: [(place: Int, value: Float)] = []
        places.reserveCapacity(parities.count + count)
        for (parity, value) in zip(parities, seen) {
            let range = starts[parity]..<starts[parity + 1]
            var least = Float.greatestFiniteMagnitude, one = false
            for member in range {
                let bit = belief[members[member]]
                least = min(least, abs(bit))
                if bit > 0 { one.toggle() }
            }
            places.append((parity, value + (range.count == 1 ? 0 : 0.8 * (one ? least : -least))))
        }
        for (bit, value) in belief.enumerated() where value != 0 { places.append((-1 - bit, value)) }
        places.sort { abs($0.value) > abs($1.value) }

        // Gauss-Jordan elimination over GF(2). Left half of a row: message bits. Right half: which basis places make them up.
        var table = [UInt64](repeating: 0, count: count * stride), used = [Bool](repeating: false, count: count)
        var basis: [Bool] = []
        table.withUnsafeMutableBufferPointer { table in
            var row = [UInt64](repeating: 0, count: stride)
            for (place, value) in places where basis.count < count {
                for word in row.indices { row[word] = 0 }
                if place < 0 {
                    row[(-1 - place) >> 6] = 1 << UInt64((-1 - place) & 63)
                } else {
                    for member in starts[place]..<starts[place + 1] { row[members[member] >> 6] ^= 1 << UInt64(members[member] & 63) }
                }
                row[words + (basis.count >> 6)] ^= 1 << UInt64(basis.count & 63)
                search: for word in 0..<words {
                    while row[word] != 0 {
                        let column = word << 6 | row[word].trailingZeroBitCount, start = column * stride
                        guard used[column] else {
                            for index in 0..<stride { table[start + index] = row[index] }
                            used[column] = true
                            basis.append(value > 0)
                            break search
                        }
                        for index in word..<stride { row[index] ^= table[start + index] }
                    }
                }
            }
            guard basis.count == count else { return }
            for column in Swift.stride(from: count - 1, through: 0, by: -1) {
                let word = column >> 6, bit = UInt64(1) << UInt64(column & 63), start = column * stride
                for other in 0..<column where table[other * stride + word] & bit != 0 {
                    for index in word..<stride { table[other * stride + index] ^= table[start + index] }
                }
            }
        }
        guard basis.count == count else { return nil }

        // What flipping each basis place does to the checksum. That is all it takes to test a flip.
        var effect = [UInt32](repeating: 0, count: count)
        func eachPlace(of bit: Int, _ body: (Int) -> Void) {
            for word in 0..<words {
                var rest = table[bit * stride + words + word]
                while rest != 0 {
                    body(word << 6 | rest.trailingZeroBitCount)
                    rest &= rest - 1
                }
            }
        }
        for bit in 0..<count { eachPlace(of: bit) { effect[$0] ^= syndrome.each[bit] } }
        let wrong = zip(basis, effect).reduce(syndrome.none) { $1.0 ? $0 ^ $1.1 : $0 }
        if wrong != 0 {
            if let one = effect.lastIndex(of: wrong) {
                basis[one].toggle()
            } else {
                var known: [UInt32: Int] = [:]
                var pair: (Int, Int)?
                for place in (count - doubtful)..<count {
                    if let other = known[wrong ^ effect[place]] {
                        pair = (other, place)
                        break
                    }
                    known[effect[place]] = place
                }
                guard let pair else { return nil }
                basis[pair.0].toggle()
                basis[pair.1].toggle()
            }
        }
        return (0..<count).map { bit in
            var one = false
            eachPlace(of: bit) { if basis[$0] { one.toggle() } }
            return one
        }
    }
}

/// What one picture said: when it was taken, how well the synchronisation pattern showed (its sign alternates from symbol to symbol), and a
/// soft value for each of the 144 bits.
struct VeilLook: Sendable {
    let time: Double
    let sync: Float
    let bits: [Float]
}

/// Adds up looks until the message can be solved. Everything that comes in is untrusted.
///
/// Nothing is thrown away because a picture was poor, and nothing in the message is believed before the checksum over all of it holds.
struct VeilReceiver: Sendable {
    /// Steps of the progress shown while reading.
    static let steps = 9
    /// About eight seconds at 60 pictures a second.
    private static let capacity = 480
    /// The first try after a code was refreshed must not wait for the old code's evidence to fade: look at this many seconds alone, too.
    private static let recent = 1.2

    private var looks: [VeilLook] = []
    private(set) var collected = 0
    private var turn = 0

    mutating func reset() { self = VeilReceiver() }

    /// Forgets the looks since `time`: they turned out not to be of an orb.
    mutating func forget(since time: Double) {
        looks.removeAll { $0.time >= time }
        collected = 0
    }

    /// Adds a look and tries to solve.
    mutating func ingest(_ look: VeilLook) -> PairingMessage? {
        guard look.time.isFinite, look.sync.isFinite, look.bits.count == VeilLayout.dataBits, look.bits.allSatisfy(\.isFinite) else { return nil }
        if let last = looks.last, look.time <= last.time || look.time - last.time > 60 { reset() }
        looks.append(look)
        if looks.count > Self.capacity { looks.removeFirst(looks.count - Self.capacity) }
        guard let all = Evidence(looks[...]) else { return nil }
        collected = max(collected, min(Self.steps - 1, Int(Double(Self.steps) * all.information / (1.15 * Double(VeilFrame.infoBits)))))
        if let message = all.solve() { return message }
        turn += 1
        guard turn % 2 == 0, look.time - looks[0].time > Self.recent * 1.5,
              let start = looks.firstIndex(where: { look.time - $0.time <= Self.recent }) else { return nil }
        return Evidence(looks[start...])?.solve()
    }

    /// Looks sorted into the symbols they show, and added up.
    struct Evidence {
        /// 0...1: how well the signs of the synchronisation pattern keep the beat of the symbols.
        let rhythm: Double
        /// How clearly the marks name the symbols, in standard deviations of what noise would give.
        private(set) var certainty = 0.0
        /// Bits of information collected, roughly.
        let information: Double
        private var sums = [[Float]](repeating: [], count: VeilFrame.symbolCount)
        /// Symbols the first slot may be, the likeliest first.
        private var starts: [Int] = []

        init?(_ looks: ArraySlice<VeilLook>) {
            guard let first = looks.first else { return nil }
            guard let beat = Beat(looks.map { ($0.time - first.time, Double($0.sync)) }) else { return nil }
            rhythm = beat.strength
            var quality = [Double](repeating: 0, count: VeilFrame.symbolCount), weights = [Float](repeating: 0, count: VeilFrame.symbolCount)
            for look in looks {
                let energy = look.bits.reduce(Float(0)) { $0 + $1 * $1 }
                guard energy > 0, energy.isFinite else { continue }
                // The sign says whether the slot is even or odd, so the time only has to tell neighbours of the same kind apart.
                let sync = look.sync - Float(beat.level)
                let place = VeilTransmitter.symbolRate * (look.time - first.time) - beat.phase, odd = sync > 0 ? 0.0 : 1.0
                let slot = (Int(2 * ((place - odd) / 2).rounded() + odd) % VeilFrame.symbolCount + VeilFrame.symbolCount) % VeilFrame.symbolCount
                // A look in the middle of a change shows two symbols at once, and its pattern nearly nothing.
                let clear = min(0.9, abs(sync)), trust = clear / (1 - clear * clear)
                let scale = trust / (energy / Float(look.bits.count)).squareRoot()
                if sums[slot].isEmpty { sums[slot] = [Float](repeating: 0, count: VeilLayout.dataBits) }
                for bit in look.bits.indices { sums[slot][bit] += scale * look.bits[bit] }
                quality[slot] += Double(clear * trust)
                weights[slot] += trust
            }
            information = quality.reduce(0) { $0 + min(1, 0.5 * log2(1 + $1)) } * Double(VeilFrame.payloadBits)
            removeStanding(weights)

            var energy: Float = 0
            for sum in sums { for value in sum.prefix(VeilFrame.indexBits) { energy += value * value } }
            guard energy > 0 else { return }
            var scores: [(start: Int, score: Double)] = []
            for start in stride(from: 0, to: VeilFrame.symbolCount, by: 2) {
                var score: Float = 0
                for (slot, sum) in sums.enumerated() where !sum.isEmpty {
                    let mark = VeilFrame.marks[(slot + start) % VeilFrame.symbolCount]
                    for bit in mark.indices { score += mark[bit] * sum[bit] }
                }
                scores.append((start, Double(score / energy.squareRoot())))
            }
            scores.sort { $0.score > $1.score }
            certainty = scores[0].score
            starts = scores.prefix(2).filter { $0.score > 2.5 && $0.score > scores[0].score - 1.5 }.map(\.start)
        }

        /// Takes off what does not change from symbol to symbol. The signal does; stripes, stains and the picture's own colours do not.
        ///
        /// An average over a few symbols is partly signal, so only the part of it that goes beyond chance is taken: nothing in a clean picture.
        private mutating func removeStanding(_ weights: [Float]) {
            let total = weights.reduce(0, +), squares = weights.reduce(0) { $0 + $1 * $1 }
            guard squares > 0 else { return }
            let count = total * total / squares
            guard count > 2.5 else { return }
            let slots = weights.indices.filter { weights[$0] > 0 }
            var average = [Float](repeating: 0, count: VeilLayout.dataBits), standing: Float = 0, spread: Float = 0
            for bit in average.indices {
                for slot in slots { average[bit] += sums[slot][bit] / total }
                standing += average[bit] * average[bit]
                for slot in slots {
                    let gap = sums[slot][bit] / weights[slot] - average[bit]
                    spread += weights[slot] / total * gap * gap
                }
            }
            guard standing > 0 else { return }
            let share = 1 - spread / (count - 1) / standing
            guard share > 0 else { return }
            for slot in slots { for bit in average.indices { sums[slot][bit] -= weights[slot] * share * average[bit] } }
        }

        func solve() -> PairingMessage? {
            guard sums.count(where: { !$0.isEmpty }) >= VeilFrame.leastSymbols else { return nil }
            for start in starts {
                var soft = [[Float]](repeating: [], count: VeilFrame.symbolCount)
                for (slot, sum) in sums.enumerated() where !sum.isEmpty {
                    soft[(slot + start) % VeilFrame.symbolCount] = Array(sum[VeilFrame.indexBits...])
                }
                if let message = VeilSolver.solve(soft).flatMap(VeilFrame.unpack) { return message }
            }
            return nil
        }
    }
}

/// The wave in a series of synchronisation values. Their sign turns over with every symbol, so it has half the symbol rate; its phase tells
/// where the symbols begin.
struct Beat {
    /// What stays the same all the time: not signal.
    let level: Double
    /// Middle of the first even symbol, in symbols after time 0.
    let phase: Double
    let amplitude: Double
    /// 0...1: how much of what changes is this wave.
    let strength: Double

    init?(_ series: [(time: Double, value: Double)]) {
        // Least squares for level + p cos + q sin. The level is held back a little: a few values of one sign are the start of a wave.
        var m = [[2.0, 0, 0, 0], [0, 1e-6, 0, 0], [0, 0, 1e-6, 0]]
        for (time, value) in series {
            let angle = .pi * VeilTransmitter.symbolRate * time, row = [1, cos(angle), sin(angle), value]
            for i in 0..<3 { for j in 0..<4 { m[i][j] += row[i] * row[j] } }
        }
        for i in 0..<3 {
            guard m[i][i] > 1e-12 else { return nil }
            for k in 0..<3 where k != i {
                let factor = m[k][i] / m[i][i]
                for j in i..<4 { m[k][j] -= factor * m[i][j] }
            }
        }
        let level = m[0][3] / m[0][0], p = m[1][3] / m[1][1], q = m[2][3] / m[2][2]
        var total = 0.0, left = 0.0
        for (time, value) in series {
            let angle = .pi * VeilTransmitter.symbolRate * time, rest = value - level - p * cos(angle) - q * sin(angle)
            total += (value - level) * (value - level)
            left += rest * rest
        }
        guard total > 0, level.isFinite, p.isFinite, q.isFinite else { return nil }
        self.level = level
        amplitude = (p * p + q * q).squareRoot()
        phase = atan2(q, p) / .pi
        strength = max(0, 1 - left / total).squareRoot()
    }
}
