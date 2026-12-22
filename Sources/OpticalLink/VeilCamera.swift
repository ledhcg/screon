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
    var ambient = SIMD3<Float>(0.0024, 0.0024, 0.0027) // the background of an orb, 080809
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

    // MARK: What makes real scans hard

    /// Pictures a second, and the share of them that never arrive.
    var rate = 24.0
    var dropped = 0.0
    /// Seconds each picture line collects light, and seconds from the first line to the last (rolling shutter). Both mix what the screen
    /// showed at different times into one picture.
    var exposure = 0.0
    var readout = 0.0
    /// Hand movement in pixels, and smear along it.
    var shake = 2.5
    /// A soft white reflection: strength in linear light.
    var glare: Float = 0
    /// Share of the globe's width a finger covers from the lower right.
    var finger = 0.0
    /// Colour stripes from the grids of screen and sensor beating against each other.
    var moire: Float = 0
    /// Local tone curve: 1 is none, less lifts the dark.
    var curve: Float = 1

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
        let side = Int(screenRadius * 2.7)
        return capture([screen(sprites, side: side, radius: screenRadius)], refresh: 1, frame: frame, random: &random)
    }

    /// `displays`: what the screen showed from the moment the first line opened, one entry per refresh.
    private func capture(_ displays: [[SIMD3<Float>]], refresh: Double, frame: Int, random: inout SplitMix64) -> [UInt8] {
        let screenSide = Int(screenRadius * 2.7)
        let middle = centre ?? SIMD2(repeating: Double(side) / 2)
        let cx = middle.x + sin(Double(frame) * 10.1 / rate) * shake, cy = middle.y + cos(Double(frame) * 7.4 / rate) * shake // an unsteady hand
        let c = cos(rotation), s = sin(rotation)
        // First the light that falls on each camera pixel, then the lens.
        var sharp = [SIMD3<Float>](repeating: .zero, count: side * side)
        for line in 0..<side {
            // The refreshes this line saw, by how long.
            let opened = readout * Double(line) / Double(side) / refresh, closed = opened + max(1e-6, exposure / refresh)
            let seen = displays.indices.map { Float(max(0, min(closed, Double($0 + 1)) - max(opened, Double($0)))) }
            let whole = max(1e-9, seen.reduce(0, +)), shares = displays.count == 1 ? [1] : seen.map { $0 / whole }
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
                    if sx >= 0, sy >= 0, sx < screenSide, sy < screenSide {
                        for (index, share) in shares.enumerated() where share > 0 { sum += displays[index][sy * screenSide + sx] * share }
                    }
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
        if glare > 0 || finger > 0 || moire > 0 {
            for line in 0..<side {
                for column in 0..<side {
                    let u = (Double(column) - cx) / scale, v = (Double(line) - cy) / scale, index = line * side + column
                    if finger > 0, u + v > 1.41 - 2 * finger * 1.41 { light[index] = SIMD3(0.02, 0.011, 0.008) }
                    if glare > 0 { light[index] += SIMD3(repeating: glare * Float(exp(-((u + 0.35) * (u + 0.35) + (v + 0.3) * (v + 0.3)) / 0.18))) }
                    if moire > 0 {
                        let wave = Float(sin(u * 31 + v * 9 + sin(v * 4))), beat = Float(sin(u * 12 - v * 27))
                        light[index] *= SIMD3(1 + moire * wave, 1 - moire * wave, 1 + moire * beat)
                    }
                }
            }
        }
        for index in light.indices { light[index] += ambient }
        let picture = light.map { value -> SIMD3<Float> in
            let grey = value.sum() / 3, mixed = (SIMD3(repeating: grey) + (value - grey) * saturation) * balance
            let bent = curve == 1 ? mixed : SIMD3(powf(max(0, mixed.x), curve), powf(max(0, mixed.y), curve), powf(max(0, mixed.z), curve))
            return SIMD3(Self.encode(bent.x), Self.encode(bent.y), Self.encode(bent.z))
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
        var seconds = 0.0
        var everLocked = false
        var misplaced: Set<HaloAim.Placement> = []
    }

    /// Shows `message` (nil: an orb that carries nothing) and scans it for up to `seconds`.
    func scan(_ message: PairingMessage?, seconds: Double = 4, seed: UInt64 = 1, aim: HaloAim? = nil, strength: Float? = nil) -> Outcome {
        let transmitter = message.map(VeilTransmitter.init(message:))
        var field = SphereParticleField()
        var sprites = [HaloSprite](repeating: HaloSprite(), count: field.spriteCount)
        var signal = VeilSignal(), scanner = HaloScanner(), random = SplitMix64(seed: seed), outcome = Outcome()
        let refresh = 1.0 / 60, screenSide = Int(screenRadius * 2.7), refreshes = exposure + readout > 0 ? Int(((exposure + readout) / refresh).rounded(.up)) + 1 : 1
        var shown: [Int: [SIMD3<Float>]] = [:]
        for frame in 0..<Int(seconds * rate) {
            if dropped > 0, random.unit() < dropped { continue }
            let first = Int((Double(frame) / rate / refresh).rounded(.down))
            shown = shown.filter { $0.key >= first }
            for step in first..<(first + refreshes) where shown[step] == nil {
                let age = refreshes == 1 ? Double(frame) / rate : Double(step) * refresh, time = 0.31 + Double(seed) * 1.7 + age
                transmitter?.signal(at: time, into: &signal)
                sprites.withUnsafeMutableBufferPointer {
                    field.write(signal: transmitter == nil ? nil : signal,
                        // As on a real screen: faint at first, firmer the longer it takes.
                        strength: strength ?? VeilTransmitter.strength(age: age, palette: message?.palette ?? .glacierGold),
                        colors: (message?.palette ?? .glacierGold).colors, appearance: HaloAppearance(motionTime: time), into: $0)
                }
                shown[step] = screen(sprites, side: screenSide, radius: screenRadius)
            }
            let displays = (first..<(first + refreshes)).compactMap { shown[$0] }
            let pixels = capture(displays, refresh: refresh, frame: frame, random: &random)
            let status = pixels.withUnsafeBytes { buffer in
                HaloImage(width: side, height: side, bytesPerRow: side * 4, pixels: buffer).map { scanner.process($0, aim: aim, time: Double(frame) / rate) }
            }
            outcome.pictures = frame + 1 // of those taken, lost ones included
            outcome.seconds = Double(frame + 1) / rate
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
