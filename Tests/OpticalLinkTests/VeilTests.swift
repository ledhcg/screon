import Foundation
import Testing
@testable import OpticalLink

@Suite("Hidden signal: code")
struct VeilCodeTests {
    @Test func symbolsSurviveNoiseThatFlipsManyBits() throws {
        var random = SplitMix64(seed: 3)
        for seed in UInt8(0)..<63 {
            let block = (0..<6).map { _ in UInt8(truncatingIfNeeded: random.next()) }
            let sent = VeilFrame.encode(seed: seed, block: block)
            #expect(sent.count == VeilLayout.dataBits)
            // About one bit in fifteen arrives with the wrong sign.
            let seen = sent.map { $0 + 1.15 * Float(random.triangular() + random.triangular()) }
            #expect(zip(sent, seen).count { $0 * $1 < 0 } > 0)
            #expect(VeilFrame.decode(seen) == VeilFrame.Decoded(seed: seed, block: block))
        }
    }

    @Test func noiseAndNonsenseAreRefused() {
        var random = SplitMix64(seed: 4)
        for _ in 0..<400 { #expect(VeilFrame.decode((0..<144).map { _ in Float(random.triangular()) }) == nil) }
        #expect(VeilFrame.decode([]) == nil)
        #expect(VeilFrame.decode([Float](repeating: 0, count: 144)) == nil)
        #expect(VeilFrame.decode([Float](repeating: .nan, count: 144)) == nil)
        #expect(VeilFrame.decode([Float](repeating: .infinity, count: 144)) == nil)
        #expect(VeilFrame.decode([Float](repeating: 1, count: 145)) == nil)
    }

    @Test func anyNineIndependentSymbolsRebuildTheMessage() {
        let message = syntheticMessage(seed: 12), transmitter = VeilTransmitter(message: message)
        var signal = VeilSignal(), worst = 0
        for start in 0..<63 {
            var receiver = VeilReceiver(), used = 0
            // Every fourth symbol is lost.
            for index in start..<(start + 63) where index % 4 != 3 {
                transmitter.signal(at: (Double(index) + 0.8) / VeilTransmitter.symbolRate, into: &signal)
                guard let frame = VeilFrame.decode(signal.data) else { Issue.record("clean symbol not read"); return }
                used += 1
                if case .complete(let read) = receiver.ingest(frame) {
                    #expect(read == message)
                    break
                }
            }
            #expect(receiver.collected == VeilFrame.sourceBlocks)
            worst = max(worst, used)
        }
        #expect(worst <= 18, "took \(worst) symbols")
    }

    @Test func aReceiverRefusesContradictionsAndBadFrames() {
        var receiver = VeilReceiver()
        #expect(receiver.ingest(.init(seed: 63, block: [0, 0, 0, 0, 0, 0])) == .rejected)
        #expect(receiver.ingest(.init(seed: 0, block: [1])) == .rejected)
        #expect(receiver.ingest(.init(seed: 0, block: [1, 2, 3, 4, 5, 6])) == .progress)
        #expect(receiver.ingest(.init(seed: 0, block: [1, 2, 3, 4, 5, 6])) == .repeated)
        #expect(receiver.ingest(.init(seed: 0, block: [9, 2, 3, 4, 5, 6])) == .rejected)
        #expect(receiver.collected == 0)
        // Nine blocks that agree with each other but are not a message.
        for seed in UInt8(0)..<8 { #expect(receiver.ingest(.init(seed: seed, block: [seed, 1, 2, 3, 4, 5])) == .progress) }
        #expect(receiver.ingest(.init(seed: 8, block: [8, 1, 2, 3, 4, 5])) == .rejected)
        #expect(receiver.collected == 0)
    }

    @Test func aLeanMovesTheInsideButNotTheOutline() {
        let pose = VeilPose(a: 90, b: 4, c: -3, d: 80, tx: 200, ty: 180)
        let leaned = pose.leaned(SIMD2(0.05, -0.03))
        for step in 0..<12 {
            let angle = Double(step) * .pi / 6
            #expect(pose.distance(of: leaned.map(SIMD2(cos(angle), sin(angle)))) < 1e-9)
        }
        let shift = leaned.map(.zero) - pose.map(.zero)
        #expect((shift * shift).sum() > 4)
        let found = VeilPose.ellipse(through: (0..<40).map { pose.map(SIMD2(cos(Double($0)), sin(Double($0)))) })
        #expect(abs((found?.scale ?? 0) - pose.scale) < 1e-6 && abs((found?.centre.x ?? 0) - 200) < 1e-6)
        #expect(VeilPose.ellipse(through: (0..<40).map { SIMD2(Double($0), 3) }) == nil)
        #expect(VeilPose.ellipse(through: []) == nil)
    }
}

@Suite("Hidden signal: through a software camera")
struct VeilScanTests {
    private func camera(_ change: (inout VeilCamera) -> Void) -> VeilCamera {
        var camera = VeilCamera.quick
        change(&camera)
        return camera
    }

    @Test(arguments: ["words on a plain screen", "blurred", "perspective, turned", "dim and grey", "warm light"])
    func reads(scene: String) {
        let camera = camera {
            switch scene {
            case "words on a plain screen": $0.side = 440; $0.words = true
            case "blurred": $0.blur = 1.5
            case "perspective, turned": $0.perspective = 0.05; $0.squash = 0.92; $0.rotation = 2.4
            case "dim and grey": $0.gain = 0.5; $0.ambient = SIMD3(0.012, 0.012, 0.014); $0.saturation = 0.6
            case "warm light": $0.balance = SIMD3(1.2, 1, 0.8)
            default: break
            }
        }
        let message = syntheticMessage(seed: 21)
        let outcome = camera.scan(message)
        #expect(outcome.message == message, "\(scene): locked \(outcome.everLocked) after \(outcome.pictures) pictures")
    }

    @Test(arguments: OrbPalette.allCases)
    func readsInEveryColour(palette: OrbPalette) throws {
        let base = syntheticMessage(seed: 31), name = PairingMessage.rendezvous(base.rendezvous, wearing: palette)
        let message = try PairingMessage(role: .mac, secret: base.secret, rendezvous: name, fingerprint: base.fingerprint, commitment: base.commitment)
        #expect(message.palette == palette)
        #expect(VeilCamera.quick.scan(message).message == message)
    }

    /// The code starts faint and gets firmer, which is what brings in a picture this poor.
    @Test func aFirmerCodeReadsWhereAFaintOneIsLost() {
        let message = syntheticMessage(seed: 22), poor = camera { $0.scale = 88; $0.blur = 1.4; $0.noise = 0.04 }
        #expect(poor.scan(message, strength: VeilTransmitter.firm).message == message)
        #expect(VeilTransmitter.strength(age: 0, palette: .aurora) == VeilTransmitter.faint)
        #expect(OrbPalette.allCases.allSatisfy { VeilTransmitter.strength(age: 60, palette: $0) == VeilTransmitter.firm })
    }

    @Test func anEmptyOrbOrADarkPictureReadsAsNothing() {
        let empty = VeilCamera.quick.scan(nil, seconds: 1.5)
        #expect(empty.message == nil && !empty.everLocked)
        var scanner = HaloScanner(), random = SplitMix64(seed: 8)
        for round in 0..<6 {
            let pixels = (0..<(200 * 200 * 4)).map { _ in round == 0 ? 0 : UInt8(truncatingIfNeeded: random.next()) }
            let status = pixels.withUnsafeBytes { HaloImage(width: 200, height: 200, bytesPerRow: 800, pixels: $0).map { scanner.process($0) } }
            #expect(status?.locked == false)
        }
    }

    @Test func onlyAnOrbInsideTheCircleCounts() {
        let message = syntheticMessage(seed: 23), aim = HaloAim(centre: SIMD2(210, 210), radius: 125)
        func look(_ x: Double, _ y: Double, _ scale: Double) -> VeilCamera.Outcome {
            camera { $0.side = 420; $0.centre = SIMD2(x, y); $0.scale = scale }.scan(message, seconds: 2.5, aim: aim)
        }
        #expect(look(215, 205, 100).message == message)
        for (x, y, scale) in [(265.0, 210.0, 100.0), (210, 210, 155), (320, 320, 90)] {
            let outcome = look(x, y, scale)
            #expect(outcome.message == nil && !outcome.everLocked, "orb at \(x), \(y), size \(scale)")
        }
        #expect(look(250, 210, 100).misplaced == [.offCentre])
    }
}
