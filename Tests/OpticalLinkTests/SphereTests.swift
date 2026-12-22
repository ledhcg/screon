import Foundation
import Testing
@testable import OpticalLink

@Suite("Screon Orb")
struct SphereTests {
    private func render(
        time: Double, message: PairingMessage? = syntheticMessage(seed: 84), strength: Float = VeilTransmitter.faint,
        completion: Float = 0, symbol: Double = 0.45, palette: OrbPalette = .glacierGold
    ) -> [HaloSprite] {
        var field = SphereParticleField(), signal = VeilSignal()
        if let message { VeilTransmitter(message: message).signal(at: symbol, into: &signal) }
        var sprites = [HaloSprite](repeating: HaloSprite(), count: field.spriteCount)
        sprites.withUnsafeMutableBufferPointer {
            field.write(
                signal: message == nil ? nil : signal, strength: strength, colors: palette.colors,
                appearance: HaloAppearance(motionTime: time, completion: completion), into: $0
            )
        }
        return sprites
    }

    private func distance(_ sprite: HaloSprite) -> Float { (sprite.position * sprite.position).sum().squareRoot() }

    @Test func theGlobeKeepsItsSizeAndNeverJumps() {
        for time in [0.0, 37.99, 1000, 86_400] {
            let now = render(time: time, message: nil).filter { $0.alpha > 0 }
            #expect(now.allSatisfy { distance($0) <= SphereParticleField.radius + 1e-3 })
            #expect((now.map(\.position.x).max() ?? 0) > 0.98 && (now.map(\.position.y).min() ?? 0) < -0.98)
            // One frame later every star is almost where it was, and almost as bright: soft movement, no popping.
            let next = render(time: time + 1.0 / 60, message: nil).filter { $0.alpha > 0 }
            #expect(now.count == next.count)
            for (a, b) in zip(now, next) {
                let step = a.position - b.position
                guard (step * step).sum() < 0.006 * 0.006, abs(a.alpha - b.alpha) < 0.05 else {
                    Issue.record("a star jumps at \(time)")
                    return
                }
            }
        }
    }

    /// The promise of the design: a code moves no star, adds none and changes the brightness of none. It only trades a little red for
    /// green, in every palette.
    @Test(arguments: OrbPalette.allCases)
    func aCodeOnlyShiftsColourALittle(palette: OrbPalette) {
        for time in [0.0, 12.3, 29.1] {
            let plain = render(time: time, message: nil, palette: palette), coded = render(time: time, palette: palette)
            var shift: Float = 0, bright: Float = 0, light: Float = 0
            for (a, b) in zip(plain, coded) {
                #expect(a.position == b.position && a.radius == b.radius && a.alpha == b.alpha && a.color.z == b.color.z)
                let energy = a.alpha * a.radius * a.radius, change = b.color - a.color
                shift += energy * abs(change.x) * 0.2126
                bright += energy * (0.2126 * change.x + 0.7152 * change.y)
                light += energy * (a.color * SIMD3(0.2126, 0.7152, 0.0722)).sum()
            }
            #expect(shift > 0 && shift / light < 0.06, "\(palette): \(shift / light * 100) % of the light changes colour")
            #expect(abs(bright) / light < 0.004, "\(palette): brightness moves by \(bright / light * 100) %")
        }
    }

    @Test func bothDevicesAgreeOnTheColours() {
        for palette in OrbPalette.allCases {
            for last in [UInt8(0), 7, 128, 251, 252, 255] {
                let name = PairingMessage.rendezvous([1, 2, 3, last], wearing: palette)
                #expect(name.count == 4 && name.prefix(3) == [1, 2, 3])
                #expect(OrbPalette.allCases[Int(name[3]) % OrbPalette.allCases.count] == palette)
            }
        }
        #expect(PairingMessage.rendezvous([], wearing: .jade).isEmpty)
        let a = OrbPalette.ember.colors, b = OrbPalette.jade.colors
        #expect(a.mixed(with: b, 0) == a)
        #expect(OrbPalette.allCases.allSatisfy { [$0.colors.dust, $0.colors.shell, $0.colors.ridge, $0.colors.accent].allSatisfy { $0.x >= 0.1 && $0.y >= 0.2 } })
    }

    /// Averaged over time the synchronisation pattern is nothing, so it leaves no standing image.
    @Test func theSynchronisationPatternAveragesOut() {
        let transmitter = VeilTransmitter(message: syntheticMessage(seed: 3))
        var signal = VeilSignal(), sum: Float = 0
        for step in 0..<1600 {
            transmitter.signal(at: Double(step) / 100, into: &signal)
            sum += signal.sync
        }
        #expect(abs(sum / 1600) < 0.02)
    }

    /// Every sprite of every moment of the success animation is the same whatever the data was: nothing leaks once pairing is done.
    @Test func successAnimationCarriesNoData() {
        for progress in [Float.ulpOfOne, 0.1, 0.2, 0.5, 0.8, 1] {
            let one = render(time: 2, completion: progress)
            let other = render(time: 2, message: syntheticMessage(seed: 85), completion: progress, symbol: 1.45)
            #expect(zip(one, other).allSatisfy { $0.position == $1.position && $0.alpha == $1.alpha && $0.color == $1.color })
        }
    }

    /// The end state is a ring with a check mark in it, upright whatever way the orb had turned, and made of separate grains.
    @Test func successSettlesIntoARingAndACheckMark() {
        for time in [0.0, 3, 17] {
            let done = render(time: time, completion: 1), shell = SphereParticleField.ringCount
            // The rest is dust, too faint to draw a line.
            let ring = done[..<shell].filter { $0.alpha > 0.09 }, check = done[shell...].filter { $0.alpha > 0.09 }
            #expect((2000...4500).contains(ring.count) && (900...2200).contains(check.count))
            #expect(ring.count { (0.80...1.00).contains(distance($0)) } > ring.count * 85 / 100)
            #expect(check.allSatisfy { distance($0) < 0.72 })
            let lowest = check.sorted { $0.position.y > $1.position.y }.prefix(40).map(\.position).reduce(.zero, +) / 40
            #expect(abs(lowest.x + 0.11) < 0.08 && lowest.y > 0.24)
            #expect(Set(ring.map { ($0.radius * 20_000).rounded() }).count > 20, "grains differ in size")
        }
    }

    /// A finished check mark still lives: its grains sway and glimmer a little.
    @Test func theCheckMarkIsNotAStillPicture() {
        let now = render(time: 5, completion: 1), later = render(time: 5.5, completion: 1), first = SphereParticleField.ringCount
        let moved = zip(now[first...], later[first...]).filter { $0.position != $1.position }
        #expect(moved.count > 5000)
        #expect(moved.allSatisfy { pair in
            let step = pair.0.position - pair.1.position
            return (step * step).sum() < 0.01 * 0.01
        })
    }
}
