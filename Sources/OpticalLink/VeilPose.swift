import Foundation

/// Where a globe is in a picture: a projective map from globe units to pixels,
/// `((a x + b y + tx) / w, (c x + d y + ty) / w)` with `w = g x + h y + k`.
struct VeilPose: Sendable, Equatable {
    var a, b, c, d, tx, ty: Double
    var g = 0.0, h = 0.0, k = 1.0

    @inline(__always)
    func map(_ p: SIMD2<Double>) -> SIMD2<Double> {
        let w = 1 / (g * p.x + h * p.y + k)
        return SIMD2((a * p.x + b * p.y + tx) * w, (c * p.x + d * p.y + ty) * w)
    }

    /// Pixels per globe radius.
    var scale: Double { abs(a * d - b * c).squareRoot() / abs(k) }
    var centre: SIMD2<Double> { SIMD2(tx, ty) / k }

    func turned(_ angle: Double) -> VeilPose {
        let p = cos(angle), s = sin(angle)
        var pose = self
        (pose.a, pose.b) = (a * p + b * s, b * p - a * s)
        (pose.c, pose.d) = (c * p + d * s, d * p - c * s)
        (pose.g, pose.h) = (g * p + h * s, h * p - g * s)
        return pose
    }

    func stretched(_ x: Double, _ y: Double) -> VeilPose {
        var pose = self
        pose.a *= x; pose.c *= x; pose.g *= x
        pose.b *= y; pose.d *= y; pose.h *= y
        return pose
    }

    func sheared(_ v: Double) -> VeilPose {
        var pose = self
        pose.a += v * b; pose.b += v * a
        pose.c += v * d; pose.d += v * c
        pose.g += v * h; pose.h += v * g
        return pose
    }

    /// Moved by a number of pixels.
    func shifted(_ x: Double, _ y: Double) -> VeilPose {
        var pose = self
        pose.a += x * g; pose.b += x * h; pose.tx += x * k
        pose.c += y * g; pose.d += y * h; pose.ty += y * k
        return pose
    }

    /// Leaned back in depth without moving the outline by a hair: the disc slid within itself, which is a translation of the hyperbolic
    /// plane (the same map as a Lorentz boost). The outline says nothing about this part of a perspective view, so it has to be searched.
    func leaned(_ v: SIMD2<Double>) -> VeilPose {
        let square = (v * v).sum()
        guard square > 1e-12, square < 0.5 else { return self }
        let l = 1 / (1 - square).squareRoot(), n = v / square.squareRoot(), m = l - 1, u = v * l
        func row(_ x: Double, _ y: Double, _ z: Double) -> SIMD3<Double> {
            SIMD3(
                x * (1 + m * n.x * n.x) + y * m * n.x * n.y + z * u.x,
                x * m * n.x * n.y + y * (1 + m * n.y * n.y) + z * u.y,
                x * u.x + y * u.y + z * l
            )
        }
        let first = row(a, b, tx), second = row(c, d, ty), third = row(g, h, k)
        return VeilPose(a: first.x, b: first.y, c: second.x, d: second.y, tx: first.z, ty: second.z, g: third.x, h: third.y, k: third.z)
    }

    /// The ellipse closest to `points`, as the map that takes the unit circle to it. Nil when they do not lie on one.
    static func ellipse(through points: [SIMD2<Double>]) -> VeilPose? {
        guard points.count >= 5 else { return nil }
        let middle = points.reduce(SIMD2<Double>.zero, +) / Double(points.count)
        let far = points.map { (($0 - middle) * ($0 - middle)).sum().squareRoot() }.max() ?? 0
        guard far > 1, far.isFinite else { return nil }
        let unit = 1 / far
        // Least squares for p x² + q xy + r y² + s x + t y = 1.
        var m = [[Double]](repeating: [Double](repeating: 0, count: 6), count: 5)
        for point in points {
            let p = (point - middle) * unit, v = [p.x * p.x, p.x * p.y, p.y * p.y, p.x, p.y]
            for i in 0..<5 {
                for j in 0..<5 { m[i][j] += v[i] * v[j] }
                m[i][5] += v[i]
            }
        }
        for i in 0..<5 {
            let pivot = (i..<5).max { abs(m[$0][i]) < abs(m[$1][i]) } ?? i
            m.swapAt(i, pivot)
            guard abs(m[i][i]) > 1e-9 else { return nil }
            for row in 0..<5 where row != i {
                let factor = m[row][i] / m[i][i]
                for j in i..<6 { m[row][j] -= factor * m[i][j] }
            }
        }
        let s = (0..<5).map { m[$0][5] / m[$0][$0] }
        let p = s[0], q = s[1] / 2, r = s[2], det = p * r - q * q
        guard det > 1e-9 else { return nil }
        let x = (s[4] * q - s[3] * r) / (2 * det), y = (s[3] * q - s[4] * p) / (2 * det)
        let level = 1 + p * x * x + 2 * q * x * y + r * y * y
        guard level > 0 else { return nil }
        // The inverse square root of [p q; q r] / level.
        let P = p / level, Q = q / level, R = r / level, D = P * R - Q * Q
        guard D > 0, P > 0 else { return nil }
        let root = D.squareRoot(), trace = (P + R + 2 * root).squareRoot()
        let e = (P + root) / trace, f = Q / trace, h = (R + root) / trace, size = (e * h - f * f) * unit
        guard size > 1e-12 else { return nil }
        return VeilPose(a: h / size, b: -f / size, c: -f / size, d: e / size, tx: middle.x + x / unit, ty: middle.y + y / unit)
    }

    /// How far each point is from the outline, in radii.
    func distance(of point: SIMD2<Double>) -> Double {
        let p = point - centre, det = a * d - b * c
        let x = (d * p.x - b * p.y) / det, y = (a * p.y - c * p.x) / det
        return abs((x * x + y * y).squareRoot() - 1)
    }
}
