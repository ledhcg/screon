import CoreGraphics
import Foundation
import MotionKit
import simd
import Testing
@testable import InputKit

private struct Screen: RemoteCoordinateSpace {
    var remoteSize = CGSize(width: 1920, height: 1080)
    var pointsPerRemotePixel = 0.5
    func remotePixel(forView point: CGPoint, clamped: Bool) -> (x: Int, y: Int)? { (Int(point.x * 2), Int(point.y * 2)) }
}

private let flat = SIMD3<Double>(0, 0, -1)
private let upright = SIMD3<Double>(0, -1, 0)

@Suite("Air pointer")
struct AirPointerTests {
    private func turn(_ rotation: SIMD3<Double>, _ gravity: SIMD3<Double>, right: SIMD3<Double> = SIMD3(1, 0, 0), speed: Double = 1) -> SIMD2<Double> {
        var pointer = AirPointer(), sum = SIMD2<Double>.zero
        pointer.screenRight = right
        pointer.sensitivity = speed
        for _ in 0..<60 { sum += pointer.delta(rotation: rotation, gravity: gravity, dt: 0.01) }
        return sum
    }

    @Test func pointsWhereTheHandGoes() {
        // Turning right is clockwise seen from above: around -z lying flat, around -y standing upright.
        for (rotation, gravity) in [(SIMD3(0.0, 0, -1), flat), (SIMD3(0.0, -1, 0), upright)] {
            let moved = turn(rotation, gravity)
            #expect(moved.x > 100 && abs(moved.y) < 0.01)
        }
        // Lifting the top edge is a turn around +x in both.
        for gravity in [flat, upright] {
            let moved = turn(SIMD3(1, 0, 0), gravity)
            #expect(moved.y < -100 && abs(moved.x) < 0.01)
        }
    }

    @Test func landscapeUsesTheRightEdgeOfThePicture() {
        // Top of the device to the right: lifting the far edge turns around +y.
        let moved = turn(SIMD3(0, 1, 0), flat, right: SIMD3(0, 1, 0))
        #expect(moved.y < -100 && abs(moved.x) < 0.01)
    }

    @Test func aLeaningPhoneStillPointsLevel() {
        // Held flat but rolled by 40 degrees: a turn around the true vertical moves only sideways.
        let lean = 40.0 * .pi / 180, gravity = SIMD3(-sin(lean), 0, -cos(lean))
        let moved = turn(gravity, gravity)
        #expect(moved.x > 100 && abs(moved.y) < 0.01)
    }

    @Test func tremblingAndRollingMoveNothing() {
        #expect(turn(SIMD3(0.01, 0.01, 0.01), flat) == .zero)
        #expect(turn(SIMD3(0, 6, 0), flat) == .zero)
    }

    @Test func stopsWithTheHand() {
        var pointer = AirPointer(), tail = 0.0, late = 0.0
        for _ in 0..<50 { _ = pointer.delta(rotation: SIMD3(0, 0, -1.5), gravity: flat, dt: 0.01) }
        for step in 0..<100 {
            let distance = simd_length(pointer.delta(rotation: .zero, gravity: flat, dt: 0.01))
            tail += distance
            if step >= 20 { late += distance }
        }
        #expect(tail < 60)
        #expect(late == 0)
    }

    @Test func speedScalesTheDistance() {
        let slow = turn(SIMD3(0, 0, -1), flat, speed: AirSpeed.slow.sensitivity).x
        let fast = turn(SIMD3(0, 0, -1), flat, speed: AirSpeed.fast.sensitivity).x
        #expect(abs(fast / slow - AirSpeed.fast.sensitivity / AirSpeed.slow.sensitivity) < 0.001)
    }

    @Test func badReadingsAndStallsDoNotJump() {
        var pointer = AirPointer()
        #expect(pointer.delta(rotation: SIMD3(.nan, 0, 0), gravity: flat, dt: 0.01) == .zero)
        #expect(pointer.delta(rotation: SIMD3(0, 0, -1), gravity: .zero, dt: 0.01) == .zero)
        #expect(pointer.delta(rotation: SIMD3(0, 0, -1), gravity: flat, dt: 0) == .zero)
        #expect(pointer.delta(rotation: SIMD3(0, 0, -1), gravity: flat, dt: -1) == .zero)
        var stalled = AirPointer(), steady = AirPointer()
        #expect(stalled.delta(rotation: SIMD3(0, 0, -1), gravity: flat, dt: 30) == steady.delta(rotation: SIMD3(0, 0, -1), gravity: flat, dt: 0.05))
    }
}

@Suite("TouchMapper: air")
struct TouchAirTests {
    private func mapper(at pointer: (x: Int, y: Int)? = (100, 100)) -> TouchMapper {
        TouchMapper(policy: TouchPolicy(mode: .air), initialPointer: pointer)
    }

    @Test func movesThePointerWithoutPressing() {
        var mapper = mapper()
        let output = mapper.handle(.airMove(CGPoint(x: 10, y: -5)), in: Screen(), isZoomed: false)
        #expect(output.intents == [.pointer(at: RemotePoint(x: 110, y: 95), buttons: [], modifiers: nil)])
    }

    @Test func slowMovementAddsUp() {
        var mapper = mapper()
        for _ in 0..<10 { _ = mapper.handle(.airMove(CGPoint(x: 0.25, y: -0.25)), in: Screen(), isZoomed: false) }
        #expect(mapper.pointer == (102, 98))
    }

    @Test func theSameTurnCoversTheSameShareOfAnyScreen() {
        var mapper = mapper()
        _ = mapper.handle(.airMove(CGPoint(x: 100, y: 0)), in: Screen(remoteSize: CGSize(width: 3840, height: 2160)), isZoomed: false)
        #expect(mapper.pointer == (300, 100))
    }

    @Test func staysOnTheScreenAndStartsInItsMiddle() {
        var known = mapper()
        _ = known.handle(.airMove(CGPoint(x: 1e300, y: -1e300)), in: Screen(), isZoomed: false)
        #expect(known.pointer == (1919, 0))
        #expect(known.handle(.airMove(CGPoint(x: Double.infinity, y: Double.nan)), in: Screen(), isZoomed: false).intents.isEmpty)
        var unknown = mapper(at: nil)
        _ = unknown.handle(.airMove(CGPoint(x: 1, y: 1)), in: Screen(), isZoomed: false)
        #expect(unknown.pointer == (961, 541))
    }

    @Test func aTapClicksAtThePointerNotUnderTheFinger() {
        var mapper = mapper()
        let output = mapper.handle(.tap(CGPoint(x: 500, y: 500), count: 1), in: Screen(), isZoomed: false)
        #expect(output.intents.allSatisfy { if case .pointer(RemotePoint(x: 100, y: 100), _, _) = $0 { true } else { false } })
        #expect(output.intents.count == 3)
    }

    /// Pressed at the pointer, carried by turning the phone, released exactly once.
    @Test func dragsWithTheButtonHeld() {
        var mapper = mapper()
        var sent = mapper.handle(.longPress(.zero, .began), in: Screen(), isZoomed: false).intents
        sent += mapper.handle(.airMove(CGPoint(x: 50, y: 0)), in: Screen(), isZoomed: false).intents
        sent += mapper.handle(.longPress(CGPoint(x: 9, y: 9), .ended), in: Screen(), isZoomed: false).intents
        let buttons = sent.map { if case .pointer(_, let buttons, _) = $0 { buttons } else { PointerButtons.right } }
        #expect(buttons == [[], .left, .left, []])
        #expect(mapper.pointer == (150, 100))
        #expect(mapper.releaseAll().isEmpty)
    }

    @Test func aLockedDragFollowsThePhone() {
        var mapper = mapper()
        _ = mapper.beginDragLock(in: Screen())
        let output = mapper.handle(.airMove(CGPoint(x: 5, y: 5)), in: Screen(), isZoomed: false)
        #expect(output.intents == [.pointer(at: RemotePoint(x: 105, y: 105), buttons: .left, modifiers: nil)])
    }

    @Test func theWatchClicksAndScrollsAtThePointer() {
        var mapper = mapper()
        #expect(mapper.handle(.primaryClickAtPointer, in: Screen(), isZoomed: false).intents.count == 3)
        #expect(mapper.handle(.scrollAtPointer(8), in: Screen(), isZoomed: false).intents.isEmpty)
        let output = mapper.handle(.scrollAtPointer(8), in: Screen(), isZoomed: false)
        #expect(output.intents == [.scroll(
            at: RemotePoint(x: 100, y: 100), buttons: [], dx: 0, dy: 1, phase: .none, momentumPhase: .none, isContinuous: false)])
        #expect(mapper.handle(.scrollAtPointer(.nan), in: Screen(), isZoomed: false).intents.isEmpty)
        var unknown = self.mapper(at: nil)
        #expect(unknown.handle(.primaryClickAtPointer, in: Screen(), isZoomed: false).intents.isEmpty)
    }
}
