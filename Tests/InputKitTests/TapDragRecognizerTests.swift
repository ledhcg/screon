import CoreGraphics
import Foundation
import Testing
@testable import InputKit

@Suite("TapDragRecognizer: tap, then drag")
struct TapDragRecognizerTests {
    private let a = CGPoint(x: 100, y: 100)
    private let b = CGPoint(x: 104, y: 98)

    @Test func aLoneTapClicksOnceTheWindowRunsOut() {
        var recognizer = TapDragRecognizer()
        let result1 = recognizer.tap(at: a, time: 0)
        #expect(result1.isEmpty, "held back")
        #expect(recognizer.deadline == 0.3)
        let result2 = recognizer.expire(at: 0.29, isTouching: false)
        #expect(result2.isEmpty)
        let result3 = recognizer.expire(at: 0.3, isTouching: false)
        #expect(result3 == [a])
        #expect(!recognizer.isBusy)
    }

    @Test func tapThenTouchAndMoveIsOneDragWithNoClick() {
        var recognizer = TapDragRecognizer()
        _ = recognizer.tap(at: a, time: 0)
        let result4 = recognizer.touchDown(at: b, time: 0.2)
        #expect(result4.isEmpty)
        // Even if the window runs out while the finger rests, nothing clicks while it is down.
        let result5 = recognizer.expire(at: 0.5, isTouching: true)
        #expect(result5.isEmpty)
        let result6 = recognizer.dragBegan()
        #expect(result6 == b, "press where the finger came back down")
        #expect(recognizer.isDragging)
        let result7 = recognizer.dragEnded()
        #expect(result7)
        #expect(!recognizer.isBusy)
    }

    @Test func twoQuickTapsAreADoubleClickSentTogether() {
        var recognizer = TapDragRecognizer()
        _ = recognizer.tap(at: a, time: 0)
        _ = recognizer.touchDown(at: b, time: 0.15)
        let result8 = recognizer.tap(at: b, time: 0.2)
        #expect(result8 == [a, b])
        #expect(!recognizer.isBusy)
    }

    @Test func aLateSecondTouchSendsTheFirstClickAndIsOrdinary() {
        var recognizer = TapDragRecognizer()
        _ = recognizer.tap(at: a, time: 0)
        let result9 = recognizer.touchDown(at: b, time: 0.4)
        #expect(result9 == [a])
        let result10 = recognizer.dragBegan()
        #expect(result10 == nil, "an ordinary drag (moves the pointer)")
    }

    @Test func directTouchNeedsTheSecondTouchNearTheTap() {
        var recognizer = TapDragRecognizer(maxDistance: 40)
        _ = recognizer.tap(at: a, time: 0)
        let result11 = recognizer.touchDown(at: CGPoint(x: 300, y: 100), time: 0.1)
        #expect(result11 == [a])
        let result12 = recognizer.dragBegan()
        #expect(result12 == nil)
    }

    @Test func secondTouchLiftingWithoutTapOrDragStillClicks() {
        var recognizer = TapDragRecognizer()
        _ = recognizer.tap(at: a, time: 0)
        _ = recognizer.touchDown(at: b, time: 0.1)
        let result13 = recognizer.expire(at: 0.9, isTouching: false)
        #expect(result13 == [a], "the click is never lost")
    }

    @Test func anotherGestureFlushesTheClickFirst() {
        var recognizer = TapDragRecognizer()
        _ = recognizer.tap(at: a, time: 0)
        let result14 = recognizer.flush()
        #expect(result14 == [a])
        let result15 = recognizer.flush()
        #expect(result15.isEmpty, "only once")
    }

    @Test func resetForgetsWithoutClicking() {
        var recognizer = TapDragRecognizer()
        _ = recognizer.tap(at: a, time: 0)
        recognizer.reset()
        let result16 = recognizer.expire(at: 1, isTouching: false)
        #expect(result16.isEmpty)
    }
}
