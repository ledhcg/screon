import SwiftUI
import VisualCode

/// The animated pairing code: bright dots on a dark plate, one frame of the message at a time, over and over. The finder and alignment
/// patterns are solid squares (the camera finds the code by them); the data cells are dots that breathe, so it looks alive while the
/// pattern the iPad reads stays put. The dots that are off stay faintly visible, which gives the cloud its look.
struct VisualCodeView: View {
    let frames: [VisualCodeMatrix]
    /// How long each frame stays. The iPad reads a few pictures a second, and a frame must be read twice.
    static let hold: TimeInterval = 0.35

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            let index = Int(time / Self.hold) % max(1, frames.count)
            Canvas { canvas, size in
                draw(frames[index], time: reduceMotion ? 0 : time, in: &canvas, size: size)
            }
        }
        .accessibilityLabel(Text("Pairing code"))
    }

    private func draw(_ matrix: VisualCodeMatrix, time: TimeInterval, in canvas: inout GraphicsContext, size: CGSize) {
        let side = min(size.width, size.height)
        let margin = 2.0
        let cell = side / (Double(matrix.size) + 2 * margin)
        let plate = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2, width: side, height: side)
        canvas.fill(Path(plate), with: .color(Color(white: 0.055)))
        let bright = Color(hue: 0.52, saturation: 0.10, brightness: 1)
        for row in 0..<matrix.size {
            for column in 0..<matrix.size {
                let origin = CGPoint(x: plate.minX + (margin + Double(column)) * cell, y: plate.minY + (margin + Double(row)) * cell)
                let on = matrix[row, column] == 1
                if matrix.isReserved(row: row, column: column) {
                    // Patterns are drawn to the edge of their cells, so their stripes keep exact widths for the camera.
                    // Each bright cell overlaps its neighbours a little, so no hairline of the plate shows between them.
                    if on { canvas.fill(Path(CGRect(x: origin.x - 0.4, y: origin.y - 0.4, width: cell + 0.8, height: cell + 0.8)), with: .color(bright)) }
                    continue
                }
                let phase = time * 2.6 + Double(row * 31 + column) * 0.9
                let radius = on ? cell * (0.40 + 0.03 * sin(phase)) : cell * 0.14
                let centre = CGPoint(x: origin.x + cell / 2, y: origin.y + cell / 2)
                let dot = Path(ellipseIn: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
                canvas.fill(dot, with: .color(on ? bright : bright.opacity(0.10)))
            }
        }
    }
}
