import Foundation

/// A WGS84 position in degrees. This is what GPS reports and what every record stores.
public struct Coordinate: Hashable, Codable, Sendable {
    public var lat: Double
    public var lon: Double

    public init(_ lat: Double, _ lon: Double) {
        self.lat = lat
        self.lon = lon
    }

    public var isValid: Bool { lat.isFinite && lon.isFinite && abs(lat) <= 90 && abs(lon) <= 180 }
}

extension Double {
    var rad: Double { self * .pi / 180 }
    var deg: Double { self * 180 / .pi }
}

public enum Geo {
    static let a = 6_378_137.0
    static let f = 1 / 298.257223563
    static let meanRadius = 6_371_008.8

    /// Distance over the WGS84 ellipsoid in metres (Vincenty). Falls back to a sphere if it fails to settle.
    public static func distance(_ p: Coordinate, _ q: Coordinate) -> Double {
        if p == q { return 0 }
        let b = a * (1 - f)
        let L = (q.lon - p.lon).rad
        let u1 = atan((1 - f) * tan(p.lat.rad)), u2 = atan((1 - f) * tan(q.lat.rad))
        let (s1, c1, s2, c2) = (sin(u1), cos(u1), sin(u2), cos(u2))
        var lambda = L
        for _ in 0..<60 {
            let (sl, cl) = (sin(lambda), cos(lambda))
            let sinSigma = hypot(c2 * sl, c1 * s2 - s1 * c2 * cl)
            if sinSigma == 0 { return 0 }
            let cosSigma = s1 * s2 + c1 * c2 * cl
            let sigma = atan2(sinSigma, cosSigma)
            let sinAlpha = c1 * c2 * sl / sinSigma
            let cos2Alpha = 1 - sinAlpha * sinAlpha
            let cos2m = cos2Alpha == 0 ? 0 : cosSigma - 2 * s1 * s2 / cos2Alpha
            let C = f / 16 * cos2Alpha * (4 + f * (4 - 3 * cos2Alpha))
            let last = lambda
            lambda = L + (1 - C) * f * sinAlpha * (sigma + C * sinSigma * (cos2m + C * cosSigma * (-1 + 2 * cos2m * cos2m)))
            if abs(lambda - last) < 1e-12 {
                let k = cos2Alpha * (a * a - b * b) / (b * b)
                let A = 1 + k / 16384 * (4096 + k * (-768 + k * (320 - 175 * k)))
                let B = k / 1024 * (256 + k * (-128 + k * (74 - 47 * k)))
                let d = B * sinSigma * (cos2m + B / 4 * (cosSigma * (-1 + 2 * cos2m * cos2m)
                    - B / 6 * cos2m * (-3 + 4 * sinSigma * sinSigma) * (-3 + 4 * cos2m * cos2m)))
                return b * A * (sigma - d)
            }
        }
        let h = pow(sin((q.lat - p.lat).rad / 2), 2) + cos(p.lat.rad) * cos(q.lat.rad) * pow(sin((q.lon - p.lon).rad / 2), 2)
        return 2 * meanRadius * asin(min(1, sqrt(h)))
    }

    /// First bearing from p to q, degrees clockwise from true north.
    public static func bearing(_ p: Coordinate, _ q: Coordinate) -> Double {
        let d = (q.lon - p.lon).rad
        let y = sin(d) * cos(q.lat.rad)
        let x = cos(p.lat.rad) * sin(q.lat.rad) - sin(p.lat.rad) * cos(q.lat.rad) * cos(d)
        return Angle360.wrap(atan2(y, x).deg)
    }

    /// Metres per degree of latitude and longitude near a latitude, for short-range geometry.
    public static func scale(at lat: Double) -> (lat: Double, lon: Double) {
        let e2 = f * (2 - f), s = sin(lat.rad)
        let w = 1 - e2 * s * s
        return (a * (1 - e2) / pow(w, 1.5) * .pi / 180, a / sqrt(w) * cos(lat.rad) * .pi / 180)
    }

    /// Closest point on segment ab to p: how far along (0 to 1), how far away in metres, and where.
    public static func project(_ p: Coordinate, onto a: Coordinate, _ b: Coordinate) -> (t: Double, distance: Double, point: Coordinate) {
        let k = scale(at: p.lat)
        let ax = (a.lon - p.lon) * k.lon, ay = (a.lat - p.lat) * k.lat
        let dx = (b.lon - a.lon) * k.lon, dy = (b.lat - a.lat) * k.lat
        let len = dx * dx + dy * dy
        let t = len == 0 ? 0 : max(0, min(1, -(ax * dx + ay * dy) / len))
        return (t, hypot(ax + t * dx, ay + t * dy), Coordinate(a.lat + (b.lat - a.lat) * t, a.lon + (b.lon - a.lon) * t))
    }
}

/// Angles in degrees on a 0 to 360 dial.
public enum Angle360 {
    public static func wrap(_ d: Double) -> Double {
        let r = d.truncatingRemainder(dividingBy: 360)
        return r < 0 ? r + 360 : r
    }

    /// Shortest turn from one heading to another. Negative is left, positive is right.
    public static func turn(from a: Double, to b: Double) -> Double {
        let d = wrap(b - a)
        return d > 180 ? d - 360 : d
    }

    public static func compassPoint(_ d: Double) -> String {
        ["N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE", "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW"][Int((wrap(d) / 22.5).rounded()) % 16]
    }
}
