import CoreGraphics
import RemoteDisplay
import Testing

@Suite("Floating placement")
struct FloatingPlacementTests {
    private let room = CGSize(width: 400, height: 800), bar = CGSize(width: 200, height: 50), upright = CGSize(width: 50, height: 200)

    private func drag(_ placement: FloatingPlacement = .top, to finger: CGPoint, heading: CGPoint? = nil) -> FloatingDrag {
        var drag = FloatingDrag(from: placement, at: placement.center(of: bar, in: room), size: bar, in: room)
        drag.move(to: finger, headingFor: heading ?? finger, in: room)
        return drag
    }

    @Test(arguments: [
        (CGPoint(x: 210, y: 30), FloatingPlacement.Edge.top), (CGPoint(x: 210, y: 700), .bottom),
        (CGPoint(x: 60, y: 400), .left), (CGPoint(x: 330, y: 400), .right),
    ])
    func whereverItIsLetGoItRestsAgainstAnEdge(finger: CGPoint, edge: FloatingPlacement.Edge) {
        let drag = drag(to: finger), size = edge.isSide ? upright : bar
        let placement = drag.settled(size: size, in: room)
        #expect(drag.edge == edge && placement.edge == edge)
        let center = placement.center(of: size, in: room)
        let gaps = [center.y - size.height / 2, room.height - center.y - size.height / 2, center.x - size.width / 2, room.width - center.x - size.width / 2]
        #expect(abs(gaps[edge.rawValue]) < 0.001)
        // It slides straight to the edge, not along it.
        #expect(abs(edge.isSide ? center.y - finger.y : center.x - finger.x) < 0.001)
    }

    @Test func itNeverLeavesTheRoom() {
        for target in [CGPoint(x: 9999, y: 9999), CGPoint(x: -9999, y: -9999), CGPoint(x: 9999, y: -50), CGPoint(x: -50, y: 9999)] {
            let drag = drag(to: target)
            // Also after it turned, grew or got less room.
            for (size, room) in [(bar, room), (upright, room), (CGSize(width: 380, height: 54), room), (bar, CGSize(width: 800, height: 300))] {
                for center in [drag.center(of: size, in: room), drag.settled(size: size, in: room).center(of: size, in: room)] {
                    #expect(center.x - size.width / 2 >= -0.001 && center.x + size.width / 2 <= room.width + 0.001)
                    #expect(center.y - size.height / 2 >= -0.001 && center.y + size.height / 2 <= room.height + 0.001)
                }
            }
        }
    }

    @Test func aThrowGoesToTheEdgeItWasThrownAt() {
        let thrown = drag(to: CGPoint(x: 200, y: 60), heading: CGPoint(x: 900, y: 300))
        #expect(thrown.edge == .top)
        let placement = thrown.settled(size: bar, in: room)
        #expect(placement.edge == .right)
        #expect(abs(placement.center(of: upright, in: room).y - 300) < 0.001)
    }

    @Test func theFingerKeepsItsHoldWhenTheControlTurns() {
        // Held near the right end of the bar, then carried to the left edge, where it stands upright.
        let finger = FloatingPlacement.top.center(of: bar, in: room)
        var drag = FloatingDrag(from: .top, at: CGPoint(x: finger.x + 90, y: finger.y + 10), size: bar, in: room)
        let end = CGPoint(x: 40, y: 400)
        drag.move(to: end, headingFor: end, in: room)
        let center = drag.center(of: upright, in: room)
        #expect(abs(end.x - center.x) <= upright.width / 2 && abs(end.y - center.y - 90) < 0.001)
    }

    @Test func itDoesNotFlutterInACorner() {
        let corner = CGPoint(x: 50, y: 40)
        #expect(FloatingPlacement.Edge.nearest(to: corner, in: room, current: .left) == .left)
        #expect(FloatingPlacement.Edge.nearest(to: corner, in: room, current: .top) == .top)
        #expect(FloatingPlacement.Edge.nearest(to: CGPoint(x: 50, y: 20), in: room, current: .left) == .top)
    }

    @Test func aControlLongerThanTheRoomDoesNotJump() {
        let wide = CGSize(width: 500, height: 40)
        #expect(drag(to: CGPoint(x: 250, y: 20)).settled(size: wide, in: room) == .top)
    }

    @Test func storedNonsenseIsHarmless() {
        for nonsense: [Double]? in [nil, [1], [.nan, 0], [.infinity, 0], [0.5, 0], [4, 0], [-1, 0], [1e300, 0]] {
            #expect(FloatingPlacement(stored: nonsense) == nil)
        }
        #expect(FloatingPlacement(stored: [2, .nan]) == FloatingPlacement(edge: .left, along: 0.5))
        #expect(FloatingPlacement(stored: [3, 7]) == FloatingPlacement(edge: .right, along: 1))
        #expect(FloatingPlacement(stored: FloatingPlacement(edge: .right, along: 0.7).stored) == FloatingPlacement(edge: .right, along: 0.7))
    }
}
