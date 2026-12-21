import Foundation
import Testing
@testable import OpticalLink

@Suite("Screon Orb")
struct SphereTests {
    private let field = SphereParticleField(seed: 84)

    private func render(time: Double, transmitting: Bool = true, completed: Bool = false,
                        symbol: Double = 0.45) -> [HaloSprite] {
        var levels = HaloLevels()
        HaloTransmitter(message: syntheticMessage(seed: 84)).levels(at: symbol, into: &levels)
        var sprites = [HaloSprite](repeating: HaloSprite(), count: field.spriteCount)
        sprites.withUnsafeMutableBufferPointer {
            field.write(levels: levels, appearance: HaloAppearance(motionTime: time, completion: completed ? 1 : 0),
                        transmitting: transmitting, into: $0)
        }
        return sprites
    }

    @Test func closesLoopAndKeepsFixedBounds() {
        let start = render(time: 0)
        let end = render(time: SphereParticleField.period)
        #expect(zip(start, end).allSatisfy { $0.position == $1.position && $0.alpha == $1.alpha })
        for phase in 0..<12 {
            let points = render(time: Double(phase))
            let limit = SphereParticleField.radius
            #expect(points.allSatisfy { ($0.position * $0.position).sum() <= limit * limit + 0.00001 })
            let x = points.map { $0.position.x }, y = points.map { $0.position.y }
            for axis in [x, y] {
                #expect((axis.max() ?? 0) > limit - 0.01)
                #expect((axis.min() ?? 0) < -limit + 0.01)
            }
        }
    }

    @Test func carrierAndPilotCentroidsFollowTheSameRegistration() {
        let a = render(time: 0)
        let b = render(time: 6)
        let pilot = 15_700 + HaloLayout.cellCount * HaloLayout.particlesPerCell
        for range in [15_700..<(15_700 + HaloLayout.particlesPerCell), pilot..<(pilot + 14)] {
            let start = a[range].reduce(SIMD2<Float>.zero) { $0 + $1.position } / Float(range.count)
            let end = b[range].reduce(SIMD2<Float>.zero) { $0 + $1.position } / Float(range.count)
            #expect(abs(end.x + start.y) < 0.00001)
            #expect(abs(end.y - start.x) < 0.00001)
        }
        let moved = render(time: 0.5)
        #expect(zip(a.dropFirst(15_700), moved.dropFirst(15_700)).allSatisfy { $0.position != $1.position })
    }

    @Test func layersHaveDistinctAngularVelocities() {
        let start = render(time: 0)
        let half = render(time: 12)
        // The shell completes one turn while registration makes half a turn.
        let delta = start[1].position + half[1].position
        #expect((delta * delta).sum() < 0.000001)
        for i in [8_012, 10_050] {
            let delta = start[i].position + half[i].position
            #expect((delta * delta).sum() > 0.000001)
        }
    }

    @Test func symbolClockDoesNotMoveTheSphere() {
        let a = render(time: 0, symbol: 0.45)
        let b = render(time: 0, symbol: 1.45)
        #expect(zip(a, b).allSatisfy { $0.position == $1.position })
        #expect(zip(a, b).contains { $0.alpha != $1.alpha })
    }

    @Test func completionAndIdleDoNotTransmit() {
        let idle = render(time: 1, transmitting: false)
        let done = render(time: 1, completed: true, symbol: 1.45)
        #expect(zip(idle, done).allSatisfy { $0.alpha == $1.alpha && ($0.alpha == 0 || $0.color == $1.color) })
        #expect(done.dropFirst(15_700).allSatisfy { $0.alpha == 0 })
    }
}
