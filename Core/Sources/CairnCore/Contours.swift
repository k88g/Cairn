import Foundation

/// Contour lines from a square grid of heights (marching squares).
public enum Contours {
    public struct Line: Sendable {
        public let height: Double
        /// Grid units: (0,0) is the first sample, x to the right, y downwards.
        public let points: [(x: Double, y: Double)]
        public let closed: Bool
    }

    /// heights is row-major, `side` x `side`. NaN marks missing data, and cells touching it are left blank.
    public static func lines(_ heights: [Double], side: Int, interval: Double) -> [Line] {
        precondition(heights.count == side * side)
        var lo = Double.infinity, hi = -Double.infinity
        for h in heights where !h.isNaN { lo = min(lo, h); hi = max(hi, h) }
        guard lo.isFinite, hi > lo else { return [] }
        var out: [Line] = []
        var level = max(interval, (lo / interval).rounded(.up) * interval)
        while level <= hi {
            out += trace(heights, side, level)
            level += interval
        }
        return out
    }

    // An edge is named by its lower-left sample and direction: even = to the right, odd = downwards.
    private static func trace(_ h: [Double], _ n: Int, _ level: Double) -> [Line] {
        // Nudging the level avoids lines that run exactly through samples.
        let z = level + 1e-7
        var links: [Int: [Int]] = [:]
        func join(_ a: Int, _ b: Int) {
            links[a, default: []].append(b)
            links[b, default: []].append(a)
        }
        for j in 0..<(n - 1) {
            for i in 0..<(n - 1) {
                let k = j * n + i
                let a = h[k], b = h[k + 1], c = h[k + n + 1], d = h[k + n]
                if a.isNaN || b.isNaN || c.isNaN || d.isNaN { continue }
                let code = (a > z ? 1 : 0) | (b > z ? 2 : 0) | (c > z ? 4 : 0) | (d > z ? 8 : 0)
                if code == 0 || code == 15 { continue }
                let top = k * 2, left = k * 2 + 1, bottom = (k + n) * 2, right = (k + 1) * 2 + 1
                switch code {
                case 1, 14: join(left, top)
                case 2, 13: join(top, right)
                case 4, 11: join(right, bottom)
                case 8, 7: join(bottom, left)
                case 3, 12: join(left, right)
                case 6, 9: join(top, bottom)
                default:
                    // Saddle: the middle of the cell decides which corners connect.
                    let mid = (a + b + c + d) / 4 > z
                    if (code == 5) == mid { join(left, bottom); join(top, right) } else { join(left, top); join(right, bottom) }
                }
            }
        }
        func point(_ e: Int) -> (x: Double, y: Double) {
            let k = e / 2, i = k % n, j = k / n
            let p = h[k], q = e % 2 == 0 ? h[k + 1] : h[k + n]
            let t = (z - p) / (q - p)
            return e % 2 == 0 ? (Double(i) + t, Double(j)) : (Double(i), Double(j) + t)
        }
        var seen = Set<Int>(), out: [Line] = []
        func walk(_ start: Int, closed: Bool) {
            var pts = [point(start)], at = start
            seen.insert(start)
            while let next = links[at]?.first(where: { !seen.contains($0) }) {
                seen.insert(next)
                pts.append(point(next))
                at = next
            }
            if pts.count > 1 { out.append(Line(height: level, points: pts, closed: closed)) }
        }
        for (e, l) in links where l.count == 1 && !seen.contains(e) { walk(e, closed: false) }
        for e in links.keys where !seen.contains(e) { walk(e, closed: true) }
        return out
    }
}
