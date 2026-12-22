// Deterministic optical experiments only. No network, recording, or real pairing material.
import Foundation

let arguments = CommandLine.arguments
let repetitions = min(64, max(1, arguments.count > 1 ? Int(arguments[1]) ?? 5 : 5))
/// Nil: as the app does it, faint at first and firmer with time.
let strength = arguments.count > 2 ? Float(arguments[2]) : nil

func camera(_ change: (inout VeilCamera) -> Void) -> VeilCamera {
    var camera = VeilCamera()
    change(&camera)
    return camera
}

let scenes: [(String, VeilCamera)] = [
    ("normal", camera { _ in }), ("large", camera { $0.side = 560; $0.scale = 210; $0.blur = 1.4 }),
    ("small", camera { $0.scale = 110 }), ("tiny", camera { $0.scale = 90 }), ("blur", camera { $0.blur = 2 }),
    ("tilt", camera { $0.squash = 0.85; $0.rotation = 0.5 }), ("perspective", camera { $0.perspective = 0.05; $0.squash = 0.92 }),
    ("turned", camera { $0.rotation = 2.4 }), ("dim", camera { $0.gain = 0.45; $0.ambient = SIMD3(0.012, 0.012, 0.014) }),
    ("words", camera { $0.side = 620; $0.words = true }), ("screen 1x", camera { $0.screenRadius = 139.5; $0.words = true; $0.side = 620 }),
    ("1x, small", camera { $0.screenRadius = 139.5; $0.scale = 105; $0.words = true }),
    ("noise", camera { $0.noise = 0.06 }), ("grey", camera { $0.saturation = 0.5 }), ("warm", camera { $0.balance = SIMD3(1.2, 1, 0.8) }),
]

func message(_ number: Int) throws -> PairingMessage {
    var random = SplitMix64(seed: UInt64(number) &+ 99)
    func bytes(_ count: Int) -> [UInt8] { (0..<count).map { _ in UInt8(truncatingIfNeeded: random.next()) } }
    // Every palette gets its turn: they do not all read equally well.
    let palette = OrbPalette.allCases[number % OrbPalette.allCases.count]
    return try PairingMessage(role: .mac, secret: bytes(16), rendezvous: PairingMessage.rendezvous(bytes(4), wearing: palette), fingerprint: bytes(16), commitment: bytes(16))
}

print("strength \(strength.map { "\($0)" } ?? "as in the app"), 24 pictures a second, 8 s limit")
for (name, camera) in scenes {
    var times: [Double] = [], wrong = 0
    for number in 0..<repetitions {
        let sent = try message(number), outcome = camera.scan(sent, seconds: 8, seed: UInt64(number), strength: strength)
        if outcome.message == sent { times.append(Double(outcome.pictures) / 24) } else {
            if outcome.message != nil { wrong += 1 }
            print("  missed: \(name) \(number) \(sent.palette) locked \(outcome.everLocked)")
        }
    }
    times.sort()
    let summary = times.isEmpty ? "-" : String(format: "median %.2f s, worst %.2f s", times[times.count / 2], times[times.count - 1])
    print("\(name): \(times.count)/\(repetitions) read, \(summary), \(wrong) wrong")
}
