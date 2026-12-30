/// Recognises a quick twist of the wrist and back, like the DoubleFlip gesture (Ruiz & Li, CHI 2011).
///
/// The wrist must turn far enough and come back at least halfway within half a second, and most of the energy of the movement must be around the forearm, so a
/// swinging arm is not mistaken for a twist. Pure: readings and time are passed in.
public struct TwistDetector: Sendable {
    public enum Twist: Sendable { case outward, inward }

    private static let startRate = 2.5 // rad/s
    private static let minimumPeak = 4.0 // rad/s
    private static let minimumAngle = 0.4 // rad, about 23 degrees
    private static let returnShare = 0.5
    private static let maximumDuration = 0.5 // seconds
    private static let minimumPurity = 0.6
    private static let freezeHold = 0.15 // seconds

    private struct Stroke {
        var sign: Double, since: Double
        var angle = 0.0, peak = 0.0, returned = 0.0
        var rollEnergy = 0.0, otherEnergy = 0.0
        var isReturning = false
    }

    private enum State {
        case idle
        case stroke(Stroke)
        /// Waits for a movement in the direction of `sign` to end.
        case settling(sign: Double)
    }

    private var state = State.idle
    private var frozenUntil = -Double.infinity
    private var lastTime: Double?

    public init() {}

    /// The pointer should stand still while the wrist twists, so the click lands on its target.
    public func isFrozen(at time: Double) -> Bool { time < frozenUntil }

    /// - Parameters:
    ///   - roll: rotation rate around the forearm in rad/s, positive when twisting outward.
    ///   - offAxis: size of the rotation rate around the other two axes, rad/s.
    public mutating func update(roll: Double, offAxis: Double = 0, time: Double) -> Twist? {
        guard roll.isFinite, offAxis.isFinite, time.isFinite else { return nil }
        let dt = min(max(lastTime.map { time - $0 } ?? 0.01, 0), 0.05)
        lastTime = time
        if abs(roll) > Self.startRate {
            frozenUntil = time + Self.freezeHold
            if case .idle = state { state = .stroke(Stroke(sign: roll > 0 ? 1 : -1, since: time)) }
        }
        switch state {
        case .idle:
            return nil
        case .settling(let sign):
            if roll * sign < 1 { state = .idle }
            return nil
        case .stroke(var stroke):
            return advance(&stroke, roll: roll, offAxis: offAxis, time: time, dt: dt)
        }
    }

    private mutating func advance(_ stroke: inout Stroke, roll: Double, offAxis: Double, time: Double, dt: Double) -> Twist? {
        let along = roll * stroke.sign
        stroke.rollEnergy += roll * roll * dt
        stroke.otherEnergy += offAxis * offAxis * dt
        guard time - stroke.since <= Self.maximumDuration else {
            state = .settling(sign: roll >= 0 ? 1 : -1)
            return nil
        }
        if !stroke.isReturning {
            if along >= 0 {
                stroke.angle += along * dt
                stroke.peak = max(stroke.peak, along)
            } else {
                let isPure = stroke.rollEnergy >= Self.minimumPurity * (stroke.rollEnergy + stroke.otherEnergy)
                guard stroke.angle >= Self.minimumAngle, stroke.peak >= Self.minimumPeak, isPure else {
                    state = .settling(sign: -stroke.sign)
                    return nil
                }
                stroke.isReturning = true
            }
        }
        if stroke.isReturning {
            stroke.returned += max(-along, 0) * dt
            if stroke.returned >= Self.returnShare * stroke.angle {
                state = .settling(sign: -stroke.sign)
                return stroke.sign > 0 ? .outward : .inward
            }
        }
        state = .stroke(stroke)
        return nil
    }
}
