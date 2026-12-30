import Foundation
import simd
import Testing
@testable import MotionKit

@Suite("Watch messages")
struct WatchMessageTests {
    @Test func surviveTheTrip() {
        for message in [WatchMessage.move(x: -12.5, y: 300.25), .click, .secondaryClick, .dragBegan, .dragEnded, .scroll(-40)] {
            #expect(WatchMessage(message.data) == message)
        }
        #expect(WatchMessage(WatchMessage.move(x: 1e9, y: .nan).data) == .move(x: 4096, y: 0))
    }

    @Test func badOnesAreRefused() {
        let infinity = Data([0x7F, 0x80, 0, 0]), huge = Data([0x7F, 0x7F, 0, 0]), zero = Data(count: 4)
        for data in [Data(), Data([0]), Data([9]), Data([1]), Data([2, 0]), Data([1]) + infinity + zero, Data([6]) + huge, Data(count: 5000)] {
            #expect(WatchMessage(data) == nil)
        }
    }
}

@Suite("Air pointer on the wrist")
struct WristTests {
    private func turn(_ rotation: SIMD3<Double>, _ gravity: SIMD3<Double>, forward: Double = 1) -> SIMD2<Double> {
        var pointer = AirPointer(), sum = SIMD2<Double>.zero
        pointer.forward = SIMD3(forward, 0, 0)
        for _ in 0..<30 { sum += pointer.delta(rotation: rotation, gravity: gravity, dt: 1.0 / 60) }
        return sum
    }

    @Test func pointsWhereTheArmGoes() {
        #expect(turn(SIMD3(0, 0, -1), SIMD3(0, 0, -1)).x > 100)
        #expect(turn(SIMD3(0, -1, 0), SIMD3(0, 0, -1)).y < -100) // left arm raised
        #expect(turn(SIMD3(0, 1, 0), SIMD3(0, 0, -1), forward: -1).y < -100) // right arm raised
    }

    @Test func aRolledWristChangesNothing() {
        let moved = turn(SIMD3(0, -1, 0), SIMD3(0, -1, 0)) // the watch face stands upright
        #expect(moved.x > 100 && abs(moved.y) < 0.01)
        #expect(turn(SIMD3(6, 0, 0), SIMD3(0, 0, -1)) == .zero)
    }

    @Test func anArmThatHangsDownRests() {
        var pointer = AirPointer()
        pointer.forward = SIMD3(1, 0, 0)
        func isDown(_ gravity: SIMD3<Double>) -> Bool {
            _ = pointer.delta(rotation: .zero, gravity: gravity, dt: 0.01)
            return pointer.isPointingDown
        }
        #expect(!isDown(SIMD3(0.75, 0, -0.66)))
        #expect(isDown(SIMD3(0.9, 0, -0.44)))
        #expect(isDown(SIMD3(0.75, 0, -0.66))) // does not flicker at the edge
        #expect(!isDown(SIMD3(0.5, 0, -0.87)))
    }
}

@Suite("Wrist twist")
struct TwistTests {
    private func twists(offAxis: Double = 0, _ roll: (Double) -> Double) -> [TwistDetector.Twist] {
        var detector = TwistDetector()
        return stride(from: 0, to: 1.5, by: 1.0 / 60).compactMap { detector.update(roll: roll($0), offAxis: abs(roll($0)) * offAxis, time: $0) }
    }

    private func wave(_ count: Double, _ strength: Double) -> (Double) -> Double {
        { $0 < 0.3 * count ? strength * sin(2 * .pi * $0 / 0.3) : 0 }
    }

    @Test func aQuickTwistAndBackCounts() {
        #expect(twists(wave(1, 9)) == [.outward])
        #expect(twists(wave(1, -9)) == [.inward])
        #expect(twists(wave(2, 9)) == [.outward, .outward])
    }

    @Test func otherMovementsDoNot() {
        #expect(twists(wave(3, 3)).isEmpty) // gentle
        #expect(twists { $0 < 0.3 ? 8 : 0 }.isEmpty) // one way only
        #expect(twists(offAxis: 2, wave(1, 9)).isEmpty) // a swinging arm
    }
}
