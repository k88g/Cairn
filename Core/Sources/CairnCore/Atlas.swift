import Foundation

public struct SourceInfo: Codable, Sendable, Identifiable, Hashable {
    public let id: String, name: String, licence: String, url: String, use: String
}

public struct MountainRange: Codable, Sendable, Identifiable, Hashable {
    public let id: String, name: String, about: String
    /// Short enough to sit on the map.
    public let label: String
}

public struct Peak: Codable, Sendable, Identifiable, Hashable {
    public enum Kind: String, Codable, Sendable {
        case hill
        /// A named top that only OpenStreetMap lists. Shown, but marked as not cross-checked.
        case top
    }
    public enum Confidence: String, Codable, Sendable { case high, medium, low }
    public struct Height: Codable, Sendable, Hashable { public let source: String, metres: Double }
    public struct Discrepancy: Codable, Sendable, Hashable { public let source: String, metres: Double, difference: Double }
    public struct Terrain: Codable, Sendable, Hashable {
        public let summitSlope: Double
        public let steepestSide: String, steepestSlope: Double
        public let gentlestSide: String, gentlestSlope: Double
    }

    public let id: String, name: String, altNames: [String], irishName: String?
    public let range: String, kind: Kind
    public let lat: Double, lon: Double, gridRef: String
    public let height: Double, prominence: Double?
    public let classes: [String], feature: String?, survey: String?
    public let heights: [Height], discrepancies: [Discrepancy]
    public let terrain: Terrain?
    public let confidence: Confidence, checked: String
    public let mountainViews: String?

    public var coordinate: Coordinate { Coordinate(lat, lon) }
}

public struct Parking: Codable, Sendable, Identifiable, Hashable {
    public let id: String, name: String?, lat: Double, lon: Double
    public let fee: String?, surface: String?, capacity: String?
    public var coordinate: Coordinate { Coordinate(lat, lon) }
}

public struct Landmark: Codable, Sendable, Identifiable, Hashable {
    public let id: String, name: String?, lat: Double, lon: Double, kind: String
    public var coordinate: Coordinate { Coordinate(lat, lon) }
}

public struct MappedRoute: Codable, Sendable, Identifiable, Hashable {
    public let id: String, name: String, range: String?
    public let `operator`: String?, website: String?
    public let distance: Double, signedDistance: Double?
    public let ascent: Double?, descent: Double?, highest: Double?, lowest: Double?
    /// Degrees, over 100 m stretches.
    public let steepest: Double?
    public let circular: Bool?
    /// True when the mapped line has no gaps, so it can be followed.
    public let continuous: Bool
    public let peaks: [String], notes: [String], checked: String
    public let parts: [[[Double]]]

    public var lines: [[Coordinate]] { parts.map { $0.map { Coordinate($0[0], $0[1]) } } }
    public var effort: Effort? { ascent.map { Effort(distance: distance, ascent: $0, steepest: tan((steepest ?? 0) * .pi / 180)) } }
}

/// The ground around the listed mountains of one range. Our own drawing: these ranges have no official outline.
public struct RangeArea: Sendable, Identifiable, Hashable {
    public let id: String
    /// Outer edges, biggest first.
    public let parts: [[Coordinate]]
    /// Middle of the biggest part, for its name.
    public let centre: Coordinate

    public init(id: String, parts: [[Coordinate]]) {
        self.id = id
        self.parts = parts
        var a = 0.0, y = 0.0, x = 0.0
        if let p = parts.first, let o = p.first {
            for (i, c) in p.enumerated() {
                let d = p[(i + 1) % p.count], w = (c.lon - o.lon) * (d.lat - o.lat) - (d.lon - o.lon) * (c.lat - o.lat)
                a += w
                y += (c.lat + d.lat - 2 * o.lat) * w
                x += (c.lon + d.lon - 2 * o.lon) * w
            }
            centre = a == 0 ? o : Coordinate(o.lat + y / (3 * a), o.lon + x / (3 * a))
        } else { centre = Coordinate(0, 0) }
    }

    public func contains(_ c: Coordinate) -> Bool { parts.contains { Self.inside(c, $0) } }

    private static func inside(_ c: Coordinate, _ p: [Coordinate]) -> Bool {
        var hit = false, j = p.count - 1
        for i in p.indices {
            if (p[i].lat > c.lat) != (p[j].lat > c.lat), c.lon < (p[j].lon - p[i].lon) * (c.lat - p[i].lat) / (p[j].lat - p[i].lat) + p[i].lon { hit.toggle() }
            j = i
        }
        return hit
    }
}

/// The mountain database. It is a plain data file, so it can be updated without touching any screen.
public struct Atlas: Sendable {
    private struct File: Codable {
        let version: Int, checked: String
        let sources: [SourceInfo], ranges: [MountainRange], peaks: [Peak], parking: [Parking], landmarks: [Landmark]
    }
    private struct RouteFile: Codable { let version: Int, routes: [MappedRoute] }

    public let sources: [SourceInfo], ranges: [MountainRange], peaks: [Peak], parking: [Parking], landmarks: [Landmark]
    public let routes: [MappedRoute], checked: String
    /// In the same order as the ranges.
    public let areas: [RangeArea]
    private let byID: [String: Peak]
    private let keys: [(String, Peak)]

    public init(atlas: Data, routes: Data, areas: Data) throws {
        let shapes = try JSONDecoder().decode([String: [[[Double]]]].self, from: areas)
        let f = try JSONDecoder().decode(File.self, from: atlas)
        self.routes = try JSONDecoder().decode(RouteFile.self, from: routes).routes
        (sources, ranges, peaks, parking, landmarks, checked) = (f.sources, f.ranges, f.peaks, f.parking, f.landmarks, f.checked)
        self.areas = f.ranges.compactMap { r in shapes[r.id].map { RangeArea(id: r.id, parts: $0.map { $0.map { Coordinate($0[0], $0[1]) } }) } }
        byID = Dictionary(f.peaks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        keys = f.peaks.map { p in (([p.name, p.irishName ?? ""] + p.altNames).map(Self.fold).joined(separator: "|"), p) }
    }

    public func peak(_ id: String) -> Peak? { byID[id] }
    public func range(_ id: String) -> MountainRange? { ranges.first { $0.id == id } }
    public func area(_ id: String) -> RangeArea? { areas.first { $0.id == id } }
    public func range(at c: Coordinate) -> MountainRange? { areas.first { $0.contains(c) }.flatMap { range($0.id) } }
    public func source(_ id: String) -> SourceInfo? { sources.first { $0.id == id } }

    /// Hills in a range, highest first. Named tops are left out unless asked for.
    public func peaks(in range: String, tops: Bool = false) -> [Peak] { peaks.filter { $0.range == range && (tops || $0.kind == .hill) } }
    public func routes(in range: String) -> [MappedRoute] { routes.filter { $0.range == range } }
    public func routes(passing peak: String) -> [MappedRoute] { routes.filter { $0.peaks.contains(peak) } }

    static func fold(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en")).filter { $0.isLetter || $0.isNumber }
    }

    /// Finds peaks by any of their names, ignoring accents, spaces and capitals. Hills come before minor tops.
    public func search(_ text: String) -> [Peak] {
        let q = Self.fold(text)
        guard !q.isEmpty else { return [] }
        return keys.compactMap { k, p -> (Int, Peak)? in
            guard k.contains(q) else { return nil }
            return ((k.hasPrefix(q) ? 0 : 1) + (p.kind == .hill ? 0 : 2), p)
        }.sorted { ($0.0, -$0.1.height) < ($1.0, -$1.1.height) }.map(\.1)
    }

    public func nearestPeaks(to c: Coordinate, count: Int, excluding id: String? = nil, tops: Bool = false) -> [(peak: Peak, distance: Double)] {
        closest(peaks.filter { $0.id != id && (tops || $0.kind == .hill) }, to: c, count: count, at: \.coordinate).map { ($0.0, $0.1) }
    }

    public func nearestParking(to c: Coordinate, count: Int) -> [(place: Parking, distance: Double)] {
        closest(parking, to: c, count: count, at: \.coordinate).map { ($0.0, $0.1) }
    }

    public func nearestLandmarks(to c: Coordinate, count: Int) -> [(landmark: Landmark, distance: Double)] {
        closest(landmarks, to: c, count: count, at: \.coordinate).map { ($0.0, $0.1) }
    }

    private func closest<T>(_ items: [T], to c: Coordinate, count: Int, at: (T) -> Coordinate) -> [(T, Double)] {
        let k = Geo.scale(at: c.lat)
        return items.map { i -> (T, Double) in
            let p = at(i)
            return (i, hypot((p.lat - c.lat) * k.lat, (p.lon - c.lon) * k.lon))
        }.sorted { $0.1 < $1.1 }.prefix(count).map { ($0.0, Geo.distance(c, at($0.0))) }
    }
}
