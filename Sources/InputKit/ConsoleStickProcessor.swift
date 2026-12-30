import Foundation

/// Converts raw analog stick vectors into dead-zone-filtered, curve-shaped vectors.
public enum StickProcessor {
    /// Applies radial clamping (to unit circle), radial dead zone, rescaling to `0...1`, and power response curve.
    /// Non-finite inputs return `.zero`.
    public static func shape(_ raw: StickVector, deadZone: Double, curve: Double) -> StickVector {
        guard raw.x.isFinite, raw.y.isFinite else { return .zero }
        let dz = ConsoleLayoutSettings.clamp(deadZone, to: ConsoleProfile.deadZoneRange, fallback: 0.15)
        let exponent = ConsoleLayoutSettings.clamp(curve, to: ConsoleProfile.curveRange, fallback: 1.6)
        let magnitude = hypot(raw.x, raw.y)
        guard magnitude > dz else { return .zero }
        let clampedMag = min(magnitude, 1.0)
        let normalized = min(max((clampedMag - dz) / (1.0 - dz), 0.0), 1.0)
        let shaped = pow(normalized, exponent)
        let scale = shaped / magnitude
        return StickVector(x: raw.x * scale, y: raw.y * scale)
    }
}

/// Converts a shaped 2D stick vector into digital axis states (`-1`, `0`, `+1`) with hysteresis so keys do not chatter near the threshold.
/// Diagonals engage both `x` and `y` independently (holding two keys at once).
public struct AxisHysteresis: Sendable, Equatable {
    public var engageThreshold: Double
    public var releaseThreshold: Double

    /// `-1` (left), `0` (neutral), `+1` (right).
    public private(set) var xState: Int = 0
    /// `-1` (down), `0` (neutral), `+1` (up).
    public private(set) var yState: Int = 0

    public init(engageThreshold: Double = 0.45, releaseThreshold: Double = 0.30) {
        self.engageThreshold = engageThreshold
        self.releaseThreshold = min(releaseThreshold, engageThreshold)
    }

    public mutating func update(_ vector: StickVector) -> (x: Int, y: Int) {
        xState = step(current: xState, value: vector.x)
        yState = step(current: yState, value: vector.y)
        return (xState, yState)
    }

    public mutating func reset() {
        xState = 0
        yState = 0
    }

    private func step(current: Int, value: Double) -> Int {
        guard value.isFinite else { return 0 }
        switch current {
        case 1:
            if value <= -engageThreshold { return -1 }
            return value <= releaseThreshold ? 0 : 1
        case -1:
            if value >= engageThreshold { return 1 }
            return value >= -releaseThreshold ? 0 : -1
        default:
            if value >= engageThreshold { return 1 }
            if value <= -engageThreshold { return -1 }
            return 0
        }
    }
}
