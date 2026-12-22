import Testing
@testable import OpticalLink

/// The orb does not change when the app around it does. If this fails, the orb looks different from the one people know: do not update the
/// numbers unless that is what was asked for.
@Suite("The orb is frozen")
struct OrbFrozenTests {
    /// Sums over all stars, by place, size, light and colour: any change of the globe, its motion or its colours moves them.
    private static func look(_ palette: OrbPalette, time: Double, completion: Float = 0, isHidden: Bool = true) -> [Double] {
        var field = SphereParticleField(), signal = VeilSignal()
        VeilTransmitter(message: syntheticMessage(seed: 84)).signal(at: 0.45, into: &signal)
        var sprites = [HaloSprite](repeating: HaloSprite(), count: field.spriteCount)
        sprites.withUnsafeMutableBufferPointer {
            field.write(signal: isHidden ? signal : nil, strength: VeilTransmitter.faint, colors: palette.colors,
                        appearance: HaloAppearance(motionTime: time, completion: completion), into: $0)
        }
        var sums = [Double](repeating: 0, count: 8)
        for (index, sprite) in sprites.enumerated() {
            let turn = Double(index % 97 + 1)
            for (place, value) in [sprite.position.x * sprite.alpha, sprite.position.y * sprite.alpha, sprite.radius * 100, sprite.alpha,
                                   sprite.color.x, sprite.color.y, sprite.color.z].enumerated() { sums[place] += Double(value) * turn }
        }
        sums[7] = Double(sprites.count)
        return sums
    }

    @Test func everyPaletteLooksTheSame() {
        for (index, palette) in OrbPalette.allCases.enumerated() {
            let now = Self.look(palette, time: 12.5)
            for (value, was) in zip(now, Self.known[index]) { #expect(abs(value - was) <= max(1, abs(was)) * 2e-4, "\(palette): \(now)") }
        }
        #expect(OrbPalette.allCases.count == Self.known.count)
    }

    @Test func theSuccessAnimationLooksTheSame() {
        let now = Self.look(.aurora, time: 12.5, completion: 0.6, isHidden: false)
        for (value, was) in zip(now, Self.finishing) { #expect(abs(value - was) <= max(1, abs(was)) * 2e-4, "\(now)") }
    }

    private static let known: [[Double]] = [
        [-8111.716, -3456.379, 229346.747, 199804.892, 343807.089, 560101.342, 586938.795, 19550.000],
        [-8111.716, -3456.379, 229346.747, 199804.892, 272815.605, 553428.672, 533834.863, 19550.000],
        [-8111.716, -3456.379, 229346.747, 199804.892, 732118.839, 321699.432, 163621.501, 19550.000],
        [-8111.716, -3456.379, 229346.747, 199804.892, 494062.396, 518584.914, 593138.587, 19550.000],
        [-8111.716, -3456.379, 229346.747, 199804.892, 408750.449, 357332.372, 673565.526, 19550.000],
        [-8111.716, -3456.379, 229346.747, 199804.892, 389696.913, 623839.131, 301061.549, 19550.000],
    ]
    private static let finishing: [Double] = [394.944, -1186.322, 298452.974, 147411.220, 183041.519, 843644.725, 479015.536, 19550.000]
}
