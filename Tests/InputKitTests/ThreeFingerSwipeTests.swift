import CoreGraphics
import Testing
@testable import InputKit

@Suite("Three-finger swipe shortcuts")
struct ThreeFingerSwipeTests {
    @Test func swipeUpTriggersMissionControl() {
        var swipe = ThreeFingerSwipe()
        swipe.began()
        let intents = swipe.changed(translation: CGPoint(x: 4, y: -60))
        #expect(intents == [
            .key(StickyModifier.control.keysym, macKeyCode: StickyModifier.control.macKeyCode, isDown: true),
            .key(VirtualKey.up.keysym, macKeyCode: VirtualKey.up.macKeyCode, isDown: true),
            .key(VirtualKey.up.keysym, macKeyCode: VirtualKey.up.macKeyCode, isDown: false),
            .key(StickyModifier.control.keysym, macKeyCode: StickyModifier.control.macKeyCode, isDown: false),
        ])
    }

    @Test func swipeDownLeftRightMapToExpectedShortcuts() {
        #expect(ThreeFingerSwipe.intents(for: .down)[1] == .key(VirtualKey.down.keysym, macKeyCode: VirtualKey.down.macKeyCode, isDown: true))
        #expect(ThreeFingerSwipe.intents(for: .left)[1] == .key(VirtualKey.right.keysym, macKeyCode: VirtualKey.right.macKeyCode, isDown: true))
        #expect(ThreeFingerSwipe.intents(for: .right)[1] == .key(VirtualKey.left.keysym, macKeyCode: VirtualKey.left.macKeyCode, isDown: true))
    }

    @Test func ignoresShortOrDiagonalSwipesAndFiresOncePerGesture() {
        var swipe = ThreeFingerSwipe()
        swipe.began()
        #expect(swipe.changed(translation: CGPoint(x: 20, y: 0)).isEmpty)
        #expect(swipe.changed(translation: CGPoint(x: 60, y: 55)).isEmpty)
        #expect(swipe.changed(translation: CGPoint(x: Double.nan, y: -100)).isEmpty)

        let first = swipe.changed(translation: CGPoint(x: -70, y: 5))
        #expect(first.count == 4)
        #expect(swipe.changed(translation: CGPoint(x: -120, y: 0)).isEmpty, "must not re-trigger during the same gesture")

        swipe.ended()
        swipe.began()
        #expect(swipe.changed(translation: CGPoint(x: 70, y: 0)).count == 4)
    }
}
