import CoreGraphics
import Foundation

/// Scrolls the viewport by itself while something is being dragged with an **absolute** pointer (finger in direct-touch mode, Apple
/// Pencil, iPad mouse) and that pointer rests near an edge of the visible part, like dragging a file to the edge of a Finder window.
///
/// An absolute pointer cannot go past the edge of the glass, so without this a drag could never reach a part of the Mac screen that is
/// off screen while zoomed in (or hidden under the keyboard). Pure math: the view calls `velocity` on every display tick and pans by
/// `velocity × seconds`, then moves the Mac pointer to whatever is now under the finger.
public enum EdgeAutoScroll {
    /// Width of the band along each edge of the visible part where scrolling starts, in points.
    public static let defaultZone = 44.0
    /// Fastest scrolling, reached at the very edge, in points per second.
    public static let defaultMaxSpeed = 900.0

    /// Viewport velocity, in points per second, to add to `ViewportGeometry.pan` for a pointer at `location`.
    ///
    /// The sign follows `pan(by:)`: a finger near the **right** edge wants to see what is further right, so the content moves **left**
    /// (negative x). `.zero` when the pointer is outside every edge band.
    public static func velocity(
        at location: CGPoint, in visible: CGRect, zone: Double = defaultZone, maxSpeed: Double = defaultMaxSpeed
    ) -> CGPoint {
        guard zone > 0, maxSpeed > 0, visible.width > 2 * zone, visible.height > 2 * zone else { return .zero }
        func axis(_ value: Double, _ low: Double, _ high: Double) -> Double {
            if value < low + zone { return speed(depth: low + zone - value, zone: zone, maxSpeed: maxSpeed) }
            if value > high - zone { return -speed(depth: value - (high - zone), zone: zone, maxSpeed: maxSpeed) }
            return 0
        }
        return CGPoint(x: axis(location.x, visible.minX, visible.maxX), y: axis(location.y, visible.minY, visible.maxY))
    }

    /// How fast to scroll (points per second, never negative) when the pointer is `depth` points inside an edge band of width `zone`.
    ///
    /// `depth` is 0 at the inner border of the band and `zone` at the very edge of the visible part. It can exceed `zone` when the finger
    /// sits on the black border or on top of the keyboard's edge: treat that as "at the edge".
    ///
    /// Requirements (checked by `EdgeAutoScrollTests`): 0 at `depth == 0`; never more than `maxSpeed`; never decreasing as `depth`
    /// grows; strictly positive for any `depth > 0`.
    static func speed(depth: Double, zone: Double, maxSpeed: Double) -> Double {
        // Ease-in (quadratic): the outer part of the band crawls, so a drop target near the edge can still be aimed at; pressing right
        // against the edge goes fast. Past the edge counts as at the edge.
        guard depth > 0, zone > 0 else { return 0 }
        let t = min(depth / zone, 1)
        return maxSpeed * t * t
    }
}
