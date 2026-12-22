// Deterministic optical experiments only. No network, recording, or real pairing material.
import Foundation

let arguments = CommandLine.arguments
let repetitions = min(64, max(1, arguments.count > 1 ? Int(arguments[1]) ?? 5 : 5))
/// Nil: as the app does it, faint at first and firmer with time.
let strength = arguments.count > 2 ? Float(arguments[2]) : nil // "-" for the default

func camera(_ change: (inout VeilCamera) -> Void) -> VeilCamera {
    var camera = VeilCamera()
    change(&camera)
    return camera
}

/// A phone at 30 pictures a second with a rolling shutter: how scans really look. The scenes build on it.
func phone(_ change: (inout VeilCamera) -> Void) -> VeilCamera {
    camera { $0.rate = 30; $0.exposure = 1.0 / 60; $0.readout = 1.0 / 60; $0.words = true; $0.side = 620; $0.screenRadius = 165; change(&$0) }
}

let scenes: [(String, VeilCamera)] = [
    ("ideal", camera { _ in }), ("phone", phone { _ in }), ("60 fps", phone { $0.rate = 60 }),
    ("long exposure", phone { $0.exposure = 1.0 / 30; $0.readout = 1.0 / 40 }), ("small", phone { $0.scale = 100 }), ("blur", phone { $0.blur = 2.2 }),
    ("perspective", phone { $0.perspective = 0.06; $0.squash = 0.88; $0.rotation = 0.6 }), ("shaky", phone { $0.shake = 11 }),
    ("dim room", phone { $0.gain = 0.35; $0.noise = 0.04 }), ("grey light", phone { $0.ambient = SIMD3(0.03, 0.03, 0.03); $0.saturation = 0.5 }),
    ("glare", phone { $0.glare = 0.25 }), ("finger", phone { $0.finger = 0.22 }), ("moire", phone { $0.moire = 0.25 }),
    ("tone curve", phone { $0.curve = 0.75 }), ("night shift", phone { $0.balance = SIMD3(1.5, 1, 0.5) }), ("half lost", phone { $0.dropped = 0.5 }),
    ("all at once", phone { $0.scale = 115; $0.blur = 1.6; $0.noise = 0.035; $0.glare = 0.1; $0.moire = 0.12; $0.shake = 6; $0.gain = 0.6; $0.dropped = 0.2; $0.curve = 0.85; $0.squash = 0.9 }),
]

func message(_ number: Int) throws -> PairingMessage {
    var random = SplitMix64(seed: UInt64(number) &+ 99)
    func bytes(_ count: Int) -> [UInt8] { (0..<count).map { _ in UInt8(truncatingIfNeeded: random.next()) } }
    // Every palette gets its turn: they do not all read equally well.
    let palette = OrbPalette.allCases[number % OrbPalette.allCases.count]
    return try PairingMessage(role: .mac, secret: bytes(16), rendezvous: PairingMessage.rendezvous(bytes(4), wearing: palette), fingerprint: bytes(16), commitment: bytes(16))
}

let only = arguments.count > 3 ? arguments[3].split(separator: ",").map(String.init) : []
print("strength \(strength.map { "\($0)" } ?? "as in the app"), 8 s limit")
let chosen = scenes.filter { only.isEmpty || only.contains($0.0) }, messages = try (0..<repetitions).map(message)
struct Result: Sendable { var seconds = 0.0; var read = false, wrong = false }
let results = UnsafeMutableBufferPointer<Result>.allocate(capacity: chosen.count * repetitions)
results.initialize(repeating: Result())
nonisolated(unsafe) let shared = results
DispatchQueue.concurrentPerform(iterations: results.count) { [chosen, messages, repetitions, strength] index in
    let number = index % repetitions, sent = messages[number]
    let outcome = chosen[index / repetitions].1.scan(sent, seconds: 8, seed: UInt64(number), strength: strength)
    shared[index] = Result(seconds: outcome.seconds, read: outcome.message == sent, wrong: outcome.message != nil && outcome.message != sent)
}
for (index, scene) in chosen.enumerated() {
    let mine = results[(index * repetitions)..<((index + 1) * repetitions)], times = mine.filter(\.read).map(\.seconds).sorted()
    let summary = times.isEmpty ? "-" : String(format: "median %.2f s, worst %.2f s", times[times.count / 2], times[times.count - 1])
    print("\(scene.0): \(times.count)/\(repetitions) read, \(summary), \(mine.count { $0.wrong }) wrong")
}
