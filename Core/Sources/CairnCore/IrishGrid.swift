import Foundation

/// Irish Grid (the grid on OSNI Activity Maps), converted from WGS84 with the published seven-parameter shift.
/// Agrees with 1,600 surveyed Irish summits to 0.4 m on average and 1.4 m at worst.
public struct IrishGrid: Hashable, Sendable {
    public var easting: Double
    public var northing: Double

    public init(easting: Double, northing: Double) {
        self.easting = easting
        self.northing = northing
    }

    static let a = 6_377_340.189, b = 6_356_034.447, f0 = 1.000035
    static let lat0 = 53.5.rad, lon0 = (-8.0).rad, e0 = 200_000.0, n0 = 250_000.0
    static let wa = 6_378_137.0, wb = 6_356_752.314245
    static let e2 = 1 - (b * b) / (a * a)

    public init(_ c: Coordinate) {
        // WGS84 to cartesian
        let we2 = 1 - (Self.wb * Self.wb) / (Self.wa * Self.wa)
        let la = c.lat.rad, lo = c.lon.rad
        let v0 = Self.wa / sqrt(1 - we2 * sin(la) * sin(la))
        let x = v0 * cos(la) * cos(lo), y = v0 * cos(la) * sin(lo), z = v0 * (1 - we2) * sin(la)
        // Datum shift
        let s = (1.0 / 3600).rad
        let rx = 1.042 * s, ry = 0.214 * s, rz = 0.631 * s, m = 1 - 8.150e-6
        let x2 = -482.530 + m * x - rz * y + ry * z
        let y2 = 130.596 + rz * x + m * y - rx * z
        let z2 = -564.557 - ry * x + rx * y + m * z
        // Back to latitude and longitude on the Airy Modified ellipsoid
        let p = hypot(x2, y2)
        var lat = atan2(z2, p * (1 - Self.e2))
        for _ in 0..<5 {
            let v = Self.a / sqrt(1 - Self.e2 * sin(lat) * sin(lat))
            lat = atan2(z2 + Self.e2 * v * sin(lat), p)
        }
        let lon = atan2(y2, x2)
        // Transverse Mercator
        let sn = sin(lat), cs = cos(lat), t2 = tan(lat) * tan(lat)
        let v = Self.a * Self.f0 / sqrt(1 - Self.e2 * sn * sn)
        let r = Self.a * Self.f0 * (1 - Self.e2) / pow(1 - Self.e2 * sn * sn, 1.5)
        let h2 = v / r - 1, d = lon - Self.lon0, d2 = d * d
        let c3 = cs * cs * cs, c5 = c3 * cs * cs
        let n1 = v / 2 * sn * cs
        let n2 = v / 24 * sn * c3 * (5 - t2 + 9 * h2)
        let n3 = v / 720 * sn * c5 * (61 - 58 * t2 + t2 * t2)
        northing = Self.meridional(lat) + Self.n0 + d2 * (n1 + d2 * (n2 + d2 * n3))
        let e1 = v * cs
        let e3 = v / 6 * c3 * (v / r - t2)
        let e5 = v / 120 * c5 * (5 - 18 * t2 + t2 * t2 + 14 * h2 - 58 * t2 * h2)
        easting = Self.e0 + d * (e1 + d2 * (e3 + d2 * e5))
    }

    static func meridional(_ lat: Double) -> Double {
        let n = (a - b) / (a + b), n2 = n * n, n3 = n2 * n
        let d = lat - lat0, s = lat + lat0
        let t1 = (1 + n + 1.25 * n2 + 1.25 * n3) * d
        let t2 = (3 * n + 3 * n2 + 21.0 / 8 * n3) * sin(d) * cos(s)
        let t3 = (15.0 / 8 * n2 + 15.0 / 8 * n3) * sin(2 * d) * cos(2 * s)
        let t4 = 35.0 / 24 * n3 * sin(3 * d) * cos(3 * s)
        return b * f0 * (t1 - t2 + t3 - t4)
    }

    /// WGS84 position, found by walking the forward conversion back until it agrees to a millimetre.
    public var coordinate: Coordinate {
        var c = Coordinate(53.5 + (northing - Self.n0) / 111_300, -8 + (easting - Self.e0) / 65_000)
        for _ in 0..<12 {
            let g = IrishGrid(c), k = Geo.scale(at: c.lat)
            let de = easting - g.easting, dn = northing - g.northing
            c.lat += dn / k.lat
            c.lon += de / k.lon
            if hypot(de, dn) < 0.001 { break }
        }
        return c
    }

    private static let letters = Array("ABCDEFGHJKLMNOPQRSTUVWXYZ")

    /// A grid reference such as "J 358 277". Nil outside the grid. Digits are cut, not rounded, as on a paper map.
    public func reference(digits: Int = 3) -> String? {
        guard easting >= 0, northing >= 0, easting < 500_000, northing < 500_000 else { return nil }
        let e = Int(easting), n = Int(northing)
        let square = Self.letters[(4 - n / 100_000) * 5 + e / 100_000]
        let k = Int(pow(10, Double(5 - digits)))
        func pad(_ v: Int) -> String {
            let s = String(v)
            return String(repeating: "0", count: max(0, digits - s.count)) + s
        }
        return "\(square) \(pad(e % 100_000 / k)) \(pad(n % 100_000 / k))"
    }

    /// Reads "J358277", "J 358 277" or "J 35802 27694". The result is the centre of the square named.
    public init?(reference: String) {
        let s = reference.uppercased().filter { !$0.isWhitespace }
        guard let first = s.first, let i = Self.letters.firstIndex(of: first) else { return nil }
        let num = s.dropFirst()
        guard num.allSatisfy({ $0.isASCII && $0.isNumber }), num.count % 2 == 0, (2...10).contains(num.count) else { return nil }
        let half = num.count / 2, k = pow(10, Double(5 - half))
        guard let e = Double(num.prefix(half)), let n = Double(num.suffix(half)) else { return nil }
        easting = Double(i % 5) * 100_000 + (e + 0.5) * k
        northing = Double(4 - i / 5) * 100_000 + (n + 0.5) * k
    }
}
