import Foundation

/// A WGS-84 coordinate. Plain value type so the core has no MapKit/CoreLocation dependency.
public struct Coordinate: Sendable, Hashable, Codable {
    public var latitude: Double
    public var longitude: Double

    public init(latitude: Double, longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    public var isValid: Bool {
        latitude.isFinite && longitude.isFinite && (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }
}

public enum Geodesy {
    public static let earthRadius = 6_371_008.8

    @inline(__always) static func rad(_ d: Double) -> Double { d * .pi / 180 }
    @inline(__always) static func deg(_ r: Double) -> Double { r * 180 / .pi }

    /// Great-circle distance in meters (haversine).
    public static func distance(_ a: Coordinate, _ b: Coordinate) -> Double {
        let p1 = rad(a.latitude), p2 = rad(b.latitude)
        let dp = p2 - p1, dl = rad(b.longitude - a.longitude)
        let h = sin(dp / 2) * sin(dp / 2) + cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2)
        return 2 * earthRadius * asin(min(1, sqrt(h)))
    }

    /// Initial bearing from a to b in degrees, 0 = north, clockwise, in [0, 360).
    public static func bearing(_ a: Coordinate, _ b: Coordinate) -> Double {
        let p1 = rad(a.latitude), p2 = rad(b.latitude), dl = rad(b.longitude - a.longitude)
        let y = sin(dl) * cos(p2)
        let x = cos(p1) * sin(p2) - sin(p1) * cos(p2) * cos(dl)
        return normalizeDegrees(deg(atan2(y, x)))
    }

    public static func normalizeDegrees(_ d: Double) -> Double {
        let r = d.truncatingRemainder(dividingBy: 360)
        return r < 0 ? r + 360 : r
    }

    /// Point at `distance` meters from `origin` along `bearing` degrees.
    public static func destination(from origin: Coordinate, bearing: Double, distance: Double) -> Coordinate {
        let d = distance / earthRadius, b = rad(bearing)
        let p1 = rad(origin.latitude), l1 = rad(origin.longitude)
        let p2 = asin(sin(p1) * cos(d) + cos(p1) * sin(d) * cos(b))
        let l2 = l1 + atan2(sin(b) * sin(d) * cos(p1), cos(d) - sin(p1) * sin(p2))
        var lon = deg(l2)
        lon = (lon + 540).truncatingRemainder(dividingBy: 360) - 180
        return Coordinate(latitude: deg(p2), longitude: lon)
    }

    /// Great-circle interpolation between a and b, fraction f in [0, 1].
    public static func interpolate(_ a: Coordinate, _ b: Coordinate, fraction f: Double) -> Coordinate {
        if f <= 0 { return a }
        if f >= 1 { return b }
        let p1 = rad(a.latitude), l1 = rad(a.longitude), p2 = rad(b.latitude), l2 = rad(b.longitude)
        let delta = distance(a, b) / earthRadius
        if delta < 1e-12 { return a }
        let sa = sin((1 - f) * delta) / sin(delta), sb = sin(f * delta) / sin(delta)
        let x = sa * cos(p1) * cos(l1) + sb * cos(p2) * cos(l2)
        let y = sa * cos(p1) * sin(l1) + sb * cos(p2) * sin(l2)
        let z = sa * sin(p1) + sb * sin(p2)
        return Coordinate(latitude: deg(atan2(z, sqrt(x * x + y * y))), longitude: deg(atan2(y, x)))
    }

    /// Offset a coordinate by east/north meters (local tangent plane, fine for offsets < 1 km).
    public static func offset(_ c: Coordinate, east: Double, north: Double) -> Coordinate {
        let dLat = north / earthRadius
        let dLon = east / (earthRadius * max(1e-9, cos(rad(c.latitude))))
        return Coordinate(latitude: c.latitude + deg(dLat), longitude: c.longitude + deg(dLon))
    }

    /// Total length of a polyline in meters.
    public static func length(of points: [Coordinate]) -> Double {
        guard points.count > 1 else { return 0 }
        var total = 0.0
        for i in 1..<points.count { total += distance(points[i - 1], points[i]) }
        return total
    }
}

/// A densified route sample with cumulative distance and local curvature radius.
public struct RoutePoint: Sendable, Hashable {
    public var coordinate: Coordinate
    /// Cumulative distance from route start in meters.
    public var distance: Double
    /// Radius of curvature in meters (`.infinity` on straight segments).
    public var curvatureRadius: Double
    /// Direction of travel in degrees.
    public var bearing: Double
}

public enum RouteDensifier {
    /// Resamples a polyline to points every `spacing` meters (2...5 m), computing
    /// cumulative distance, bearing and curvature radius over a ±`window` meter span.
    public static func densify(_ input: [Coordinate], spacing: Double = 3, window: Double = 8) -> [RoutePoint] {
        let spacing = min(5, max(2, spacing))
        var pts: [Coordinate] = []
        for c in input where c.isValid {
            if let last = pts.last, Geodesy.distance(last, c) < 0.05 { continue }
            pts.append(c)
        }
        guard let first = pts.first else { return [] }
        guard pts.count > 1 else {
            return [RoutePoint(coordinate: first, distance: 0, curvatureRadius: .infinity, bearing: 0)]
        }

        var out: [Coordinate] = [first]
        var dists: [Double] = [0]
        var total = 0.0
        var carried = 0.0 // distance travelled since last emitted sample
        for i in 1..<pts.count {
            let a = pts[i - 1], b = pts[i]
            let seg = Geodesy.distance(a, b)
            var pos = spacing - carried
            while pos < seg {
                out.append(Geodesy.interpolate(a, b, fraction: pos / seg))
                dists.append(total + pos)
                pos += spacing
            }
            carried = seg - (pos - spacing)
            total += seg
            if i == pts.count - 1, let lastDist = dists.last {
                // The final sample is always exactly the destination.
                if total - lastDist > 0.01 {
                    out.append(b)
                    dists.append(total)
                } else {
                    out[out.count - 1] = b
                    dists[dists.count - 1] = total
                }
            }
        }

        let k = max(1, Int((window / spacing).rounded()))
        var result: [RoutePoint] = []
        result.reserveCapacity(out.count)
        for i in 0..<out.count {
            let prev = out[max(0, i - k)], next = out[min(out.count - 1, i + k)]
            // Bearing over the ±window span so heading turns smoothly through corners.
            let from = out[max(0, i - k)], to = out[min(out.count - 1, i + k)]
            let bearing = Geodesy.distance(from, to) > 0.01 ? Geodesy.bearing(from, to) : 0
            let radius = circumradius(prev, out[i], next)
            result.append(RoutePoint(coordinate: out[i], distance: dists[i], curvatureRadius: radius, bearing: bearing))
        }
        return result
    }

    /// Radius of the circle through three points (meters); `.infinity` for colinear points.
    public static func circumradius(_ a: Coordinate, _ b: Coordinate, _ c: Coordinate) -> Double {
        let ab = Geodesy.distance(a, b), bc = Geodesy.distance(b, c), ca = Geodesy.distance(c, a)
        guard ab > 0.01, bc > 0.01, ca > 0.01 else { return .infinity }
        let s = (ab + bc + ca) / 2
        let areaSq = s * (s - ab) * (s - bc) * (s - ca)
        guard areaSq > 1e-6 else { return .infinity }
        let r = (ab * bc * ca) / (4 * sqrt(areaSq))
        return r > 100_000 ? .infinity : r
    }
}
