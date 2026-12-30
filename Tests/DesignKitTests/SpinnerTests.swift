import SwiftUI
import Testing
@testable import DesignKit

@Suite("Spinner")
struct SpinnerTests {
    @Test(arguments: [14, 16, 17, 18, 20, 32, 36, 40])
    func beadLeadsTheArcAndFitsInsideTheFrame(size: CGFloat) {
        let ring = SpinnerGeometry(size: size)
        let end = 360 * ring.arcFraction
        let bead = ring.beadAngle.degrees
        #expect(end < bead && bead < 360)

        // Allow for both round caps and the full radius of the bead.
        let gap = min(bead - end, 360 - bead)
        let distance = 2 * ring.radius * sin(gap * .pi / 360)
        #expect(distance > ring.beadRadius + ring.lineWidth / 2)
        #expect(ring.radius + ring.beadRadius <= size / 2)
        #expect(ring.radius + ring.lineWidth / 2 <= size / 2)
    }
}
