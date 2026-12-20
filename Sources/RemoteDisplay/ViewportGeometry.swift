import CoreGraphics
import Foundation
import InputKit

/// How the remote screen is placed in the viewport: zoom, pan and coordinate conversion.
///
/// Pure math with no UIKit or Metal dependency, so it can be tested on macOS.
/// Viewport units are **points** (origin at top left, y pointing down). Remote screen units are Mac pixels.
public struct ViewportGeometry: Equatable, Sendable {
    public enum ScaleMode: Equatable, Sendable {
        /// Fits the viewport exactly, keeping the aspect ratio, with black borders if the ratios differ.
        case fit
        /// Fills the viewport, keeping the aspect ratio and cropping the excess.
        case fill
        /// 1 Mac pixel equals 1 device pixel (`screenScale` is device pixels per point).
        case pixelPerfect(screenScale: Double)
        /// 1 Mac pixel equals 1 point.
        case points
    }

    /// Parts of the viewport covered by something drawn on top of it (the on-screen keyboard, a key bar above it), in points.
    ///
    /// The scale is still computed from the **whole** viewport, so the Mac screen does not shrink when the keyboard opens; only the
    /// panning limits use the uncovered part (`visibleRect`), so the bottom of the Mac screen can be pushed up above the keyboard.
    public struct Insets: Equatable, Sendable {
        public var top: Double
        public var left: Double
        public var bottom: Double
        public var right: Double

        public static let zero = Insets(top: 0, left: 0, bottom: 0, right: 0)

        public init(top: Double = 0, left: Double = 0, bottom: Double = 0, right: Double = 0) {
            self.top = top
            self.left = left
            self.bottom = bottom
            self.right = right
        }
    }

    /// Zoom range the user is allowed, applied on top of the base scale of `scaleMode`.
    public static let zoomRange: ClosedRange<Double> = 1...16

    public var remoteSize: CGSize
    public var viewSize: CGSize
    public var scaleMode: ScaleMode
    public private(set) var zoom: Double = 1
    /// Offset of the screen from the position centered in `visibleRect`, in points. Always clamped within `contentRect`.
    public private(set) var pan: CGPoint = .zero
    /// See `Insets`. Change it with `updateObscuredInsets(_:)`, which keeps the pan valid.
    public private(set) var obscuredInsets = Insets.zero

    public init(remoteSize: CGSize, viewSize: CGSize, scaleMode: ScaleMode = .fit) {
        self.remoteSize = remoteSize
        self.viewSize = viewSize
        self.scaleMode = scaleMode
    }

    // MARK: - Scale and displayed rectangle

    private var isDegenerate: Bool {
        remoteSize.width <= 0 || remoteSize.height <= 0 || viewSize.width <= 0 || viewSize.height <= 0
    }

    /// Points per Mac pixel when `zoom == 1`.
    public var baseScale: Double {
        guard !isDegenerate else { return 1 }
        let widthRatio = viewSize.width / remoteSize.width
        let heightRatio = viewSize.height / remoteSize.height
        switch scaleMode {
        case .fit: return min(widthRatio, heightRatio)
        case .fill: return max(widthRatio, heightRatio)
        case .pixelPerfect(let screenScale): return screenScale > 0 ? 1 / screenScale : 1
        case .points: return 1
        }
    }

    /// Points per Mac pixel after zooming.
    public var scale: Double { baseScale * zoom }

    /// The part of the viewport not covered by `obscuredInsets`: where the user can actually see the Mac screen.
    public var visibleRect: CGRect {
        let insets = obscuredInsets
        return CGRect(
            x: insets.left, y: insets.top,
            width: max(0, viewSize.width - insets.left - insets.right),
            height: max(0, viewSize.height - insets.top - insets.bottom)
        )
    }

    /// Rectangle the remote screen occupies in the viewport (can be larger than the viewport when zoomed).
    public var contentRect: CGRect {
        let size = contentSize
        let centered = centeredOrigin(for: size)
        let offset = Self.clamp(pan, content: size, visible: visibleRect.size)
        return CGRect(origin: CGPoint(x: centered.x + offset.x, y: centered.y + offset.y), size: size)
    }

    /// The content is larger than the visible part in at least one dimension, so it can be dragged to see the hidden part.
    public var isScrollable: Bool {
        let size = contentSize
        let visible = visibleRect.size
        return size.width > visible.width + 0.5 || size.height > visible.height + 0.5
    }

    private var contentSize: CGSize {
        CGSize(width: remoteSize.width * scale, height: remoteSize.height * scale)
    }

    /// Where the content's origin sits when it is centered in the visible part.
    private func centeredOrigin(for size: CGSize) -> CGPoint {
        let visible = visibleRect
        return CGPoint(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2)
    }

    /// Clamps the offset: if the screen is smaller than the visible part along an axis, keep it centered on that axis; if larger,
    /// do not let panning reveal empty space past the edge.
    private static func clamp(_ pan: CGPoint, content: CGSize, visible: CGSize) -> CGPoint {
        func axis(_ value: Double, content: Double, visible: Double) -> Double {
            let overflow = content - visible
            guard overflow > 0 else { return 0 }
            return min(max(value, -overflow / 2), overflow / 2)
        }
        return CGPoint(x: axis(pan.x, content: content.width, visible: visible.width),
                       y: axis(pan.y, content: content.height, visible: visible.height))
    }

    // MARK: - Operations

    /// Pans the content by `delta` (points).
    public mutating func pan(by delta: CGPoint) {
        pan = CGPoint(x: contentOffset.x + delta.x, y: contentOffset.y + delta.y)
        normalisePan()
    }

    /// Sets an absolute zoom, keeping the `focus` point (in the viewport) fixed on the remote screen.
    public mutating func setZoom(_ value: Double, around focus: CGPoint) {
        let anchor = remotePoint(forView: focus)
        zoom = min(max(value, Self.zoomRange.lowerBound), Self.zoomRange.upperBound)

        let centered = centeredOrigin(for: contentSize)
        let desiredOrigin = CGPoint(x: focus.x - anchor.x * scale, y: focus.y - anchor.y * scale)
        pan = CGPoint(x: desiredOrigin.x - centered.x, y: desiredOrigin.y - centered.y)
        normalisePan()
    }

    /// Multiplies the zoom by `factor` (for the pinch gesture), keeping `focus` fixed.
    public mutating func zoom(by factor: Double, around focus: CGPoint) {
        setZoom(zoom * factor, around: focus)
    }

    /// Back to the base zoom, centered.
    public mutating func reset() {
        zoom = 1
        pan = .zero
    }

    /// Updates the viewport size (rotation, window change), keeping the pan valid.
    public mutating func updateViewSize(_ size: CGSize) {
        viewSize = size
        normalisePan()
    }

    /// Updates the remote screen size (the server changed resolution).
    public mutating func updateRemoteSize(_ size: CGSize) {
        remoteSize = size
        normalisePan()
    }

    /// Updates the covered parts of the viewport (keyboard shown or hidden), keeping what is on screen still as much as the new limits allow.
    public mutating func updateObscuredInsets(_ insets: Insets) {
        guard insets != obscuredInsets else { return }
        let origin = contentRect.origin
        obscuredInsets = insets
        // Keep the content where it was: re-express the same origin relative to the new centered position, then clamp.
        let centered = centeredOrigin(for: contentSize)
        pan = CGPoint(x: origin.x - centered.x, y: origin.y - centered.y)
        normalisePan()
    }

    /// Pans by the smallest amount that brings `point` (viewport points) at least `margin` points inside `visibleRect`. Used to follow
    /// the pointer: when it nears an edge of what the user can see, the Mac screen slides along with it.
    /// - Returns: `true` if the content moved.
    @discardableResult
    public mutating func reveal(viewPoint point: CGPoint, margin: Double) -> Bool {
        let visible = visibleRect
        func shift(_ value: Double, _ low: Double, _ high: Double, margin: Double) -> Double {
            // A margin that does not fit (a tiny visible strip) shrinks to keep the point at least in the middle.
            let usable = min(max(margin, 0), (high - low) / 2)
            if value < low + usable { return low + usable - value }
            if value > high - usable { return high - usable - value }
            return 0
        }
        let delta = CGPoint(
            x: shift(point.x, visible.minX, visible.maxX, margin: margin),
            y: shift(point.y, visible.minY, visible.maxY, margin: margin)
        )
        guard delta != .zero else { return false }
        let before = contentRect.origin
        pan(by: delta)
        return contentRect.origin != before
    }

    /// `reveal(viewPoint:margin:)` for a Mac pixel: the pixel's center is brought inside the visible part.
    @discardableResult
    public mutating func reveal(remotePixel pixel: (x: Int, y: Int), margin: Double) -> Bool {
        reveal(viewPoint: viewPoint(forRemote: CGPoint(x: Double(pixel.x) + 0.5, y: Double(pixel.y) + 0.5)), margin: margin)
    }

    private var contentOffset: CGPoint {
        Self.clamp(pan, content: contentSize, visible: visibleRect.size)
    }

    private mutating func normalisePan() {
        pan = contentOffset
    }

    // MARK: - Coordinate conversion

    /// Point in the viewport → (real) point on the remote screen. May fall outside the screen if the touch is on the black border.
    public func remotePoint(forView point: CGPoint) -> CGPoint {
        let rect = contentRect
        let scale = self.scale
        return CGPoint(x: (point.x - rect.minX) / scale, y: (point.y - rect.minY) / scale)
    }

    /// Point on the remote screen → point in the viewport.
    public func viewPoint(forRemote point: CGPoint) -> CGPoint {
        let rect = contentRect
        return CGPoint(x: rect.minX + point.x * scale, y: rect.minY + point.y * scale)
    }

    /// Mac pixel under a point in the viewport.
    /// - Parameter clamped: `true` clamps to the screen edge when the point is outside (suits trackpad mode); `false` returns `nil`
    /// when the point is outside (suits direct touch, where touching the black border should control nothing).
    public func remotePixel(forView point: CGPoint, clamped: Bool) -> (x: Int, y: Int)? {
        guard !isDegenerate else { return nil }
        let remote = remotePoint(forView: point)
        let x = Int(remote.x.rounded(.down))
        let y = Int(remote.y.rounded(.down))
        let maxX = Int(remoteSize.width) - 1
        let maxY = Int(remoteSize.height) - 1
        if (0...maxX).contains(x) && (0...maxY).contains(y) { return (x, y) }
        guard clamped else { return nil }
        return (min(max(x, 0), maxX), min(max(y, 0), maxY))
    }

    // MARK: - Cho GPU

    /// Rectangle of the remote screen in the device's normalized coordinates (-1...1, y axis pointing UP):
    /// `(left, bottom, right, top)`.
    public var normalizedDeviceRect: SIMD4<Float> {
        guard viewSize.width > 0, viewSize.height > 0 else { return SIMD4(-1, -1, 1, 1) }
        let rect = contentRect
        return SIMD4(
            Float(2 * rect.minX / viewSize.width - 1),
            Float(1 - 2 * rect.maxY / viewSize.height),
            Float(2 * rect.maxX / viewSize.width - 1),
            Float(1 - 2 * rect.minY / viewSize.height)
        )
    }
}

extension ViewportGeometry: RemoteCoordinateSpace {
    public var pointsPerRemotePixel: Double { scale }
}
