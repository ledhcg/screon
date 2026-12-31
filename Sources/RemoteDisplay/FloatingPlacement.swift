import CoreGraphics

/// Where a floating control rests: always against one edge of its room, at a share of the way along it. A share and not a distance, so it stays
/// in "the same" place when the device turns, the keyboard appears or the control itself changes its size.
public struct FloatingPlacement: Equatable, Sendable {
    /// The raw values are stored: do not change them.
    public enum Edge: Int, CaseIterable, Sendable {
        case top = 0, bottom, left, right

        /// Along the left and right edges a control stands upright.
        public var isSide: Bool { self == .left || self == .right }

        /// The edge nearest to a point. The current one is kept until another is clearly nearer, so that a control does not flutter between
        /// two shapes in a corner. A point thrown out of the room belongs to the edge it passed the furthest.
        public static func nearest(to point: CGPoint, in room: CGSize, current: Edge? = nil) -> Edge {
            func distance(_ edge: Edge) -> CGFloat {
                let distance = switch edge {
                case .top: point.y
                case .bottom: room.height - point.y
                case .left: point.x
                case .right: room.width - point.x
                }
                return edge == current ? distance - 24 : distance
            }
            return allCases.min { distance($0) < distance($1) } ?? .top
        }
    }

    public var edge: Edge
    /// 0...1 from the left, or from the top along a side.
    public var along: Double

    public static let top = FloatingPlacement(edge: .top, along: 0.5)

    public init(edge: Edge, along: Double) {
        self.edge = edge
        self.along = along.isFinite ? min(max(along, 0), 1) : 0.5
    }

    /// The centre of a control of this size.
    public func center(of size: CGSize, in room: CGSize) -> CGPoint {
        let free = CGSize(width: max(room.width - size.width, 0), height: max(room.height - size.height, 0))
        let x: CGFloat, y: CGFloat
        switch edge {
        case .top: (x, y) = (along * free.width, 0)
        case .bottom: (x, y) = (along * free.width, free.height)
        case .left: (x, y) = (0, along * free.height)
        case .right: (x, y) = (free.width, along * free.height)
        }
        return CGPoint(x: x + size.width / 2, y: y + size.height / 2)
    }

    public init?(stored: [Double]?) {
        guard let stored, stored.count == 2, let raw = Int(exactly: stored[0]), let edge = Edge(rawValue: raw) else { return nil }
        self.init(edge: edge, along: stored[1])
    }

    public var stored: [Double] { [Double(edge.rawValue), along] }
}

/// A floating control in the hand: it follows the finger, already takes the shape of the edge it would go to, and settles there when let go.
public struct FloatingDrag: Equatable, Sendable {
    public private(set) var edge: FloatingPlacement.Edge
    private var finger: CGPoint
    /// Where the finger is heading: a throw goes to the edge it was thrown at.
    private var target: CGPoint
    /// From the centre of the control to the finger, and whether the control was upright then.
    private let grip: CGSize
    private let wasUpright: Bool

    public init(from placement: FloatingPlacement, at finger: CGPoint, size: CGSize, in room: CGSize) {
        let center = placement.center(of: size, in: room)
        edge = placement.edge
        self.finger = finger
        target = finger
        grip = CGSize(width: finger.x - center.x, height: finger.y - center.y)
        wasUpright = size.height > size.width
    }

    public mutating func move(to finger: CGPoint, headingFor target: CGPoint, in room: CGSize) {
        self.finger = finger
        self.target = target
        edge = .nearest(to: finger, in: room, current: edge)
    }

    /// The centre while it is held: under the finger, inside the room.
    public func center(of size: CGSize, in room: CGSize) -> CGPoint {
        let center = heldCenter(finger, size)
        func inside(_ value: CGFloat, _ length: CGFloat, _ room: CGFloat) -> CGFloat { max(min(value, room - length / 2), length / 2) }
        return CGPoint(x: inside(center.x, size.width, room.width), y: inside(center.y, size.height, room.height))
    }

    /// Where it goes when it is let go.
    public func settled(size: CGSize, in room: CGSize) -> FloatingPlacement {
        let edge = FloatingPlacement.Edge.nearest(to: target, in: room, current: edge)
        // Thrown at an edge where it has the other shape: its length is now across.
        let size = edge.isSide == self.edge.isSide ? size : CGSize(width: size.height, height: size.width)
        let center = heldCenter(target, size)
        let (position, length, room) = edge.isSide ? (center.y, size.height, room.height) : (center.x, size.width, room.width)
        return FloatingPlacement(edge: edge, along: room > length ? (position - length / 2) / (room - length) : 0.5)
    }

    /// The finger keeps its hold: when the control turned since, so does the place where it is held, never further out than the control reaches.
    private func heldCenter(_ finger: CGPoint, _ size: CGSize) -> CGPoint {
        let turned = (size.height > size.width) != wasUpright
        let grip = turned ? CGSize(width: self.grip.height, height: self.grip.width) : self.grip
        return CGPoint(
            x: finger.x - min(max(grip.width, -size.width / 2), size.width / 2),
            y: finger.y - min(max(grip.height, -size.height / 2), size.height / 2))
    }
}
