/// Systematic Reed-Solomon code over GF(256), first consecutive root 2^0, with errors-and-erasures decoding.
///
/// With `p` parity bytes it repairs `e` erased bytes (positions known to be unreliable) plus `t` wrong bytes at unknown positions
/// whenever `e + 2t <= p`. Polynomials are stored highest degree first.
struct ReedSolomon: Sendable {
    enum Failure: Error, Equatable {
        /// The word has more damage than the code can repair, or the input is not a valid word for this code.
        case uncorrectable
    }

    let parityCount: Int
    private let generator: [UInt8]

    /// - Parameter parityCount: 1...254.
    init(parityCount: Int) {
        precondition((1...254).contains(parityCount), "parity count is a compile-time constant of the format")
        self.parityCount = parityCount
        var polynomial: [UInt8] = [1]
        for root in 0..<parityCount {
            polynomial = Self.multiply(polynomial, [1, GF256.powerOfTwo(root)])
        }
        generator = polynomial
    }

    /// The parity bytes to append to `data`.
    func parity(for data: [UInt8]) -> [UInt8] {
        var remainder = data + [UInt8](repeating: 0, count: parityCount)
        for index in data.indices {
            let coefficient = remainder[index]
            if coefficient == 0 { continue }
            for term in 1..<generator.count {
                remainder[index + term] ^= GF256.multiply(generator[term], coefficient)
            }
        }
        return Array(remainder[data.count...])
    }

    /// Repairs a received word (data followed by parity) and returns the whole corrected word.
    ///
    /// - Parameter erasures: indices into `word` that the receiver already distrusts. Out-of-range or repeated indices are rejected.
    func correct(_ word: [UInt8], erasures: [Int] = []) throws(Failure) -> [UInt8] {
        let length = word.count
        guard length > parityCount, length <= 255, erasures.count <= parityCount else { throw .uncorrectable }
        var seen = [Bool](repeating: false, count: length)
        for position in erasures {
            guard position >= 0, position < length, !seen[position] else { throw .uncorrectable }
            seen[position] = true
        }
        var message = word
        for position in erasures { message[position] = 0 }

        let syndromes = self.syndromes(of: message)
        if syndromes.allSatisfy({ $0 == 0 }) { return message }

        // Forney syndromes: remove the influence of the known erasures so Berlekamp-Massey only has to find the unknown errors.
        var forney = syndromes
        for position in erasures {
            let x = GF256.powerOfTwo(length - 1 - position)
            for index in 0..<(forney.count - 1) {
                forney[index] = GF256.multiply(forney[index], x) ^ forney[index + 1]
            }
        }
        let locator = try errorLocator(forney, erasureCount: erasures.count)
        let errors = try errorPositions(locator: locator, length: length)
        for position in errors where seen[position] { throw .uncorrectable }

        let corrected = try applyCorrections(to: message, syndromes: syndromes, positions: erasures + errors)
        guard self.syndromes(of: corrected).allSatisfy({ $0 == 0 }) else { throw .uncorrectable }
        return corrected
    }

    // MARK: Decoding steps

    private func syndromes(of word: [UInt8]) -> [UInt8] {
        (0..<parityCount).map { Self.evaluate(word, at: GF256.powerOfTwo($0)) }
    }

    /// Berlekamp-Massey on the Forney syndromes. Returns the error locator, highest degree first.
    private func errorLocator(_ syndromes: [UInt8], erasureCount: Int) throws(Failure) -> [UInt8] {
        var locator: [UInt8] = [1]
        var previous: [UInt8] = [1]
        for step in 0..<(parityCount - erasureCount) {
            var delta = syndromes[step]
            for term in 1..<locator.count {
                guard step - term >= 0 else { break }
                delta ^= GF256.multiply(locator[locator.count - 1 - term], syndromes[step - term])
            }
            previous.append(0)
            if delta != 0 {
                if previous.count > locator.count {
                    let scaled = Self.scale(previous, by: delta)
                    previous = Self.scale(locator, by: GF256.inverse(delta))
                    locator = scaled
                }
                locator = Self.add(locator, Self.scale(previous, by: delta))
            }
        }
        while let first = locator.first, first == 0 { locator.removeFirst() }
        let errorCount = locator.count - 1
        guard errorCount >= 0, errorCount * 2 + erasureCount <= parityCount else { throw .uncorrectable }
        return locator
    }

    /// Chien search: the roots of the locator give the error positions.
    private func errorPositions(locator: [UInt8], length: Int) throws(Failure) -> [Int] {
        let errorCount = locator.count - 1
        if errorCount == 0 { return [] }
        let reversed = Array(locator.reversed())
        var positions: [Int] = []
        for power in 0..<length where Self.evaluate(reversed, at: GF256.powerOfTwo(power)) == 0 {
            positions.append(length - 1 - power)
        }
        guard positions.count == errorCount else { throw .uncorrectable }
        return positions
    }

    /// Forney algorithm: computes the magnitude of every erasure and error and applies it.
    private func applyCorrections(to word: [UInt8], syndromes: [UInt8], positions: [Int]) throws(Failure) -> [UInt8] {
        if positions.isEmpty { return word }
        let coefficientPositions = positions.map { word.count - 1 - $0 }
        var locator: [UInt8] = [1]
        for power in coefficientPositions {
            locator = Self.multiply(locator, [GF256.powerOfTwo(power), 1])
        }
        // Evaluator = (S(x) * locator(x)) mod x^(count + 1), with S(x) lowest syndrome in the constant term.
        let syndromePolynomial = Array(syndromes.reversed()) + [0]
        let product = Self.multiply(syndromePolynomial, locator)
        let evaluator = Array(product.suffix(positions.count + 1))

        var corrected = word
        let roots = coefficientPositions.map { GF256.powerOfTwo($0) }
        for (index, root) in roots.enumerated() {
            let rootInverse = GF256.inverse(root)
            var derivative: UInt8 = 1
            for (other, otherRoot) in roots.enumerated() where other != index {
                derivative = GF256.multiply(derivative, 1 ^ GF256.multiply(rootInverse, otherRoot))
            }
            guard derivative != 0 else { throw .uncorrectable }
            let numerator = GF256.multiply(root, Self.evaluate(evaluator, at: rootInverse))
            corrected[positions[index]] ^= GF256.divide(numerator, derivative)
        }
        return corrected
    }

    // MARK: Polynomials (highest degree first)

    private static func multiply(_ p: [UInt8], _ q: [UInt8]) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: p.count + q.count - 1)
        for (i, a) in p.enumerated() where a != 0 {
            for (j, b) in q.enumerated() {
                result[i + j] ^= GF256.multiply(a, b)
            }
        }
        return result
    }

    private static func scale(_ p: [UInt8], by factor: UInt8) -> [UInt8] {
        p.map { GF256.multiply($0, factor) }
    }

    private static func add(_ p: [UInt8], _ q: [UInt8]) -> [UInt8] {
        var result = [UInt8](repeating: 0, count: max(p.count, q.count))
        for (index, value) in p.enumerated() { result[index + result.count - p.count] = value }
        for (index, value) in q.enumerated() { result[index + result.count - q.count] ^= value }
        return result
    }

    private static func evaluate(_ p: [UInt8], at x: UInt8) -> UInt8 {
        var result: UInt8 = 0
        for coefficient in p { result = GF256.multiply(result, x) ^ coefficient }
        return result
    }
}
