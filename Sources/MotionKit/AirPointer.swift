import Foundation
import simd

/// Turns the rotation of a phone held in the hand, or of a Watch on the arm, into pointer movement ("air mouse"). Pure: readings and time are passed in.
///
/// Turning is measured around the vertical and tipping around the screen's right edge laid level, both found from gravity. So the pointer
/// goes where the hand goes whether the phone points forward like a remote control or stands upright, and when it leans to one side.
/// Rolling the phone around the direction it points in moves nothing.
public struct AirPointer: Sendable {
    /// Multiplies the distance. 1 crosses a 1920 pixel wide screen in about 40 degrees at a normal pace.
    public var sensitivity = 1.0
    /// The direction of the screen's right edge in the axes of the device: x in portrait, y or -y in landscape.
    public var screenRight = SIMD3<Double>(1, 0, 0)

    /// On the wrist: the direction of the hand in the axes of the Watch, x or -x. The level right edge then follows from it, because a wrist rolls
    /// freely around the forearm. `nil` for something held like a phone.
    public var forward: SIMD3<Double>?
    /// The arm hangs down, so it is not pointing at anything. Begins at about 58 degrees and ends at 44, to not flicker at the edge.
    public private(set) var isPointingDown = false

    /// Pixels per radian on a screen `referenceWidth` pixels wide.
    static let pixelsPerRadian = 1600.0
    public static let referenceWidth = 1920.0
    /// Turning slower than this (rad/s) is a hand that shakes, not one that points.
    static let deadZone = 0.035
    /// A longer gap between readings (seconds) counts as this much, so a stall does not make the pointer jump.
    static let longestStep = 0.05

    private var filtered = SIMD2<Double>.zero
    private var levelRight: SIMD3<Double>?

    public init() {}

    /// Forgets the movement so far. Call it whenever aiming starts, or the pointer carries on from the last time.
    public mutating func reset() {
        filtered = .zero
        levelRight = nil
        isPointingDown = false
    }

    /// - Parameters:
    ///   - rotation: rotation rate around the device's axes, rad/s.
    ///   - gravity: direction of gravity in the device's axes.
    ///   - dt: seconds since the previous reading.
    /// - Returns: pixels to move on a screen `referenceWidth` wide, x to the right and y down.
    public mutating func delta(rotation: SIMD3<Double>, gravity: SIMD3<Double>, dt: Double) -> SIMD2<Double> {
        let inputs = [rotation.x, rotation.y, rotation.z, gravity.x, gravity.y, gravity.z, dt, sensitivity]
        guard inputs.allSatisfy(\.isFinite), simd_length(gravity) > 0.1, dt > 0 else { return .zero }
        let dt = min(dt, Self.longestStep)
        let up = -simd_normalize(gravity)
        if let forward { isPointingDown = -simd_dot(up, forward) > (isPointingDown ? 0.7 : 0.85) }
        // Lying on its side the phone has no level right edge, and neither has an arm that points straight up or down: keep the last one.
        let level = forward.map { simd_cross($0, up) } ?? screenRight - up * simd_dot(screenRight, up)
        if simd_length(level) > 0.25 { levelRight = simd_normalize(level) }
        guard let right = levelRight else { return .zero }

        let raw = SIMD2(-simd_dot(rotation, up), -simd_dot(rotation, right))
        // Slow movement is smoothed more, against trembling; fast movement less, against lag. The filtered speed counts too, so the pointer
        // stops with the hand instead of drifting on.
        let cutoff = 1.5 + 14 * max(simd_length(raw), simd_length(filtered))
        filtered += (raw - filtered) * (1 - exp(-2 * .pi * cutoff * dt))

        let speed = simd_length(filtered)
        guard speed > Self.deadZone else { return .zero }
        let effective = (speed - Self.deadZone) / speed
        // Below about 0.3 rad/s the pointer slows down further, to hit small targets.
        let acceleration = (0.5 + min(speed, 3) * 0.7) * min(1, 0.55 + speed * 1.5)
        return filtered * (effective * acceleration * sensitivity * Self.pixelsPerRadian * dt)
    }
}

/// How far the pointer goes for the same turn of the hand.
public enum AirSpeed: String, Sendable, CaseIterable {
    case slow, normal, fast

    public var sensitivity: Double {
        switch self {
        case .slow: 0.6
        case .normal: 1
        case .fast: 1.6
        }
    }
}
