import Foundation

/// One square of the map at one zoom level.
public struct TileKey: Hashable, Sendable {
    public let z: Int, x: Int, y: Int
    public init(z: Int, x: Int, y: Int) { self.z = z; self.x = x; self.y = y }
}

/// Which squares to draw ahead of time: all of Northern Ireland from far out, and the mountain areas close up.
public enum TilePlan {
    public static func tiles(for areas: [RangeArea]) -> [TileKey] {
        var out: [TileKey] = []
        for z in 6...12 { out += box(z, (54.0, -8.25), (55.35, -5.4)) }
        for z in 13...14 {
            var seen = Set<TileKey>()
            for a in areas {
                for p in a.parts {
                    for c in p { seen.insert(key(z, c)) }
                    let lat = p.map(\.lat), lon = p.map(\.lon)
                    guard let s = lat.min(), let n = lat.max(), let w = lon.min(), let e = lon.max() else { continue }
                    for t in box(z, (s, w), (n, e)) where !seen.contains(t) {
                        let mid = MapScene.corner(z: z, x: Double(t.x) + 0.5, y: Double(t.y) + 0.5)
                        if a.contains(mid) { seen.insert(t) }
                    }
                }
            }
            out += seen.sorted { ($0.x, $0.y) < ($1.x, $1.y) }
        }
        return out
    }

    public static func key(_ z: Int, _ c: Coordinate) -> TileKey {
        let p = VectorMap.Point(c), s = VectorMap.bits - z
        return TileKey(z: z, x: Int(p.x) >> s, y: Int(p.y) >> s)
    }

    private static func box(_ z: Int, _ sw: (Double, Double), _ ne: (Double, Double)) -> [TileKey] {
        let a = key(z, Coordinate(ne.0, sw.1)), b = key(z, Coordinate(sw.0, ne.1))
        return (a.x...b.x).flatMap { x in (a.y...b.y).map { TileKey(z: z, x: x, y: $0) } }
    }
}