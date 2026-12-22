import Foundation
import Testing
@testable import OpticalLink

@Suite("Hidden signal: code")
struct VeilCodeTests {
    /// Feeds pictures of a noisy signal straight to the receiver. Returns the message and the seconds it took.
    private func receive(
        _ message: PairingMessage, noise: Float, from start: Double, rate: Double = 30, keep: Double = 1, seconds: Double = 8,
        standing: Float = 0, receiver: inout VeilReceiver
    ) -> (message: PairingMessage, seconds: Double)? {
        let transmitter = VeilTransmitter(message: message)
        var signal = VeilSignal(), random = SplitMix64(seed: UInt64(start * 1000) + 5)
        let stain = (0..<VeilLayout.dataBits).map { _ in standing * Float(random.triangular()) * 2 }
        for picture in 0..<Int(seconds * rate) {
            let time = Double(picture) / rate
            guard random.unit() < keep else { continue }
            transmitter.signal(at: start + time, into: &signal)
            let bits = zip(signal.data, stain).map { $0 + $1 + noise * 1.73 * Float(random.triangular() + random.triangular()) }
            let look = VeilLook(time: 700 + time, sync: signal.sync / (1 + noise * noise).squareRoot(), bits: bits)
            if let read = receiver.ingest(look) { return (read, time) }
        }
        return nil
    }

    @Test func aboutFourSymbolsAreEnoughWhereverAScanBegins() throws {
        let message = syntheticMessage(seed: 12)
        for symbol in 0..<32 {
            var receiver = VeilReceiver()
            let result = try #require(receive(message, noise: 0.3, from: 3 + (Double(symbol) + 0.37) / 8, receiver: &receiver))
            #expect(result.message == message)
            #expect(result.seconds < 0.75, "\(result.seconds) s from symbol \(symbol)")
        }
    }

    @Test func noiseLostPicturesAndStainsOnlyCostTime() throws {
        let message = syntheticMessage(seed: 13)
        for (noise, keep, standing) in [(Float(1.5), 1.0, Float(0)), (0.5, 0.4, 0), (0.5, 1, 1.5), (1, 0.6, 1)] {
            var receiver = VeilReceiver()
            let result = try #require(receive(message, noise: noise, from: 1.21, keep: keep, standing: standing, receiver: &receiver))
            #expect(result.message == message)
        }
    }

    /// The Mac shows a new code every minute. A scan that runs across the change reads the new one, never a mixture.
    @Test func aCodeRefreshedInTheMiddleOfAScanIsRead() throws {
        let old = VeilTransmitter(message: syntheticMessage(seed: 14)), new = VeilTransmitter(message: syntheticMessage(seed: 15))
        var receiver = VeilReceiver(), signal = VeilSignal(), read: PairingMessage?
        for picture in 0..<90 where read == nil {
            let time = Double(picture) / 30
            (time < 0.3 ? old : new).signal(at: 5 + time, into: &signal)
            read = receiver.ingest(VeilLook(time: time, sync: signal.sync * 0.7, bits: signal.data))
        }
        #expect(read == new.message)
    }

    @Test func noiseNeverBecomesAMessage() {
        var random = SplitMix64(seed: 4)
        for _ in 0..<4 {
            var receiver = VeilReceiver()
            for picture in 0..<150 {
                // The worst case: a perfect beat, and nothing behind it.
                let time = Double(picture) / 30, sync = Float(cos(.pi * 8 * time)) * 0.8
                #expect(receiver.ingest(VeilLook(time: time, sync: sync, bits: (0..<144).map { _ in Float(random.triangular()) })) == nil)
            }
            #expect(receiver.collected < VeilReceiver.steps)
        }
        for _ in 0..<40 {
            #expect(VeilSolver.solve((0..<32).map { _ in (0..<128).map { _ in Float(random.triangular()) } }) == nil)
        }
    }

    @Test func nonsenseIsRefusedAndBounded() {
        var receiver = VeilReceiver()
        let fine = [Float](repeating: 1, count: 144)
        for look in [
            VeilLook(time: .nan, sync: 0.5, bits: fine), VeilLook(time: .infinity, sync: 0.5, bits: fine), VeilLook(time: 1, sync: .nan, bits: fine),
            VeilLook(time: 1, sync: 0.5, bits: []), VeilLook(time: 1, sync: 0.5, bits: fine + [1]),
            VeilLook(time: 1, sync: 0.5, bits: [.nan] + fine.dropFirst()), VeilLook(time: 1, sync: 0.5, bits: [.infinity] + fine.dropFirst()),
            VeilLook(time: 1e300, sync: 0.5, bits: fine), VeilLook(time: -1e300, sync: 0.5, bits: fine), VeilLook(time: 5, sync: 0, bits: fine),
            VeilLook(time: 5, sync: 0.5, bits: fine), VeilLook(time: 4, sync: 0.5, bits: fine), VeilLook(time: 5, sync: 1e30, bits: fine),
            VeilLook(time: 6, sync: 0.5, bits: [Float](repeating: .greatestFiniteMagnitude, count: 144)),
            VeilLook(time: 7, sync: 0.5, bits: [Float](repeating: 0, count: 144)),
        ] { #expect(receiver.ingest(look) == nil) }
        #expect(VeilSolver.solve([]) == nil)
        #expect(VeilSolver.solve([[Float]](repeating: [1], count: 32)) == nil)
        #expect(VeilSolver.solve([[Float]](repeating: [], count: 32)) == nil)
        for value in [Float.nan, .infinity, 0, 1, -1, .greatestFiniteMagnitude] {
            #expect(VeilSolver.solve([[Float]](repeating: [Float](repeating: value, count: 128), count: 32)) == nil)
        }
    }

    /// A valid checksum around bytes that are not a pairing message is still not a message.
    @Test func aChecksumAloneIsNotAMessage() {
        for first in [UInt8(0x00), 0x13, 0x21, 0xFF] {
            let bytes = [first] + [UInt8](repeating: 7, count: 52), sum = VeilFrame.crc32(bytes)
            let all = bytes + (0..<4).map { UInt8(truncatingIfNeeded: sum >> UInt32(24 - 8 * $0)) }
            #expect(VeilFrame.unpack(all.flatMap { byte in (0..<8).map { byte >> UInt8(7 - $0) & 1 == 1 } }) == nil)
        }
        #expect(VeilFrame.unpack([]) == nil)
        // The standard check value of CRC-32/MPEG-2.
        #expect(VeilFrame.crc32("123456789".utf8) == 0x0376_E6E7)
    }

    @Test func everySymbolIsMarkedDifferentlyAndTheCodeIsSound() {
        for a in 0..<32 { for b in 0..<a {
            #expect(zip(VeilFrame.marks[a], VeilFrame.marks[b]).count { $0 != $1 } >= 8)
        } }
        let (starts, members) = VeilFrame.graph
        #expect(starts.count == 32 * 128 + 1 && starts.last == members.count && members.allSatisfy { (0..<VeilFrame.infoBits).contains($0) })
        for parity in 0..<(32 * 128) {
            let covered = members[starts[parity]..<starts[parity + 1]]
            #expect(!covered.isEmpty && Set(covered).count == covered.count)
        }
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

#if DEBUG // the software camera is not part of a release build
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

    @Test(arguments: ["a reflection", "a finger over the rim", "a shaking hand", "a phone camera that loses pictures"])
    func readsWithTrouble(scene: String) {
        let camera = camera {
            switch scene {
            case "a reflection": $0.glare = 0.12
            case "a finger over the rim": $0.finger = 0.2
            case "a shaking hand": $0.shake = 8; $0.rate = 30
            default: $0.rate = 30; $0.exposure = 1.0 / 60; $0.readout = 1.0 / 60; $0.dropped = 0.4
            }
        }
        let message = syntheticMessage(seed: 24)
        #expect(camera.scan(message).message == message, "\(scene)")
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
            let status = pixels.withUnsafeBytes { HaloImage(width: 200, height: 200, bytesPerRow: 800, pixels: $0).map { scanner.process($0, time: Double(round) / 30) } }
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
#endif
