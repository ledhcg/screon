import CoreGraphics
import Foundation
import RFBKit
import Testing
@testable import InputKit

/// 2000×1000 Mac at 0.5 point/pixel, content at (0, 50): view (x, y) → pixel (2x, 2(y − 50)).
private struct StubSpace: RemoteCoordinateSpace {
    var remoteSize = CGSize(width: 2000, height: 1000)
    var pointsPerRemotePixel = 0.5

    func remotePixel(forView point: CGPoint, clamped: Bool) -> (x: Int, y: Int)? {
        let x = Int((point.x / 0.5).rounded(.down)), y = Int(((point.y - 50) / 0.5).rounded(.down))
        if (0..<2000).contains(x) && (0..<1000).contains(y) { return (x, y) }
        guard clamped else { return nil }
        return (min(max(x, 0), 1999), min(max(y, 0), 999))
    }
}

private func pointer(_ buttons: UInt8, _ x: UInt16, _ y: UInt16) -> ClientMessage { .pointerEvent(buttons: buttons, x: x, y: y) }
private let space = StubSpace()

@Suite("TouchMapper: drag lock (click to drag)")
struct DragLockTests {
    @Test func lockPressesAtThePointerAndTapDropsWhereTapped() {
        var mapper = TouchMapper(initialPointer: (200, 200))
        let result1 = mapper.beginDragLock(in: space)
        #expect(result1.rfb == [pointer(0, 200, 200), pointer(1, 200, 200)])
        #expect(mapper.isDragLocked)
        // Direct touch: swipe carries the pointer with the button held, even while zoomed (no viewport pan).
        let swipe = mapper.handle(.pan(location: CGPoint(x: 150, y: 100), translation: .zero, .began), in: space, isZoomed: true)
        #expect(swipe.messages == [pointer(1, 300, 100)])
        #expect(swipe.viewportPan == nil)
        _ = mapper.handle(.pan(location: CGPoint(x: 150, y: 100), translation: .zero, .ended), in: space, isZoomed: true)
        #expect(mapper.isDragLocked, "lifting the finger keeps the button down")
        let drop = mapper.handle(.tap(CGPoint(x: 400, y: 300), count: 1), in: space, isZoomed: true)
        #expect(drop.messages == [pointer(1, 800, 500), pointer(0, 800, 500)])
        #expect(!mapper.isDragLocked)
    }

    @Test func trackpadSwipesMoveRelativelyWithoutJumping() {
        var mapper = TouchMapper(policy: TouchPolicy(mode: .trackpad), initialPointer: (1000, 500))
        _ = mapper.beginDragLock(in: space)
        let result2 = mapper.handle(.pan(location: CGPoint(x: 10, y: 10), translation: .zero, .began), in: space, isZoomed: false)
        #expect(result2.messages.isEmpty)
        let move = mapper.handle(.pan(location: CGPoint(x: 20, y: 10), translation: .zero, .changed), in: space, isZoomed: false)
        // 10 points at 0.5 pt/px × 1.6 sensitivity = 32 pixels right.
        #expect(move.messages == [pointer(1, 1032, 500)])
        let drop = mapper.handle(.tap(CGPoint(x: 300, y: 300), count: 1), in: space, isZoomed: false)
        #expect(drop.messages == [pointer(0, 1032, 500)], "trackpad drops at the pointer, not under the finger")
    }

    @Test func unknownPointerStartsFromTheMiddle() {
        var mapper = TouchMapper()
        let result3 = mapper.beginDragLock(in: space)
        #expect(result3.rfb.last == pointer(1, 1000, 500))
    }

    @Test func twoFingerTapDropsInsteadOfRightClicking() {
        var mapper = TouchMapper(initialPointer: (10, 10))
        _ = mapper.beginDragLock(in: space)
        let result4 = mapper.handle(.twoFingerTap(CGPoint(x: 5, y: 60)), in: space, isZoomed: false)
        #expect(result4.messages == [pointer(0, 10, 10)])
    }

    @Test func twoFingerScrollStillScrollsWhileLocked() {
        var mapper = TouchMapper(initialPointer: (10, 10))
        _ = mapper.beginDragLock(in: space)
        _ = mapper.handle(.twoFingerPan(location: CGPoint(x: 5, y: 60), translation: .zero, .began), in: space, isZoomed: false)
        let scroll = mapper.handle(.twoFingerPan(location: CGPoint(x: 5, y: 60), translation: CGPoint(x: 0, y: -24), .changed), in: space, isZoomed: false)
        // A wheel tick while the left button stays held (bit 0 kept).
        #expect(scroll.messages.first == .pointerEvent(buttons: 1 | 16, x: 10, y: 20))
        #expect(mapper.isDragLocked)
    }

    @Test func releaseAllEndsTheLock() {
        var mapper = TouchMapper(initialPointer: (10, 10))
        _ = mapper.beginDragLock(in: space)
        let result5 = mapper.releaseAll()
        #expect(result5.rfb == [pointer(0, 10, 10)])
        #expect(!mapper.isDragLocked)
        let result6 = mapper.endDragLock()
        #expect(result6.isEmpty)
    }

    @Test func pencilPressEndsTheLockFirst() {
        var mapper = TouchMapper(initialPointer: (10, 10))
        _ = mapper.beginDragLock(in: space)
        let output = mapper.handle(.pencil(.click(CGPoint(x: 50, y: 100))), in: space, isZoomed: false)
        #expect(output.messages.first == pointer(0, 10, 10), "drop first")
        #expect(output.messages.suffix(3) == [pointer(0, 100, 100), pointer(1, 100, 100), pointer(0, 100, 100)])
    }
}
