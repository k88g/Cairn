import Foundation

/// Plans walks along mapped paths, tracks and quiet roads.
public final class PathPlanner: @unchecked Sendable {
    public struct Leg: Sendable {
        public let points: [Coordinate]
        /// False when no mapped path joins the two places, so the leg is only a straight line.
        public let followsPaths: Bool
        public let length: Double
        /// Metres of the leg on public road.
        public let onRoad: Double
        /// Metres on paths marked as faint or informal.
        public let onFaintPath: Double
        /// Metres between the chosen places and the nearest mapped path.
        public let offPath: Double

        /// A straight line that follows nothing.
        public static func straight(_ a: Coordinate, _ b: Coordinate) -> Leg {
            let d = Geo.distance(a, b)
            return Leg(points: [a, b], followsPaths: false, length: d, onRoad: 0, onFaintPath: 0, offPath: d)
        }

        public var reversed: Leg { Leg(points: points.reversed(), followsPaths: followsPaths, length: length, onRoad: onRoad, onFaintPath: onFaintPath, offPath: offPath) }
    }

    private let map: VectorMap
    public init(map: VectorMap) { self.map = map }

    private struct Edge { let to: VectorMap.Point, metres: Double, kind: VectorMap.Kind }

    private func graph(around pts: [Coordinate], margin: Double) -> [VectorMap.Point: [Edge]] {
        let q = pts.map(VectorMap.Point.init)
        let unit = Geo.scale(at: pts[0].lat).lon * 360 / Double(1 << VectorMap.bits)
        let m = margin / unit
        let xs = q.map { Double($0.x) }, ys = q.map { Double($0.y) }
        var g: [VectorMap.Point: [Edge]] = [:]
        for c in map.cells(minX: xs.min()! - m, minY: ys.min()! - m, maxX: xs.max()! + m, maxY: ys.max()! + m) {
            for f in map.features(in: c) where f.kind.walkable {
                for p in f.parts {
                    for (a, b) in zip(p, p.dropFirst()) where a != b {
                        // Ways that span cells are stored in each, so skip links already present.
                        if g[a]?.contains(where: { $0.to == b }) == true { continue }
                        let d = hypot(Double(a.x - b.x), Double(a.y - b.y)) * unit
                        g[a, default: []].append(Edge(to: b, metres: d, kind: f.kind))
                        g[b, default: []].append(Edge(to: a, metres: d, kind: f.kind))
                    }
                }
            }
        }
        return g
    }

    /// Joins two places by the most sensible mapped way. Roads cost more, so paths win when they are similar in length.
    /// Ground in `avoiding` is used only when there is little choice, which is how a circular route finds a different way back.
    public func leg(from a: Coordinate, to b: Coordinate, avoiding: [Coordinate] = [], snap: Double = 250) -> Leg {
        let direct = Geo.distance(a, b)
        let straight = Leg.straight(a, b)
        guard direct > 1, direct < 40_000 else { return straight }
        var g = graph(around: [a, b], margin: max(2500, direct * 0.4))
        guard !g.isEmpty else { return straight }
        let unit = Geo.scale(at: a.lat).lon * 360 / Double(1 << VectorMap.bits)

        // Attach each end to the nearest point on the nearest path, splitting that link.
        // within limits the search to paths already known to connect, so a park path beside the start cannot strand the walk.
        func attach(_ c: Coordinate, within: Set<VectorMap.Point>? = nil) -> (VectorMap.Point, Double)? {
            let p = VectorMap.Point(c), px = Double(p.x), py = Double(p.y), reach = snap / unit
            var best: (d: Double, a: VectorMap.Point, e: Edge, at: VectorMap.Point)?
            for (n, es) in g where within?.contains(n) ?? true {
                for e in es where (e.to.x, e.to.y) > (n.x, n.y) {
                    let ax = Double(n.x), ay = Double(n.y), dx = Double(e.to.x) - ax, dy = Double(e.to.y) - ay
                    if min(ax, ax + dx) - px > reach || px - max(ax, ax + dx) > reach || min(ay, ay + dy) - py > reach || py - max(ay, ay + dy) > reach { continue }
                    let t = max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)))
                    let qx = ax + t * dx, qy = ay + t * dy, d = hypot(qx - px, qy - py)
                    if d <= reach, best == nil || d < best!.d { best = (d, n, e, VectorMap.Point(x: Int32(qx.rounded()), y: Int32(qy.rounded()))) }
                }
            }
            guard let s = best else { return nil }
            for end in [s.a, s.e.to] where end != s.at {
                let d = hypot(Double(end.x - s.at.x), Double(end.y - s.at.y)) * unit
                g[s.at, default: []].append(Edge(to: end, metres: d, kind: s.e.kind))
                g[end, default: []].append(Edge(to: s.at, metres: d, kind: s.e.kind))
            }
            return (s.at, s.d * unit)
        }
        func connected(to p: VectorMap.Point) -> Set<VectorMap.Point> {
            var seen: Set = [p], stack = [p]
            while let n = stack.popLast() { for e in g[n] ?? [] where seen.insert(e.to).inserted { stack.append(e.to) } }
            return seen
        }
        guard var (goal, d1) = attach(b), var (start, d0) = attach(a) else { return straight }
        let reach = connected(to: goal)
        if !reach.contains(start) {
            // Keep to the bigger network. The smaller one is usually a loop in a park that joins nothing.
            let mine = connected(to: start)
            if mine.count > reach.count, let other = attach(b, within: mine) {
                (goal, d1) = other
            } else if let other = attach(a, within: reach) {
                (start, d0) = other
            } else if let other = attach(b, within: mine) {
                (goal, d1) = other
            } else { return straight }
        }

        let used = Set(avoiding.map(VectorMap.Point.init))
        func cost(_ e: Edge, from n: VectorMap.Point) -> Double {
            let again = !used.isEmpty && used.contains(e.to) && used.contains(n) ? 4.0 : 1
            return again * e.metres * (e.kind == .roadMain ? 2.5 : e.kind == .roadMinor ? 1.6 : e.kind == .street ? 1.2 : e.kind == .pathFaint ? 1.25 : 1)
        }
        func guess(_ p: VectorMap.Point) -> Double { hypot(Double(p.x - goal.x), Double(p.y - goal.y)) * unit }
        var heap = Heap(), best: [VectorMap.Point: Double] = [start: 0], from: [VectorMap.Point: (VectorMap.Point, Edge)] = [:]
        heap.push(guess(start), start)
        var done = Set<VectorMap.Point>()
        while let n = heap.pop() {
            if n == goal { break }
            guard done.insert(n).inserted else { continue }
            let base = best[n]!
            for e in g[n] ?? [] where !done.contains(e.to) {
                let c = base + cost(e, from: n)
                if c < best[e.to] ?? .infinity {
                    best[e.to] = c
                    from[e.to] = (n, e)
                    heap.push(c + guess(e.to), e.to)
                }
            }
        }
        guard start == goal || from[goal] != nil else { return straight }
        var pts = [goal.coordinate], road = 0.0, faint = 0.0, at = goal
        while at != start, let (p, e) = from[at] {
            pts.append(p.coordinate)
            if e.kind == .roadMinor || e.kind == .roadMain { road += e.metres }
            if e.kind == .pathFaint { faint += e.metres }
            at = p
        }
        let line = RouteLine([a] + pts.reversed() + [b])
        return Leg(points: line.points, followsPaths: true, length: line.length, onRoad: road, onFaintPath: faint, offPath: d0 + d1)
    }

    private struct Heap {
        private var items: [(Double, VectorMap.Point)] = []

        mutating func push(_ k: Double, _ p: VectorMap.Point) {
            items.append((k, p))
            var i = items.count - 1
            while i > 0, items[i].0 < items[(i - 1) / 2].0 {
                items.swapAt(i, (i - 1) / 2)
                i = (i - 1) / 2
            }
        }

        mutating func pop() -> VectorMap.Point? {
            guard let top = items.first else { return nil }
            let last = items.removeLast()
            if !items.isEmpty {
                items[0] = last
                var i = 0
                while true {
                    var s = i
                    for c in [2 * i + 1, 2 * i + 2] where c < items.count && items[c].0 < items[s].0 { s = c }
                    if s == i { break }
                    items.swapAt(i, s)
                    i = s
                }
            }
            return top.1
        }
    }
}
