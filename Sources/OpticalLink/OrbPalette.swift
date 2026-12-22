/// The colours an orb can wear. All values are linear light. Every palette keeps red and green in every colour, because the hidden signal
/// lives in the balance between the two.
public enum OrbPalette: Int, CaseIterable, Sendable, Codable {
    case glacierGold, aurora, ember, moonstone, nebula, jade

    public var colors: OrbColors {
        switch self {
        case .glacierGold:
            OrbColors(dust: SIMD3(0.34, 0.62, 0.72), shell: SIMD3(0.16, 0.72, 0.95), ridge: SIMD3(0.10, 0.80, 1), accent: SIMD3(1, 0.66, 0.30))
        case .aurora:
            OrbColors(dust: SIMD3(0.30, 0.70, 0.56), shell: SIMD3(0.17, 0.74, 0.50), ridge: SIMD3(0.30, 1, 0.55), accent: SIMD3(0.56, 0.38, 1))
        case .ember:
            OrbColors(dust: SIMD3(0.72, 0.42, 0.26), shell: SIMD3(0.90, 0.36, 0.13), ridge: SIMD3(1, 0.60, 0.17), accent: SIMD3(1, 0.27, 0.24))
        case .moonstone:
            OrbColors(dust: SIMD3(0.44, 0.52, 0.70), shell: SIMD3(0.42, 0.56, 0.84), ridge: SIMD3(0.72, 0.84, 1), accent: SIMD3(0.88, 0.70, 0.46))
        case .nebula:
            OrbColors(dust: SIMD3(0.460, 0.3979474, 0.660), shell: SIMD3(0.515, 0.3152768, 0.885), ridge: SIMD3(0.845, 0.3747232, 0.935), accent: SIMD3(0.275, 0.6652768, 0.875))
        case .jade:
            OrbColors(dust: SIMD3(0.36, 0.64, 0.42), shell: SIMD3(0.255, 0.6806222, 0.390), ridge: SIMD3(0.440, 0.9840716, 0.460), accent: SIMD3(0.850, 0.8389010, 0.240))
        }
    }
}

/// One set of colours, or a mixture on the way from one palette to the next.
public struct OrbColors: Sendable, Equatable {
    public var dust, shell, ridge, accent: SIMD3<Float>

    public init(dust: SIMD3<Float>, shell: SIMD3<Float>, ridge: SIMD3<Float>, accent: SIMD3<Float>) {
        self.dust = dust
        self.shell = shell
        self.ridge = ridge
        self.accent = accent
    }

    /// `amount` 0 is `self`, 1 is `other`.
    public func mixed(with other: OrbColors, _ amount: Float) -> OrbColors {
        func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>) -> SIMD3<Float> { a + (b - a) * amount }
        return OrbColors(
            dust: mix(dust, other.dust), shell: mix(shell, other.shell), ridge: mix(ridge, other.ridge), accent: mix(accent, other.accent)
        )
    }
}

extension PairingMessage {
    /// The colours this code is shown in. They follow from the public rendezvous name, so both devices agree without sending anything.
    public var palette: OrbPalette {
        OrbPalette.allCases[Int(rendezvous.last ?? 0) % OrbPalette.allCases.count]
    }

    /// `rendezvous` with the smallest change that makes its code wear `palette`. The name stays random in all other respects.
    public static func rendezvous(_ rendezvous: [UInt8], wearing palette: OrbPalette) -> [UInt8] {
        guard let last = rendezvous.last else { return rendezvous }
        let count = OrbPalette.allCases.count
        var value = Int(last) / count * count + palette.rawValue
        if value > 255 { value -= count }
        return rendezvous.dropLast() + [UInt8(value)]
    }
}
