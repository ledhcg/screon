import Foundation
import Testing
@testable import OpticalLink

@Suite("Aiming circle: only an orb inside it is read")
struct AimTests {
    private let message = syntheticMessage(seed: 70)

    private func camera(at centre: SIMD2<Double>, scale: Double = 120) -> TestCamera {
        var camera = TestCamera()
        camera.width = 960
        camera.height = 540
        camera.centre = centre
        camera.scale = scale
        return camera
    }

    private let aim = HaloAim(centre: SIMD2(480, 270), radius: 170)

    @Test func readsAnOrbInsideTheCircle() {
        let result = scan(message, camera: camera(at: SIMD2(490, 262)), orb: true, aim: aim)
        #expect(result.message == message)
    }

    @Test(arguments: [SIMD2(200.0, 270.0), SIMD2(760, 270), SIMD2(360, 270), SIMD2(480, 380), SIMD2(140, 140)])
    func ignoresAnOrbOutsideOrOnTheEdge(centre: SIMD2<Double>) {
        // The same picture without a circle reads fine: it is the aim that refuses it, not the picture.
        #expect(scan(message, camera: camera(at: centre), orb: true).message == message)
        let aimed = scan(message, camera: camera(at: centre), orb: true, aim: aim)
        #expect(aimed.message == nil)
        #expect(!aimed.everLocked)
    }

    @Test func ignoresAnOrbLargerThanTheCircleOrFarAway() {
        let close = scan(message, camera: camera(at: SIMD2(480, 270), scale: 200), orb: true, aim: aim)
        #expect(close.message == nil)
        let far = HaloAim(centre: SIMD2(480, 270), radius: 265)
        #expect(scan(message, camera: camera(at: SIMD2(480, 270), scale: 100), orb: true, aim: far).message == nil)
    }

    @Test func placementSaysWhichWayToMove() {
        func pose(_ x: Double, _ y: Double, _ scale: Double) -> HaloPose {
            HaloPose(a: scale, b: 0, c: 0, d: scale, tx: x, ty: y, anisotropy: 1)
        }
        #expect(aim.placement(of: pose(480, 270, 130)) == .inside)
        #expect(aim.placement(of: pose(560, 270, 130)) == .offCentre)
        #expect(aim.placement(of: pose(480, 270, 60)) == .tooFar)
        #expect(aim.placement(of: pose(480, 270, 180)) == .tooClose)
        // Once reading, a small wobble past the edge does not interrupt it.
        #expect(aim.placement(of: pose(525, 270, 130)) == .offCentre)
        #expect(aim.placement(of: pose(525, 270, 130), held: true) == .inside)
        #expect(aim.placement(of: pose(480, 270, .nan)) != .inside)
    }

    @Test func refusesNonsenseCircles() {
        let pixels = [UInt8](repeating: 90, count: 64 * 64 * 4)
        pixels.withUnsafeBytes { buffer in
            guard let image = HaloImage(width: 64, height: 64, bytesPerRow: 256, pixels: buffer) else { return }
            var scanner = HaloScanner()
            for (x, y, radius) in [(Double.nan, 0, 10), (32, .infinity, 10), (32, 32, .nan), (32, 32, -5), (32, 32, 0),
                                   (-1e18, 32, 20), (1e18, 1e18, 1e300), (500, 500, 10), (63.9, 63.9, 20), (0, 0, 40)] {
                #expect(scanner.process(image, aim: HaloAim(centre: SIMD2(x, y), radius: radius), time: 0).message == nil)
            }
            let corner = image.cropped(around: SIMD2(60, 60), reach: 20)
            #expect(corner?.image.width == 24 && corner?.origin == SIMD2(40, 40))
        }
    }
}
