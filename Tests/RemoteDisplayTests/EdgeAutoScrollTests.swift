import CoreGraphics
import Foundation
import Testing
@testable import RemoteDisplay

@Suite("EdgeAutoScroll: scrolling while dragging against an edge")
struct EdgeAutoScrollTests {
    private let visible = CGRect(x: 0, y: 0, width: 400, height: 300)

    @Test func nothingAwayFromTheEdges() {
        #expect(EdgeAutoScroll.velocity(at: CGPoint(x: 200, y: 150), in: visible) == .zero)
        #expect(EdgeAutoScroll.velocity(at: CGPoint(x: 44, y: 44), in: visible) == .zero, "the inner border of the band is still 0")
    }

    @Test func directionRevealsWhatLiesBeyondTheEdge() {
        let right = EdgeAutoScroll.velocity(at: CGPoint(x: 395, y: 150), in: visible)
        #expect(right.x < 0 && right.y == 0, "near the right edge the content moves left")
        let left = EdgeAutoScroll.velocity(at: CGPoint(x: 5, y: 150), in: visible)
        #expect(left.x > 0)
        let bottom = EdgeAutoScroll.velocity(at: CGPoint(x: 200, y: 299), in: visible)
        #expect(bottom.y < 0)
        let corner = EdgeAutoScroll.velocity(at: CGPoint(x: 2, y: 2), in: visible)
        #expect(corner.x > 0 && corner.y > 0, "a corner scrolls diagonally")
    }

    @Test func speedCurveMeetsItsContract() {
        let zone = EdgeAutoScroll.defaultZone, top = EdgeAutoScroll.defaultMaxSpeed
        #expect(EdgeAutoScroll.speed(depth: 0, zone: zone, maxSpeed: top) == 0)
        var previous = 0.0
        for step in 1...200 {
            let depth = Double(step) * zone / 100 // goes past the edge too (finger on the black border)
            let speed = EdgeAutoScroll.speed(depth: depth, zone: zone, maxSpeed: top)
            #expect(speed > 0, "depth \(depth)")
            #expect(speed <= top, "depth \(depth)")
            #expect(speed >= previous, "never slower deeper into the band (depth \(depth))")
            previous = speed
        }
    }

    @Test func tinyVisibleStripDoesNotScroll() {
        // The bands would overlap: no sensible direction, so no scrolling (rather than jittering).
        #expect(EdgeAutoScroll.velocity(at: CGPoint(x: 10, y: 10), in: CGRect(x: 0, y: 0, width: 60, height: 60)) == .zero)
    }
}
