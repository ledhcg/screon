import Foundation

/// What the Watch tells the iPhone while it is an air mouse. Small binary messages, checked when read: they come from another device.
public enum WatchMessage: Equatable, Sendable {
    /// Pixels on a screen `AirPointer.referenceWidth` wide.
    case move(x: Double, y: Double)
    case click, secondaryClick
    /// Hold the button down, and let go.
    case dragBegan, dragEnded
    /// Points, positive when the content moves down.
    case scroll(Double)

    /// No single message moves further than this.
    public static let limit = 4096.0

    public var data: Data {
        switch self {
        case .move(let x, let y): Data([1]) + Self.bytes(x) + Self.bytes(y)
        case .click: Data([2])
        case .secondaryClick: Data([3])
        case .dragBegan: Data([4])
        case .dragEnded: Data([5])
        case .scroll(let distance): Data([6]) + Self.bytes(distance)
        }
    }

    public init?(_ data: Data) {
        let bytes = [UInt8](data.prefix(16))
        guard data.count <= 9, let kind = bytes.first else { return nil }
        switch (kind, bytes.count) {
        case (1, 9):
            guard let x = Self.number(bytes[1..<5]), let y = Self.number(bytes[5..<9]) else { return nil }
            self = .move(x: x, y: y)
        case (2, 1): self = .click
        case (3, 1): self = .secondaryClick
        case (4, 1): self = .dragBegan
        case (5, 1): self = .dragEnded
        case (6, 5):
            guard let distance = Self.number(bytes[1..<5]) else { return nil }
            self = .scroll(distance)
        default: return nil
        }
    }

    private static func bytes(_ value: Double) -> Data {
        let bits = Float(value.isFinite ? min(max(value, -limit), limit) : 0).bitPattern
        return Data([UInt8(bits >> 24), UInt8(bits >> 16 & 0xFF), UInt8(bits >> 8 & 0xFF), UInt8(bits & 0xFF)])
    }

    private static func number(_ bytes: ArraySlice<UInt8>) -> Double? {
        let value = Double(Float(bitPattern: bytes.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }))
        return value.isFinite && abs(value) <= limit ? value : nil
    }
}
