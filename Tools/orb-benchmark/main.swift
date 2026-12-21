// Deterministic optical experiments only. No network, recording, or real pairing material.
import Foundation

struct Scene {
    var name: String
    var radius = 128.0
    var sigma = 0.8
    var gain: Float = 1
    var ambient: Float = 0.006
    var tilt = 1.0
    var perspective = 0.0
    var saturation: Float = 1
    var drop = 0
}

let baseline = [
    Scene(name: "normal"),
    Scene(name: "small", radius: 77),
    Scene(name: "blur", sigma: 1.65),
    Scene(name: "dim", gain: 0.5, ambient: 0.025),
    Scene(name: "tilt", tilt: 0.80),
    Scene(name: "perspective", tilt: 0.87, perspective: 0.045),
    Scene(name: "colour", saturation: 0.45),
    Scene(name: "loss", drop: 3)
]

let stress = [
    Scene(name: "combined", radius: 95, sigma: 1.2, gain: 0.68, ambient: 0.02, tilt: 0.82,
          perspective: -0.052, saturation: 0.75, drop: 5),
    Scene(name: "mixed", radius: 115, sigma: 1, gain: 0.9, ambient: 0.01, tilt: 0.9, perspective: 0.032),
    Scene(name: "edge", radius: 70, sigma: 1.5, gain: 0.5, ambient: 0.04, tilt: 0.72,
          perspective: 0.08, saturation: 0.5),
    Scene(name: "negative")
]
let heldOut = ProcessInfo.processInfo.environment["ORB_STRESS"] == "1" || ProcessInfo.processInfo.environment["ORB_DISTANCE"] == "1"
// Change only the apparent size to simulate physically moving closer.
// No image is digitally resized.
let reach = ProcessInfo.processInfo.environment["ORB_DISTANCE"] == "1"
let scenes = reach ? [70, 95, 125].map { size -> Scene in
    var scene = stress[2]
    scene.radius = Double(size)
    scene.name = "radius" + String(size)
    return scene
} : (heldOut ? stress : baseline)

// Convolution with a unit-integral Gaussian. Blur must not increase emitted energy.
func capture(_ sprites: [HaloSprite], _ scene: Scene, angle: Double, frame: Int) -> [UInt8] {
    let n = 336
    var light = [SIMD3<Float>](repeating: .zero, count: n*n)
    let c = cos(angle), s = sin(angle)
    let cx = 168 + sin(Double(frame) * 0.42) * 2
    let cy = 168 + cos(Double(frame) * 0.31) * 2
    for sprite in sprites where sprite.alpha > 0.0001 {
        let u = Double(sprite.position.x), v = Double(sprite.position.y)
        let scale = scene.radius / (1 + scene.perspective * v)
        let x = cx + scale * (u*c - v*s*scene.tilt)
        let y = cy + scale * (u*s + v*c*scene.tilt)
        let r = scale * Double(sprite.radius)
        let variance = r*r + scene.sigma*scene.sigma
        let radius = Int(ceil(3 * sqrt(variance)))
        let amplitude = sprite.color * (scene.gain * sprite.alpha * Float(r*r/variance))
        let loX = max(0, Int(x)-radius), hiX = min(n-1, Int(x)+radius)
        let loY = max(0, Int(y)-radius), hiY = min(n-1, Int(y)+radius)
        guard loX <= hiX, loY <= hiY else { continue }
        for j in loY...hiY {
            let dy = Double(j)-y
            for i in loX...hiX {
                let dx = Double(i)-x
                light[j*n+i] += amplitude * expf(Float(-(dx*dx+dy*dy)/(2*variance)))
            }
        }
    }
    var bytes = [UInt8](repeating: 255, count: n*n*4)
    for (i, rgb) in light.enumerated() {
        let offset = scene.ambient + rgb.sum()/3 * (1-scene.saturation)
        for k in 0..<3 {
            bytes[4*i+2-k] = UInt8(min(255, max(0, (rgb[k]*scene.saturation+offset)*255)))
        }
    }
    return bytes
}

struct Variant {
    let name: String
    let hz: Double
    let moving: Bool
    var brighter = false
    var rectify = false
}

#if ORB_REFERENCE
let variants = [Variant(name: "v1", hz: 6, moving: false),
                Variant(name: "clock", hz: 8, moving: false),
                Variant(name: "motion", hz: 6, moving: true),
                Variant(name: "both", hz: 8, moving: true),
                Variant(name: "signal", hz: 8, moving: true, brighter: true),
                Variant(name: "projective", hz: 8, moving: true, brighter: true, rectify: true),
                Variant(name: "flow", hz: 8, moving: true, brighter: true, rectify: true)]

#else
let variants = [Variant(name: "integrated", hz: HaloTimeline.symbolRate, moving: false)]
#endif

func trial(_ scene: Scene, _ variant: Variant, _ seed: Int) throws {
    let message = try PairingMessage(role: .mac, secret: Array(0..<16), rendezvous: [UInt8(seed),2,3,4],
                                     fingerprint: Array(16..<32), commitment: Array(32..<48))
    let transmitter = HaloTransmitter(message: message)
    let field = SphereParticleField(seed: message.styleSeed)
    var sprites = [HaloSprite](repeating: HaloSprite(), count: field.spriteCount)
    var levels = HaloLevels(), scanner = HaloScanner()
    #if ORB_REFERENCE
    var probe = Probe()
    var flow = Flow(count: sprites.count)
    #endif
    var previous: [UInt8] = []
    var rng = SplitMix64(seed: UInt64(seed))
    let fps = seed.isMultiple(of: 2) ? 30 : 24
    var lock = -1, complete = -1, rank = 0
    var costs = [Double]()
    for frame in 0..<(fps * 3) {
        if scene.drop > 0 && frame % scene.drop == 1 { continue }
        let t = 0.073 + Double(seed)*0.831 + Double(frame)/Double(fps)
        transmitter.levels(at: t * variant.hz / HaloTimeline.symbolRate, into: &levels)
        sprites.withUnsafeMutableBufferPointer {
            field.write(levels: levels, appearance: HaloAppearance(motionTime: t), transmitting: scene.name != "negative", into: $0)
        }
        #if ORB_REFERENCE
        if variant.name == "flow" && scene.name != "negative" {
            flow.apply(field, time: t, levels: levels, sprites: &sprites)
        }
        if variant.brighter {
            let first = sprites.count - 42 - HaloLayout.cellCount * HaloLayout.particlesPerCell
            for i in first..<(sprites.count-42) {
                sprites[i].alpha *= 2.15
            }
        }
        if variant.moving {
            // Rotate registration, carrier and decorative projection together.
            let a = Float(t) * .pi/12
            let c = cosf(a), s = sinf(a)
            for i in sprites.indices {
                let p = sprites[i].position
                sprites[i].position = SIMD2(c*p.x-s*p.y, s*p.x+c*p.y)
            }
        }
        #endif
        var bytes = capture(sprites, scene, angle: Double(seed)*0.83, frame: frame)
        if heldOut {
            // A row-dependent two-frame blend approximates a straddled refresh.
            // It is not a calibrated rolling-shutter or exposure simulator.
            let clean = bytes
            for i in stride(from: 0, to: bytes.count, by: 4) {
                let mix = scene.name == "mixed" && !previous.isEmpty ? Double(i)/Double(bytes.count)*0.8 : 0
                let noise = (rng.unit()-0.5)*5
                for k in i..<(i+3) {
                    let old = previous.isEmpty ? 0 : Double(previous[k])
                    let value = Double(bytes[k])*(1-mix) + old*mix + noise
                    bytes[k] = UInt8(clamping: Int(value.rounded()))
                }
            }
            previous = clean
        }
        let start = DispatchTime.now().uptimeNanoseconds
        let status = bytes.withUnsafeBytes { buffer -> HaloScanner.Status in
            guard let image = HaloImage(width: 336, height: 336, bytesPerRow: 1344, pixels: buffer) else { return .init() }
            #if ORB_REFERENCE
            if variant.rectify { return probe.process(image) }
            #endif
            return scanner.process(image)
        }
        costs.append(Double(DispatchTime.now().uptimeNanoseconds - start)/1e6)
        if lock < 0 && status.locked { lock = frame }
        rank = max(rank, status.collected)
        if let decoded = status.message {
            precondition(scene.name != "negative" && decoded == message, "Incorrect payload")
            complete = frame
            break
        }
    }
    costs.sort()
    print("\(variant.name),\(scene.name),\(seed),\(fps),\(lock),\(complete),\(rank),\(costs[costs.count/2])")
}

let repetitions = min(64, max(1, Int(CommandLine.arguments.dropFirst().first ?? "6") ?? 6))
print("variant,scene,seed,fps,first_lock_frame,complete_frame,peak_rank,median_scan_ms")
let offset = reach ? 170 : (heldOut ? 100 : 0)
for seed in offset..<(offset+repetitions) {
    for scene in scenes {
        for variant in variants where CommandLine.arguments.count < 3 || CommandLine.arguments.dropFirst(2).contains(variant.name) { try trial(scene, variant, seed) }
    }
}
