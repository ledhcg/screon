/// Arithmetic in GF(2^8) with the primitive polynomial x^8 + x^4 + x^3 + x^2 + 1 (0x11D) and generator 2.
///
/// This is the field QR codes use, which gives the Reed-Solomon code below published known-answer vectors to test against.
enum GF256 {
    /// `exp[i] = 2^i`. Twice the period long so a sum of two logarithms indexes it without a modulo.
    static let exp: [UInt8] = {
        var table = [UInt8](repeating: 0, count: 510)
        var value = 1
        for index in 0..<255 {
            table[index] = UInt8(value)
            table[index + 255] = UInt8(value)
            value <<= 1
            if value & 0x100 != 0 { value ^= 0x11D }
        }
        return table
    }()

    static let log: [UInt8] = {
        var table = [UInt8](repeating: 0, count: 256)
        for index in 0..<255 { table[Int(exp[index])] = UInt8(index) }
        return table
    }()

    @inline(__always)
    static func multiply(_ a: UInt8, _ b: UInt8) -> UInt8 {
        if a == 0 || b == 0 { return 0 }
        return exp[Int(log[Int(a)]) + Int(log[Int(b)])]
    }

    /// `a / b`. The caller guarantees `b != 0`; a zero divisor returns 0 instead of trapping, because the operands come from a camera.
    @inline(__always)
    static func divide(_ a: UInt8, _ b: UInt8) -> UInt8 {
        if a == 0 || b == 0 { return 0 }
        return exp[Int(log[Int(a)]) + 255 - Int(log[Int(b)])]
    }

    /// `2^power`, for any integer power.
    @inline(__always)
    static func powerOfTwo(_ power: Int) -> UInt8 {
        exp[((power % 255) + 255) % 255]
    }

    /// Multiplicative inverse. The caller guarantees `a != 0`.
    @inline(__always)
    static func inverse(_ a: UInt8) -> UInt8 {
        exp[255 - Int(log[Int(a)])]
    }
}
