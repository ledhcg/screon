import Foundation

/// Reference implementation for the experiment. Use the same 3D points at
/// different phases. A production shader would select one transform per vertex.
struct Flow {
    private var temporary: [HaloSprite]
    private let centres: [SIMD2<Float>]
    private let end = 15_700

    init(count: Int) {
        precondition(count == 15_700 + HaloLayout.cellCount * HaloLayout.particlesPerCell + 42)
        temporary = Array(repeating: HaloSprite(), count: count)
        centres = HaloLayout.cells.map { SIMD2<Float>(HaloLayout.point(radius: $0.radius, angle: $0.angle)) }
            + HaloLayout.anchorPoints.map { SIMD2<Float>($0) }
    }

    mutating func apply(_ field: SphereParticleField, time: Double, levels: HaloLevels, sprites: inout [HaloSprite]) {
        // Keep the shell at 12 seconds. Complete all layers in 120 seconds,
        // including the final 24-second rotation about the camera axis.
        for (range, period) in [(8_000..<10_000, 15.0), (10_000..<15_700, 120.0/11)] {
            temporary.withUnsafeMutableBufferPointer {
                field.write(levels: levels, appearance: HaloAppearance(motionTime: time*12/period),
                            transmitting: true, into: $0)
            }
            for i in range { sprites[i] = temporary[i] }
        }
        // Swirl opposite offsets together so the first spatial moment stays fixed.
        for (j, centre) in centres.enumerated() {
            let start = j < 224 ? end + 22*j : end + 22*224 + 14*(j-224)
            let a = Float(time) * .pi/3 + Float(j)*2.4
            let c = cosf(a), s = sinf(a)
            for i in start..<(start + (j < 224 ? 22 : 14)) {
                let p = sprites[i].position - centre
                sprites[i].position = centre + SIMD2(c*p.x - s*p.y, s*p.x + c*p.y)
            }
        }
    }
}
