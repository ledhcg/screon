import CoreGraphics
import Foundation
import Testing
@testable import RemoteDisplay

private func close(_ a: Double, _ b: Double, _ tolerance: Double = 1e-9) -> Bool { abs(a - b) <= tolerance }

@Suite("ViewportGeometry: covered parts (keyboard) and following the pointer")
struct ViewportInsetsTests {
    // Landscape iPhone-style viewport showing a 16:9 Mac exactly (fit, scale 0.5): content 844×475 fills the view.
    private let mac = CGSize(width: 1688, height: 950)
    private let view = CGSize(width: 844, height: 475)

    @Test func noInsetsBehavesExactlyAsBefore() {
        let geometry = ViewportGeometry(remoteSize: mac, viewSize: view)
        #expect(geometry.visibleRect == CGRect(origin: .zero, size: view))
        #expect(!geometry.isScrollable)
    }

    @Test func keyboardDoesNotShrinkTheMacScreen() {
        var geometry = ViewportGeometry(remoteSize: mac, viewSize: view)
        let scale = geometry.scale
        geometry.updateObscuredInsets(.init(bottom: 200))
        #expect(geometry.scale == scale, "the scale still comes from the whole view")
        #expect(geometry.visibleRect == CGRect(x: 0, y: 0, width: 844, height: 275))
        #expect(geometry.isScrollable, "the part under the keyboard can now be scrolled into view")
    }

    @Test func contentStaysPutWhenTheKeyboardOpensThenCanBePushedAboveIt() {
        var geometry = ViewportGeometry(remoteSize: mac, viewSize: view)
        geometry.updateObscuredInsets(.init(bottom: 200))
        #expect(close(geometry.contentRect.minY, 0), "nothing jumps when the keyboard appears")
        geometry.pan(by: CGPoint(x: 0, y: -10_000))
        // The Mac screen's bottom edge now sits exactly on the keyboard's top edge, never higher.
        #expect(close(geometry.contentRect.maxY, 275))
    }

    @Test func smallContentCentersInTheVisiblePart() {
        // Portrait phone: the letterboxed Mac screen (390×219) moves up to the middle of what the keyboard leaves.
        var geometry = ViewportGeometry(remoteSize: CGSize(width: 2048, height: 1152), viewSize: CGSize(width: 390, height: 844))
        geometry.updateObscuredInsets(.init(bottom: 344))
        #expect(close(geometry.contentRect.midY, 250))
        #expect(!geometry.isScrollable)
    }

    @Test func hidingTheKeyboardClampsBackIntoTheFullView() {
        var geometry = ViewportGeometry(remoteSize: mac, viewSize: view)
        geometry.updateObscuredInsets(.init(bottom: 200))
        geometry.pan(by: CGPoint(x: 0, y: -10_000))
        geometry.updateObscuredInsets(.zero)
        #expect(close(geometry.contentRect.minY, 0))
        #expect(close(geometry.contentRect.maxY, 475))
    }

    @Test func revealPushesThePointerAboveTheKeyboard() {
        var geometry = ViewportGeometry(remoteSize: mac, viewSize: view)
        geometry.updateObscuredInsets(.init(bottom: 200))
        // A text field near the bottom of the Mac screen: pixel y 800 → view y 400, behind the keyboard.
        let moved = geometry.reveal(remotePixel: (100, 800), margin: 40)
        #expect(moved)
        let pointer = geometry.viewPoint(forRemote: CGPoint(x: 100.5, y: 800.5))
        #expect(close(pointer.y, 275 - 40), "the least movement: exactly at the margin")
    }

    @Test func revealDoesNothingWhenThePointerIsAlreadyWellInside() {
        var geometry = ViewportGeometry(remoteSize: mac, viewSize: view)
        geometry.setZoom(2, around: CGPoint(x: 422, y: 237))
        let before = geometry.contentRect
        let moved = geometry.reveal(viewPoint: CGPoint(x: 422, y: 237), margin: 48)
        #expect(!moved)
        #expect(geometry.contentRect == before)
    }

    @Test func revealFollowsAPointerWalkingRightUntilTheMacScreenEnds() {
        var geometry = ViewportGeometry(remoteSize: mac, viewSize: view)
        geometry.setZoom(2, around: .zero) // top-left quarter visible
        for x in stride(from: 0, through: 1687, by: 37) {
            geometry.reveal(remotePixel: (x, 10), margin: 48)
            let point = geometry.viewPoint(forRemote: CGPoint(x: Double(x) + 0.5, y: 10.5))
            #expect(point.x >= 0 && point.x <= 844, "the pointer never leaves the visible part")
        }
        #expect(close(geometry.contentRect.maxX, 844), "stops at the Mac screen's right edge")
    }

    @Test func aMarginLargerThanTheVisibleStripKeepsThePointerInTheMiddle() {
        var geometry = ViewportGeometry(remoteSize: mac, viewSize: view)
        geometry.updateObscuredInsets(.init(bottom: 435)) // only 40 points left
        geometry.reveal(remotePixel: (100, 600), margin: 100)
        let pointer = geometry.viewPoint(forRemote: CGPoint(x: 100.5, y: 600.5))
        #expect(close(pointer.y, 20))
    }
}
