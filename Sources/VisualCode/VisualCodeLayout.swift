import Foundation

/// The geometry of one frame of a Screon visual code: a square grid of cells, three finder patterns (top left, top right, bottom
/// left) and a smaller alignment pattern near the bottom right, with the data in all other cells.
///
/// A cell is **bright** (1) or **dark** (0). The Mac shows bright dots on a dark plate; the iPad's decoder reads brightness only.
/// Both sides use this one description, so the encoder and the decoder cannot drift apart.
public enum VisualCodeLayout {
    /// Cells per side.
    public static let size = 31
    public static let finderSize = 7
    public static let alignmentSize = 5
    /// First cell (row and column) of the alignment pattern. Its centre is at `alignmentCentre`.
    static let alignmentOrigin = 23
    /// Centre of the alignment pattern in continuous cell coordinates (cell `n` spans `n..<n+1`).
    public static let alignmentCentre = Double(alignmentOrigin) + Double(alignmentSize) / 2
    /// Centre of a finder pattern from the corner it sits in, in cells.
    public static let finderCentre = Double(finderSize) / 2

    /// Bytes one frame carries: header (4), payload and checksum (2).
    public static let frameBytes = 90
    public static let payloadCapacity = frameBytes - headerBytes - 2
    static let headerBytes = 4

    /// Cells that are not data (finder, its separator, alignment and its separator), as `row * size + column`.
    static let reserved: [Bool] = {
        var result = [Bool](repeating: false, count: size * size)
        func mark(rows: Range<Int>, columns: Range<Int>) {
            for row in rows { for column in columns { result[row * size + column] = true } }
        }
        let separated = finderSize + 1
        mark(rows: 0..<separated, columns: 0..<separated)
        mark(rows: 0..<separated, columns: (size - separated)..<size)
        mark(rows: (size - separated)..<size, columns: 0..<separated)
        mark(rows: (alignmentOrigin - 1)..<(alignmentOrigin + alignmentSize + 1), columns: (alignmentOrigin - 1)..<(alignmentOrigin + alignmentSize + 1))
        return result
    }()

    /// The data cells in reading order (row by row), as `(row, column)`.
    static let dataCells: [(row: Int, column: Int)] = {
        var cells: [(Int, Int)] = []
        for row in 0..<size { for column in 0..<size where !reserved[row * size + column] { cells.append((row, column)) } }
        return cells
    }()

    /// What a finder pattern shows at `(row, column)` inside its 7 × 7 cells: a bright ring, a dark ring, a bright 3 × 3 centre.
    static func finderValue(row: Int, column: Int) -> UInt8 {
        let ring = min(min(row, finderSize - 1 - row), min(column, finderSize - 1 - column))
        return ring == 1 ? 0 : 1
    }

    /// The alignment pattern at `(row, column)` inside its 5 × 5 cells: bright ring, dark ring, bright centre.
    static func alignmentValue(row: Int, column: Int) -> UInt8 {
        let ring = min(min(row, alignmentSize - 1 - row), min(column, alignmentSize - 1 - column))
        return ring == 1 ? 0 : 1
    }

    /// Where each finder pattern starts, as `(row, column)`: top left, top right, bottom left.
    static let finderOrigins: [(row: Int, column: Int)] = [(0, 0), (0, size - finderSize), (size - finderSize, 0)]
}

/// One frame of a visual code as a grid of bright and dark cells.
public struct VisualCodeMatrix: Sendable, Equatable {
    public let size: Int
    /// `size * size` values, 1 = bright, row by row.
    public private(set) var cells: [UInt8]

    public init() {
        size = VisualCodeLayout.size
        cells = [UInt8](repeating: 0, count: VisualCodeLayout.size * VisualCodeLayout.size)
    }

    public subscript(row: Int, column: Int) -> UInt8 {
        get { cells[row * size + column] }
        set { cells[row * size + column] = newValue }
    }

    /// Whether the cell belongs to a finder or alignment pattern (and its separator) instead of carrying data.
    public func isReserved(row: Int, column: Int) -> Bool { VisualCodeLayout.reserved[row * size + column] }
}
