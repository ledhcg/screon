#if DEBUG
import Foundation

/// A software camera for the hidden signal. Light adds up linearly, the lens blurs it, the camera encodes it as sRGB, adds noise and
/// keeps colour at half resolution, as phone cameras do.
///
/// For tests and `Tools/orb-benchmark` only. It lives here, and not with the tests, because this module is optimised even in debug builds:
/// without that a single scan takes a minute. It is not part of a release build.
struct VeilCamera {
    var side = 440
    /// Pixels per globe radius.
    var scale = 150.0
    var centre: SIMD2<Double>?
    var rotation = 0.1
    var squash = 1.0
    var perspective = 0.0
    var blur = 1.1
    var gain: Float = 1
    var ambient = SIMD3<Float>(0.002, 0.004, 0.005)
    var saturation: Float = 1
    var noise: Float = 0.02
    var balance = SIMD3<Float>(1, 1, 1)

    private static func encode(_ value: Float) -> Float {
        let v = min(1, max(0, value))
        return v <= 0.0031308 ? 12.92 * v : 1.055 * powf(v, 1 / 2.4) - 0.055
    }

    private static let decode: [Float] = (0..<256).map { index in
        let v = Float(index) / 255
        return v <= 0.04045 ? v / 12.92 : powf((v + 0.055) / 1.055, 2.4)
    }

    /// What the screen really emits: stars at least 0.55 pixels wide (as the renderer draws them), every pixel cut off at full white and
    /// stored in 8 bits. The loss happens here, pixel by pixel, before any lens can average it.
    private func screen(_ sprites: [HaloSprite], side: Int, radius: Double) -> [SIMD3<Float>] {
        var light = [SIMD3<Float>](repeating: .zero, count: side * side)
        let middle = Double(side) / 2
        for sprite in sprites where sprite.alpha > 0.001 {
            let x = middle + radius * Double(sprite.position.x) - 0.5, y = middle + radius * Double(sprite.position.y) - 0.5
            let natural = radius * Double(sprite.radius), drawn = max(0.55, natural), reach = Int((3.2 * drawn).rounded(.up))
            let colour = sprite.color * (sprite.alpha * Float(natural * natural / (drawn * drawn))), falloff = Float(-1 / (2 * drawn * drawn))
            let columns = max(0, Int(x) - reach)..<max(0, min(side, Int(x) + reach + 1)), lines = max(0, Int(y) - reach)..<max(0, min(side, Int(y) + reach + 1))
            for line in lines {
                let dy = Float(Double(line) - y)
                for column in columns {
                    let dx = Float(Double(column) - x)
                    light[line * side + column] += colour * expf((dx * dx + dy * dy) * falloff)
                }
            }
        }
        for index in light.indices {
            let v = light[index]
            light[index] = SIMD3(
                Self.decode[Int(Self.encode(v.x) * 255 + 0.5)], Self.decode[Int(Self.encode(v.y) * 255 + 0.5)], Self.decode[Int(Self.encode(v.z) * 255 + 0.5)]
            )
        }
        return light
    }

    /// Pixels of the screen per globe radius: 279 is the Mac's orb on a Retina display, 139.5 on one without.
    var screenRadius = 279.0
    /// White words under the globe, as in the pairing window.
    var words = false

    /// Small pictures of a small screen: harder than most real scans, and quick enough for a debug build. `Tools/orb-benchmark` runs the
    /// full sizes.
    static let quick: VeilCamera = {
        var camera = VeilCamera()
        camera.side = 330
        camera.scale = 112
        camera.screenRadius = 139.5
        return camera
    }()

    func capture(_ sprites: [HaloSprite], frame: Int, random: inout SplitMix64) -> [UInt8] {
        let screenSide = Int(screenRadius * 2.7), display = screen(sprites, side: screenSide, radius: screenRadius)
        let middle = centre ?? SIMD2(repeating: Double(side) / 2)
        let cx = middle.x + sin(Double(frame) * 0.42) * 2.5, cy = middle.y + cos(Double(frame) * 0.31) * 2.5 // an unsteady hand
        let c = cos(rotation), s = sin(rotation)
        // First the light that falls on each camera pixel, then the lens.
        var sharp = [SIMD3<Float>](repeating: .zero, count: side * side)
        for line in 0..<side {
            for column in 0..<side {
                var sum = SIMD3<Float>.zero
                for part in 0..<9 {
                    // Undo rotation, tilt and perspective: which spot of the globe does this part of the pixel see?
                    let px = Double(column) + Double(part % 3) / 3 - 1.0 / 3 - cx, py = Double(line) + Double(part / 3) / 3 - 1.0 / 3 - cy
                    let a = (px * c + py * s) / scale, b = (py * c - px * s) / scale
                    let depth = squash - perspective * b
                    guard depth > 0.1 else { continue }
                    let v = b / depth, u = a * (1 + perspective * v)
                    let sx = Int((u * screenRadius + Double(screenSide) / 2).rounded(.down)), sy = Int((v * screenRadius + Double(screenSide) / 2).rounded(.down))
                    if sx >= 0, sy >= 0, sx < screenSide, sy < screenSide { sum += display[sy * screenSide + sx] }
                }
                sharp[line * side + column] = sum / 9 * gain
            }
        }
        let reach = max(1, Int((2.5 * blur).rounded(.up)))
        var kernel = (-reach...reach).map { Float(exp(-Double($0 * $0) / (2 * blur * blur))) }
        let total = kernel.reduce(0, +)
        for index in kernel.indices { kernel[index] /= total }
        var across = [SIMD3<Float>](repeating: .zero, count: side * side), light = across
        for line in 0..<side {
            for column in reach..<(side - reach) {
                var sum = SIMD3<Float>.zero
                for k in 0...(2 * reach) { sum += sharp[line * side + column + k - reach] * kernel[k] }
                across[line * side + column] = sum
            }
        }
        for line in reach..<(side - reach) {
            for column in 0..<side {
                var sum = SIMD3<Float>.zero
                for k in 0...(2 * reach) { sum += across[(line + k - reach) * side + column] * kernel[k] }
                light[line * side + column] = sum
            }
        }
        if words {
            for line in 0..<side {
                for column in 0..<side {
                    let u = (Double(column) - cx) / scale, v = (Double(line) - cy) / scale
                    // Letters: strokes and gaps, a headline and two lines of small print.
                    let headline = (1.40...1.56).contains(v) && abs(u) < 1.35, small = (1.66...1.74).contains(v) || (1.80...1.88).contains(v)
                    if headline || (small && abs(u) < 1.15), sin(u * 95) + sin(u * 41 + v * 60) > 0.2 { light[line * side + column] = SIMD3(repeating: headline ? 0.8 : 0.35) }
                }
            }
        }
        for index in light.indices { light[index] += ambient }
        let picture = light.map { value -> SIMD3<Float> in
            let grey = value.sum() / 3, mixed = (SIMD3(repeating: grey) + (value - grey) * saturation) * balance
            return SIMD3(Self.encode(mixed.x), Self.encode(mixed.y), Self.encode(mixed.z))
                + SIMD3(Float(random.triangular()), Float(random.triangular()), Float(random.triangular())) * noise
        }
        let weights = SIMD3<Float>(0.2126, 0.7152, 0.0722)
        var bytes = [UInt8](repeating: 255, count: side * side * 4)
        for line in stride(from: 0, to: side - 1, by: 2) {
            for column in stride(from: 0, to: side - 1, by: 2) {
                let block = [line * side + column, line * side + column + 1, (line + 1) * side + column, (line + 1) * side + column + 1]
                var red: Float = 0, blue: Float = 0
                for index in block {
                    let luma = (picture[index] * weights).sum()
                    red += (picture[index].x - luma) / 4
                    blue += (picture[index].z - luma) / 4
                }
                for index in block {
                    let luma = (picture[index] * weights).sum(), r = luma + red, b = luma + blue
                    let g = (luma - weights.x * r - weights.z * b) / weights.y
                    bytes[4 * index] = UInt8(min(255, max(0, b * 255)))
                    bytes[4 * index + 1] = UInt8(min(255, max(0, g * 255)))
                    bytes[4 * index + 2] = UInt8(min(255, max(0, r * 255)))
                }
            }
        }
        return bytes
    }

    struct Outcome {
        var message: PairingMessage?
        /// Pictures looked at.
        var pictures = 0
        var everLocked = false
        var misplaced: Set<HaloAim.Placement> = []
    }

    /// Shows `message` (nil: an orb that carries nothing) at 24 pictures a second for up to `seconds`.
    func scan(_ message: PairingMessage?, seconds: Double = 4, seed: UInt64 = 1, aim: HaloAim? = nil, strength: Float? = nil) -> Outcome {
        let transmitter = message.map(VeilTransmitter.init(message:))
        var field = SphereParticleField()
        var sprites = [HaloSprite](repeating: HaloSprite(), count: field.spriteCount)
        var signal = VeilSignal(), scanner = HaloScanner(), random = SplitMix64(seed: seed), outcome = Outcome()
        for frame in 0..<Int(seconds * 24) {
            let time = 0.31 + Double(seed) * 1.7 + Double(frame) / 24
            transmitter?.signal(at: time, into: &signal)
            sprites.withUnsafeMutableBufferPointer {
                field.write(signal: transmitter == nil ? nil : signal,
                    // As on a real screen: faint at first, firmer the longer it takes.
                    strength: strength ?? VeilTransmitter.strength(age: Double(frame) / 24, palette: message?.palette ?? .glacierGold),
                    colors: (message?.palette ?? .glacierGold).colors, appearance: HaloAppearance(motionTime: time), into: $0)
            }
            let pixels = capture(sprites, frame: frame, random: &random)
            let status = pixels.withUnsafeBytes { buffer in
                HaloImage(width: side, height: side, bytesPerRow: side * 4, pixels: buffer).map { scanner.process($0, aim: aim) }
            }
            outcome.pictures = frame + 1
            outcome.everLocked = outcome.everLocked || status?.locked == true
            if let misplaced = status?.misplaced { outcome.misplaced.insert(misplaced) }
            if let found = status?.message {
                outcome.message = found
                return outcome
            }
        }
        return outcome
    }
}
#endif
