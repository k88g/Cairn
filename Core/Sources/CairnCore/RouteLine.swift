import Foundation

/// Adds up climb and descent while ignoring height wiggles smaller than the gate.
public struct ClimbCounter: Codable, Sendable, Equatable {
    public private(set) var up = 0.0
    public private(set) var down = 0.0
    private var reference: Double?
    private let gate: Double

    public init(gate: Double = 3) { self.gate = gate }

    public mutating func add(_ h: Double) {
        guard let r = reference else { reference = h; return }
        if h - r >= gate { up += h - r; reference = h } else if r - h >= gate { down += r - h; reference = h }
    }

    /// Start again from a new height without counting the jump, such as after a pause.
    public mutating func rebase() { reference = nil }
}

/// A walkable line with true ground distances along it.
public struct RouteLine: Sendable {
    public let points: [Coordinate]
    /// Metres from the start to each point.
    public let along: [Double]

    public init(_ pts: [Coordinate]) {
        var p: [Coordinate] = [], d: [Double] = []
        for c in pts where c.isValid && p.last != c {
            d.append(p.last.map { d.last! + Geo.distance($0, c) } ?? 0)
            p.append(c)
        }
        points = p
        along = d
    }

    public var length: Double { along.last ?? 0 }
    public var reversed: RouteLine { RouteLine(points.reversed()) }

    public func coordinate(at distance: Double) -> Coordinate? {
        guard let first = points.first, let last = points.last else { return nil }
        if distance <= 0 { return first }
        if distance >= length { return last }
        var lo = 0, hi = along.count - 1
        while hi - lo > 1 {
            let m = (lo + hi) / 2
            if along[m] <= distance { lo = m } else { hi = m }
        }
        let t = (distance - along[lo]) / (along[hi] - along[lo])
        let a = points[lo], b = points[hi]
        return Coordinate(a.lat + (b.lat - a.lat) * t, a.lon + (b.lon - a.lon) * t)
    }

    /// Where on the line a position is. Lines that cross or double back have several answers,
    /// so `near` (the last known distance along) decides between places that are about as close.
    public func locate(_ c: Coordinate, near: Double? = nil) -> (along: Double, offset: Double, point: Coordinate)? {
        guard points.count > 1 else { return nil }
        var best: (score: Double, along: Double, offset: Double, point: Coordinate)?
        for i in 1..<points.count {
            let r = Geo.project(c, onto: points[i - 1], points[i])
            let s = along[i - 1] + (along[i] - along[i - 1]) * r.t
            // Moving on along the route is likelier than going back. That settles the turn of an out-and-back,
            // where the way ahead and the way behind are the same path.
            let score = r.distance + (near.map { n in min(s >= n ? (s - n) * 0.1 : (n - s) * 0.25, 60) + abs(s - n) * 0.001 } ?? 0)
            if best == nil || score < best!.score { best = (score, s, r.distance, r.point) }
        }
        return best.map { ($0.along, $0.offset, $0.point) }
    }
}

/// Heights along a route, read from terrain data.
public struct ElevationProfile: Sendable {
    public struct Sample: Sendable, Hashable {
        public let distance: Double
        public let height: Double
    }

    public let samples: [Sample]
    public let ascent: Double, descent: Double
    public let highest: Double, lowest: Double
    /// Steepness over 100 m stretches, as a fraction (0.25 is 25%).
    public let steepest: Double, average: Double
    /// Share of the line that had terrain data. Below 1, totals are too low and the app says so.
    public let coverage: Double

    public init?(_ line: RouteLine, terrain: TerrainModel, step: Double = 20) {
        guard line.length > 0 else { return nil }
        var s: [Sample] = [], count = 0, climb = ClimbCounter()
        var d = 0.0
        while true {
            count += 1
            if let c = line.coordinate(at: d), let h = terrain.height(c) {
                s.append(Sample(distance: d, height: h))
                climb.add(h)
            } else {
                climb.rebase()
            }
            if d >= line.length { break }
            d = min(d + step, line.length)
        }
        guard s.count > 1 else { return nil }
        samples = s
        ascent = climb.up
        descent = climb.down
        highest = s.map(\.height).max()!
        lowest = s.map(\.height).min()!
        coverage = Double(s.count) / Double(count)
        var worst = 0.0
        let reach = max(1, Int(100 / step))
        if s.count > reach {
            for i in reach..<s.count {
                let run = s[i].distance - s[i - reach].distance
                if run > 0, run < 150 { worst = max(worst, abs(s[i].height - s[i - reach].height) / run) }
            }
        }
        steepest = worst
        average = (ascent + descent) / line.length
    }

    /// Climb still ahead from a distance along the route.
    public func ascentRemaining(from distance: Double) -> Double {
        var c = ClimbCounter()
        for s in samples where s.distance >= distance { c.add(s.height) }
        return c.up
    }

    public func height(at distance: Double) -> Double? {
        guard let i = samples.firstIndex(where: { $0.distance >= distance }) else { return samples.last?.height }
        guard i > 0 else { return samples[0].height }
        let a = samples[i - 1], b = samples[i]
        return a.height + (b.height - a.height) * (distance - a.distance) / (b.distance - a.distance)
    }
}

/// Walking time by Naismith's rule: 5 km an hour, plus an hour for each 600 m of climb. Stops are not included.
public enum WalkingTime {
    public static func seconds(distance: Double, ascent: Double, kmh: Double = 5) -> Double {
        distance / (kmh / 3.6) + ascent / 600 * 3600
    }
}

/// A rating worked out from length, climb and steepness. It says nothing about weather, ground or how hard the way is to find.
public enum Effort: String, Codable, Sendable, CaseIterable {
    case easy = "Easy", moderate = "Moderate", hard = "Hard", severe = "Very hard"

    public init(distance: Double, ascent: Double, steepest: Double) {
        let score = distance / 1000 + ascent / 100
        let base = score < 7 ? 0 : score < 16 ? 1 : score < 28 ? 2 : 3
        self = Effort.allCases[min(3, base + (steepest > 0.45 && base < 2 ? 1 : 0))]
    }
}
