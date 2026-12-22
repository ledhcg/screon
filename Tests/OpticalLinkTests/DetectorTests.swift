import Foundation
import Testing
@testable import OpticalLink

/// A software camera: draws a halo the way a screen would show it and a lens would blur it, into a BGRA buffer.
struct TestCamera {
    var width = 480
    var height = 480
    /// Pixels per halo radius.
    var scale = 170.0
    var rotation = 0.0
    /// Foreshortening along the vertical axis, as when the screen is tilted away. 1 is head-on.
    var squash = 1.0
    var perspective = 0.0
    var centre: SIMD2<Double>?
    /// Lens blur, standard deviation in pixels.
    var blur = 0.9
    var gain: Float = 1
    var noise: Float = 0
    /// 1 keeps full colour, 0 turns the picture grey.
    var saturation: Float = 1
    var background: SIMD3<Float> = .zero
    /// Extra warm lights in the scene: (x, y, radius in pixels).
    var lamps: [(Double, Double, Double)] = []

    func pose(point: SIMD2<Float>) -> SIMD2<Double> {
        let c = centre ?? SIMD2(Double(width) / 2, Double(height) / 2)
        let x = Double(point.x), y = Double(point.y) * squash
        let projected = scale / (1 + perspective * Double(point.y))
        return SIMD2(c.x + projected * (x * cos(rotation) - y * sin(rotation)),
                     c.y + projected * (x * sin(rotation) + y * cos(rotation)))
    }

    func capture(_ sprites: [HaloSprite], random: inout TestRandom) -> [UInt8] {
        var light = [Float](repeating: 0, count: width * height * 3)
        light.withUnsafeMutableBufferPointer { light in
            func splat(_ centre: SIMD2<Double>, sigma: Double, colour: SIMD3<Float>) {
                let reach = Int((sigma * 3).rounded(.up))
                let cx = Int(centre.x.rounded()), cy = Int(centre.y.rounded())
                guard cx > -reach, cy > -reach, cx < width + reach, cy < height + reach else { return }
                let falloff = Float(-1 / (2 * sigma * sigma))
                for y in max(0, cy - reach)...max(0, min(height - 1, cy + reach)) {
                    for x in max(0, cx - reach)...max(0, min(width - 1, cx + reach)) {
                        let dx = Float(Double(x) - centre.x), dy = Float(Double(y) - centre.y)
                        let weight = expf((dx * dx + dy * dy) * falloff)
                        let index = (y * width + x) * 3
                        light[index] += colour.x * weight
                        light[index + 1] += colour.y * weight
                        light[index + 2] += colour.z * weight
                    }
                }
            }
            for sprite in sprites where sprite.alpha > 0.001 {
                let sigma = ((Double(sprite.radius) * scale) * (Double(sprite.radius) * scale) + blur * blur).squareRoot()
                splat(pose(point: sprite.position), sigma: sigma, colour: sprite.color * sprite.alpha * gain)
            }
            for lamp in lamps {
                splat(SIMD2(lamp.0, lamp.1), sigma: lamp.2, colour: SIMD3(1.0, 0.8, 0.45))
            }
        }
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        for index in 0..<(width * height) {
            var rgb = SIMD3(light[index * 3], light[index * 3 + 1], light[index * 3 + 2]) + background
            let grey = (rgb.x + rgb.y + rgb.z) / 3
            rgb = SIMD3(repeating: grey) + (rgb - SIMD3(repeating: grey)) * saturation
            if noise > 0 {
                rgb += SIMD3(
                    Float.random(in: -noise...noise, using: &random), Float.random(in: -noise...noise, using: &random),
                    Float.random(in: -noise...noise, using: &random)
                )
            }
            pixels[index * 4] = UInt8(max(0, min(255, rgb.z * 255)))
            pixels[index * 4 + 1] = UInt8(max(0, min(255, rgb.y * 255)))
            pixels[index * 4 + 2] = UInt8(max(0, min(255, rgb.x * 255)))
        }
        return pixels
    }
}

/// Shows `message` to `camera` at `fps` and returns what the scanner read and after how many camera frames.
func scan(
    _ message: PairingMessage, camera: TestCamera, fps: Double = 20, startAt: Double = 0.37, limit: Int = 70, seed: UInt64 = 1, orb: Bool = false,
    aim: HaloAim? = nil
) -> (message: PairingMessage?, frames: Int, everLocked: Bool) {
    let transmitter = HaloTransmitter(message: message)
    let field = HaloParticleField(seed: message.styleSeed)
    let sphere = orb ? LegacyOrbField(seed: message.styleSeed) : nil
    var sprites = [HaloSprite](repeating: HaloSprite(), count: sphere?.spriteCount ?? field.spriteCount)
    var levels = HaloLevels()
    var scanner = HaloScanner()
    var random = TestRandom(seed: seed)
    var locked = false
    for frame in 0..<limit {
        let time = startAt + Double(frame) / fps
        // The original Halo display used six symbols per second.
        transmitter.levels(at: orb ? time : time * 6 / HaloTimeline.symbolRate, into: &levels)
        sprites.withUnsafeMutableBufferPointer {
            if let sphere {
                sphere.write(levels: levels, appearance: HaloAppearance(motionTime: time), transmitting: true, into: $0)
                return
            }
            field.write(levels: levels, appearance: HaloAppearance(motionTime: time, symbolPhase: HaloTimeline.position(at: time).phase), into: $0)
        }
        let pixels = camera.capture(sprites, random: &random)
        let status = pixels.withUnsafeBytes { buffer -> HaloScanner.Status in
            guard let image = HaloImage(width: camera.width, height: camera.height, bytesPerRow: camera.width * 4, pixels: buffer) else {
                return HaloScanner.Status()
            }
            return scanner.process(image, aim: aim, time: time)
        }
        locked = locked || status.locked
        if let found = status.message { return (found, frame + 1, locked) }
    }
    return (nil, limit, locked)
}

@Suite("Detector, end to end through a software camera")
struct DetectorTests {
    let message = syntheticMessage(seed: 60)

    @Test(arguments: 0..<12)
    func readsOrbAtDifferentPhases(phase: Int) {
        var camera = TestCamera()
        camera.rotation = Double(phase) * 0.53
        camera.squash = phase.isMultiple(of: 2) ? 1 : 0.8
        camera.scale = phase.isMultiple(of: 3) ? 98 : 170
        camera.noise = 0.015
        let target = syntheticMessage(seed: UInt64(phase + 1))
        let result = scan(target, camera: camera, startAt: Double(phase) + 0.37, limit: 60, orb: true)
        #expect((result.message == target) == true, "phase \(phase), locked \(result.everLocked)")
    }

    @Test(arguments: [-0.05, 0.05])
    func rectifiesTiltedOrb(perspective: Double) {
        var camera = TestCamera()
        camera.perspective = perspective
        camera.squash = 0.87
        camera.rotation = 0.61
        camera.scale = 132
        let result = scan(message, camera: camera, fps: 24, limit: 72, orb: true)
        #expect(result.message == message)
    }

    @Test func readsAHaloHeadOn() {
        let result = scan(message, camera: TestCamera())
        #expect(result.message == message)
        #expect(result.frames <= 40, "took \(result.frames) camera frames at 20 fps")
    }

    @Test(arguments: [0.6, 1.9, 3.3, 4.4, 5.8])
    func readsAtAnyRotation(rotation: Double) {
        var camera = TestCamera()
        camera.rotation = rotation
        #expect(scan(message, camera: camera).message == message)
    }

    @Test func readsASmallHaloOffCentre() {
        var camera = TestCamera()
        camera.scale = 105
        camera.centre = SIMD2(180, 300)
        camera.rotation = 0.8
        #expect(scan(message, camera: camera).message == message)
    }

    @Test func readsALargeHaloInAWideImage() {
        var camera = TestCamera()
        camera.width = 1280
        camera.height = 720
        camera.scale = 300
        camera.blur = 1.6
        #expect(scan(message, camera: camera, limit: 45).message == message)
    }

    @Test func readsATiltedScreen() {
        var camera = TestCamera()
        camera.squash = 0.8 // about 37 degrees off axis
        camera.rotation = 2.2
        #expect(scan(message, camera: camera).message == message)
    }

    @Test func toleratesSensorNoiseDimmingAndAGreyRoom() {
        var camera = TestCamera()
        camera.noise = 0.035
        camera.gain = 0.6
        camera.background = SIMD3(0.06, 0.06, 0.07)
        #expect(scan(message, camera: camera).message == message)
    }

    @Test func toleratesWashedOutColour() {
        var camera = TestCamera()
        camera.saturation = 0.45
        #expect(scan(message, camera: camera).message == message)
    }

    @Test func ignoresALampAndASmallWarmLightNearby() {
        var camera = TestCamera()
        camera.width = 640
        camera.scale = 150
        camera.centre = SIMD2(250, 240)
        camera.lamps = [(560, 90, 38), (590, 400, 3)]
        #expect(scan(message, camera: camera).message == message)
    }

    @Test func aDeviceRoleHaloReadsTheSame() {
        let device = syntheticMessage(seed: 61, role: .device)
        #expect(scan(device, camera: TestCamera()).message == device)
    }

    @Test func reportsNothingForEmptyOrRandomImages() {
        var random = TestRandom(seed: 62)
        var scanner = HaloScanner()
        for round in 0..<12 {
            let pixels: [UInt8] = (0..<(160 * 120 * 4)).map { _ in round == 0 ? 0 : UInt8.random(in: 0...255, using: &random) }
            let status = pixels.withUnsafeBytes { buffer in
                HaloImage(width: 160, height: 120, bytesPerRow: 640, pixels: buffer).map { scanner.process($0, time: Double(round) / 30) }
            }
            #expect(status?.message == nil)
            #expect(status?.locked == false)
        }
    }

    @Test func refusesImagesThatDoNotFitTheirBuffer() {
        let pixels = [UInt8](repeating: 0, count: 64 * 64 * 4)
        pixels.withUnsafeBytes { buffer in
            #expect(HaloImage(width: 64, height: 64, bytesPerRow: 256, pixels: buffer) != nil)
            #expect(HaloImage(width: 64, height: 65, bytesPerRow: 256, pixels: buffer) == nil)
            #expect(HaloImage(width: 65, height: 64, bytesPerRow: 256, pixels: buffer) == nil)
            #expect(HaloImage(width: 64, height: 64, bytesPerRow: 100, pixels: buffer) == nil)
            #expect(HaloImage(width: 0, height: 64, bytesPerRow: 256, pixels: buffer) == nil)
            #expect(HaloImage(width: -4, height: 64, bytesPerRow: 256, pixels: buffer) == nil)
            #expect(HaloImage(width: 100_000, height: 100_000, bytesPerRow: 400_000, pixels: buffer) == nil)
            #expect(HaloImage(width: 64, height: 64, bytesPerRow: .max, pixels: buffer) == nil)
        }
    }

    @Test func decorationLeavesTheComparisonReadable() {
        // The sphere and comets share the picture with the data. They add light to both cells of a pair alike, so they flatten the
        // contrast between the two. Over any cell they may add about as much light as that cell shows in its dim state (a bright
        // cell shows about four and a half times that), which still leaves a luminance difference well above the scanner's floor.
        let field = HaloParticleField(seed: 7)
        var sprites = [HaloSprite](repeating: HaloSprite(), count: field.spriteCount)
        let dataCount = HaloLayout.cellCount * HaloLayout.particlesPerCell
        let decoration = (dataCount + 42)...
        var worst: Float = 0
        for time in [0.0, 1.3, 4.7, 9.1] {
            sprites.withUnsafeMutableBufferPointer { field.write(levels: HaloLevels(), appearance: HaloAppearance(motionTime: time), into: $0) }
            for (index, cell) in HaloLayout.cells.enumerated() {
                let centre = HaloLayout.point(radius: cell.radius, angle: cell.angle)
                let half = 0.4 * min(cell.span * cell.radius, HaloLayout.bandWidth)
                var light: Float = 0
                for sprite in sprites[decoration] {
                    guard abs(Double(sprite.position.x) - centre.x) < half, abs(Double(sprite.position.y) - centre.y) < half else { continue }
                    light += sprite.alpha * sprite.radius * sprite.radius
                }
                let own = sprites[(index * HaloLayout.particlesPerCell)..<((index + 1) * HaloLayout.particlesPerCell)]
                let dim = own.reduce(Float(0)) { $0 + $1.alpha * $1.radius * $1.radius }
                worst = max(worst, light / dim)
            }
        }
        #expect(worst <= 2.6, "decoration adds \(Int(worst * 100)) % of a dim cell's light")
        #expect(sprites[decoration].allSatisfy { $0.alpha <= 0.85 && $0.radius <= 0.012 })
        #expect(field.spriteCount == 224 * 22 + 42 + 12000 + 16 * 26 + 280)
        #expect(MemoryLayout<HaloSprite>.stride == 32)
    }
}
