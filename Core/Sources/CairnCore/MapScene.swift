import Foundation

/// A colour as 0xRRGGBB plus opacity, so the core needs no graphics library.
public struct Ink: Sendable, Hashable {
    public let rgb: UInt32, alpha: Double
    public init(_ rgb: UInt32, _ alpha: Double = 1) { self.rgb = rgb; self.alpha = alpha }
}

public enum MapLook: String, Codable, Sendable, CaseIterable {
    case topo = "Topographic", relief = "Terrain", contours = "Contours"
}

struct MapPalette {
    let sea, land, wood, water, waterLine, contour, contourLabel, roadCase, road, path, faint, wall, cliff, border, text, halo, waterText, shade, light: Ink

    static let day = MapPalette(
        sea: Ink(0xC9DDE6), land: Ink(0xFAF9F3), wood: Ink(0xD9E6CD), water: Ink(0xBAD6E4), waterLine: Ink(0x5E98B8),
        contour: Ink(0xB07F4F), contourLabel: Ink(0x7D5429), roadCase: Ink(0x9A958A), road: Ink(0xFFFFFF), path: Ink(0x1F2A22), faint: Ink(0x1F2A22, 0.6),
        wall: Ink(0x5B5F5A), cliff: Ink(0x4A4A46), border: Ink(0x7B6A8E), text: Ink(0x18241B), halo: Ink(0xFAF9F3, 0.9), waterText: Ink(0x2C6385), shade: Ink(0x2B2A3A), light: Ink(0xFFFFFF))
    static let night = MapPalette(
        sea: Ink(0x0E1B22), land: Ink(0x171C18), wood: Ink(0x1C2B20), water: Ink(0x1B3645), waterLine: Ink(0x4F88A6),
        contour: Ink(0x8A6B4A), contourLabel: Ink(0xC9A47C), roadCase: Ink(0x0B0E0C), road: Ink(0x59615A), path: Ink(0xE3ECE3), faint: Ink(0xE3ECE3, 0.6),
        wall: Ink(0x9CAD9E), cliff: Ink(0xB5BCB5), border: Ink(0xA893BF), text: Ink(0xE3ECE3), halo: Ink(0x101712, 0.9), waterText: Ink(0x8FC1DC), shade: Ink(0x000000), light: Ink(0xDDE6DD))
}

/// Everything needed to paint one map tile, worked out without any graphics library.
/// The app paints it with Core Graphics. The preview tool writes it as SVG.
public struct MapScene: Sendable {
    public struct P: Sendable { public var x: Double, y: Double }
    public enum Op: Sendable {
        case fill([[P]], Ink)
        case stroke([[P]], width: Double, Ink, dash: [Double])
        /// Side x side cells from -1 (full shadow) to 1 (full light), stretched over the tile.
        case shade([Float], side: Int, dark: Ink, light: Ink, strength: Double)
        case text(String, at: P, size: Double, Ink, halo: Ink, angle: Double, bold: Bool)
        case dot(at: P, radius: Double, Ink, ring: Ink)
        case letter(String, at: P, Ink, back: Ink)
    }

    /// Tiles are drawn on a 256 point square.
    public static let size = 256.0
    public let background: Ink
    public internal(set) var ops: [Op] = []

    /// The box of ground a tile covers.
    public static func corner(z: Int, x: Double, y: Double) -> Coordinate {
        let n = Double(1 << z)
        return Coordinate(atan(sinh(.pi * (1 - 2 * y / n))).deg, x / n * 360 - 180)
    }
}

public final class MapComposer: @unchecked Sendable {
    public let detail: VectorMap, overview: VectorMap
    public let terrain: TerrainModel

    public init(detail: VectorMap, overview: VectorMap, terrain: TerrainModel) {
        self.detail = detail
        self.overview = overview
        self.terrain = terrain
    }

    /// Metres between contour lines at a zoom level. Nil when they would only be clutter.
    public static func interval(_ z: Int) -> (step: Double, bold: Double)? {
        switch z {
        case ..<11: nil
        case 11: (100, 500)
        case 12: (50, 250)
        case 13: (20, 100)
        default: (10, 50)
        }
    }

    /// Heights on a lattice over the tile, with a one-cell border so shading meets at tile edges.
    private func lattice(z: Int, x: Int, y: Int, cells n: Int) -> (heights: [Double], side: Int) {
        let side = n + 3
        var h = [Double](repeating: .nan, count: side * side)
        // Converting every sample to the Irish Grid is slow and pointless: across one tile the conversion is almost flat,
        // so convert a coarse 9 x 9 set and blend between them (checked to well under a metre).
        let k = 8, lo = -1.0 / Double(n), span = 1 + 2.0 / Double(n)
        let coarse = (0...k).map { j in (0...k).map { i in
            IrishGrid(MapScene.corner(z: z, x: Double(x) + lo + span * Double(i) / Double(k), y: Double(y) + lo + span * Double(j) / Double(k)))
        } }
        for j in 0..<side {
            let v = Double(j) / Double(side - 1) * Double(k), b = min(k - 1, Int(v)), fv = v - Double(b)
            for i in 0..<side {
                let u = Double(i) / Double(side - 1) * Double(k), a = min(k - 1, Int(u)), fu = u - Double(a)
                func mix(_ f: (IrishGrid) -> Double) -> Double {
                    (f(coarse[b][a]) * (1 - fu) + f(coarse[b][a + 1]) * fu) * (1 - fv) + (f(coarse[b + 1][a]) * (1 - fu) + f(coarse[b + 1][a + 1]) * fu) * fv
                }
                if let m = terrain.height(IrishGrid(easting: mix(\.easting), northing: mix(\.northing))) { h[j * side + i] = m }
            }
        }
        return (h, side)
    }

    public func scene(z: Int, x: Int, y: Int, look: MapLook = .topo, night: Bool = false) -> MapScene {
        let c = night ? MapPalette.night : .day
        var s = MapScene(background: look == .contours ? c.land : c.sea)
        let size = MapScene.size, tile = Double(1 << (VectorMap.bits - z)), ox = Double(x) * tile, oy = Double(y) * tile
        func at(_ p: VectorMap.Point) -> MapScene.P { .init(x: (Double(p.x) - ox) / tile * size, y: (Double(p.y) - oy) / tile * size) }

        // Labels near an edge are drawn by both tiles, so nothing is cut in half.
        let pack = z >= 12 ? detail : overview, pad = tile * 0.35
        var by: [VectorMap.Kind: [VectorMap.Feature]] = [:]
        for cell in pack.cells(minX: ox - pad, minY: oy - pad, maxX: ox + tile + pad, maxY: oy + tile + pad) {
            for f in pack.features(in: cell) { by[f.kind, default: []].append(f) }
        }
        func near(_ ps: [MapScene.P], _ m: Double = 12) -> Bool {
            var a = Double.infinity, b = -a, d = Double.infinity, e = -d
            for p in ps { a = min(a, p.x); b = max(b, p.x); d = min(d, p.y); e = max(e, p.y) }
            return b > -m && a < size + m && e > -m && d < size + m
        }
        func lines(_ k: VectorMap.Kind) -> [[MapScene.P]] { (by[k] ?? []).flatMap { $0.parts.map { $0.map(at) } }.filter { near($0) } }
        func fill(_ k: VectorMap.Kind, _ ink: Ink) {
            for f in by[k] ?? [] {
                let r = f.parts.map { $0.map(at) }
                if near(r[0], 0) { s.ops.append(.fill(r, ink)) }
            }
        }
        func stroke(_ k: VectorMap.Kind, _ w: Double, _ ink: Ink, _ dash: [Double] = []) {
            let l = lines(k)
            if !l.isEmpty { s.ops.append(.stroke(l, width: w, ink, dash: dash)) }
        }

        let grow = max(0.7, min(1.5, 1 + Double(z - 15) * 0.2))
        if look != .contours {
            fill(.land, c.land)
            if look == .topo { fill(.wood, c.wood) }
        }

        // Relief
        let cells = z >= 11 ? 128 : 96
        let (h, side) = lattice(z: z, x: x, y: y, cells: cells)
        let ground = 40_075_016.686 * cos(MapScene.corner(z: z, x: 0, y: Double(y) + 0.5).lat.rad) / Double(1 << z) / Double(cells)
        if look != .contours {
            // Vertical exaggeration eases off as you zoom in, where slopes speak for themselves.
            let lift = look == .relief ? 2.4 : 1.5
            let zf = z < 12 ? lift * 1.6 : lift
            var shade = [Float](repeating: 0, count: (cells + 1) * (cells + 1))
            for j in 0...cells {
                for i in 0...cells {
                    let k = (j + 1) * side + i + 1
                    let dx = (h[k + 1] - h[k - 1]) / (2 * ground) * zf, dy = (h[k + side] - h[k - side]) / (2 * ground) * zf
                    guard dx.isFinite, dy.isFinite else { continue }
                    // Light from the north-west at 45 degrees, as on printed maps. Flat ground is 0.
                    let lit = (1 + (dx + dy) * 0.7071) / (1.41421 * sqrt(1 + dx * dx + dy * dy))
                    shade[j * (cells + 1) + i] = Float(max(-1, min(1, (lit - 0.7071) / 0.7071)))
                }
            }
            s.ops.append(.shade(shade, side: cells + 1, dark: c.shade, light: c.light, strength: look == .relief ? 0.75 : 0.38))
        }

        // Contours
        var labels: [MapScene.Op] = []
        if look != .relief, let (step, bold) = Self.interval(z) {
            var thin: [[MapScene.P]] = [], thick: [[MapScene.P]] = []
            let unit = size / Double(cells)
            for l in Contours.lines(h, side: side, interval: step) {
                var p = l.points.map { MapScene.P(x: ($0.x - 1) * unit, y: ($0.y - 1) * unit) }
                if l.closed, let f = p.first { p.append(f) }
                let isBold = l.height.truncatingRemainder(dividingBy: bold) == 0
                if isBold { thick.append(p) } else { thin.append(p) }
                if isBold, z >= 13, p.count > 40 {
                    // One label for each long line, uphill side up, well inside the tile.
                    let i = p.count / 2, a = p[i - 3], b = p[i + 3], m = p[i]
                    if m.x > 24, m.x < size - 24, m.y > 14, m.y < size - 14 {
                        var t = atan2(b.y - a.y, b.x - a.x).deg
                        if t > 90 { t -= 180 } else if t < -90 { t += 180 }
                        labels.append(.text(String(Int(l.height)), at: m, size: 8.5, c.contourLabel, halo: c.halo, angle: t, bold: false))
                    }
                }
            }
            let soft = Ink(c.contour.rgb, look == .contours ? 0.8 : 0.55)
            s.ops.append(.stroke(thin, width: 0.55, soft, dash: []))
            s.ops.append(.stroke(thick, width: 1.1, Ink(c.contour.rgb, 0.85), dash: []))
        }

        if look != .contours {
            fill(.water, c.water)
            stroke(.river, z < 9 ? 0.5 : 1.8 * grow, c.waterLine)
            if z >= 13 { stroke(.stream, 0.9 * grow, c.waterLine) }
        } else {
            for f in by[.water] ?? [] { s.ops.append(.stroke(f.parts.map { ($0 + $0.prefix(1)).map(at) }, width: 0.8, c.waterLine, dash: [])) }
        }
        stroke(.border, 1.4, c.border, [8, 3, 2, 3])
        stroke(.cliff, 1.8 * grow, c.cliff, [1.5, 1.5])
        if z >= 15 { stroke(.wall, 0.8, c.wall) }
        stroke(.mourneWall, 1.9 * grow, c.wall)

        if look != .contours {
            if z >= 14 { stroke(.street, 2.2 * grow, c.roadCase); stroke(.street, 1.3 * grow, c.road) }
            if z >= 12 {
                stroke(.roadMinor, 3.4 * grow, c.roadCase)
                stroke(.roadMinor, 2.2 * grow, c.road)
            }
            stroke(.roadMain, 4.4 * grow, c.roadCase)
            stroke(.roadMajor, z >= 12 ? 5.6 * grow : 1.8, c.roadCase)
            if z >= 12 {
                stroke(.roadMain, 3.1 * grow, c.road)
                stroke(.roadMajor, 4.2 * grow, c.road)
            }
        }
        if z >= 13 {
            stroke(.track, 1.5 * grow, c.path, [6, 2])
            stroke(.path, 1.25 * grow, c.path, [3, 2])
            stroke(.pathFaint, 1.1 * grow, c.faint, [1.2, 2.6])
        }
        s.ops += labels

        for f in by[.waterLabel] ?? [] where z >= 13 || (pack === overview && z >= 9) {
            s.ops.append(.text(f.name, at: at(f.parts[0][0]), size: 10, c.waterText, halo: c.halo, angle: 0, bold: false))
        }
        if look != .contours {
            // Cities beat towns, then the more northerly wins. A label gives way even to one that is itself hidden,
            // so neighbouring tiles always agree on what to show.
            let names = ((by[.cityLabel] ?? []).map { (f: $0, city: true) } + (z < 9 ? [] : by[.placeLabel] ?? []).map { (f: $0, city: false) })
                .map { (name: $0.f.name, at: at($0.f.parts[0][0]), city: $0.city) }
            for (i, n) in names.enumerated() {
                let hidden = names.enumerated().contains { j, o in
                    guard i != j, abs(o.at.y - n.at.y) < 15, abs(o.at.x - n.at.x) < Double(o.name.count + n.name.count) * 3.3 else { return false }
                    return o.city != n.city ? o.city : (o.at.y, o.at.x, o.name) < (n.at.y, n.at.x, n.name)
                }
                if !hidden { s.ops.append(.text(n.name, at: n.at, size: n.city ? 13 : z >= 12 ? 11.5 : 11, c.text, halo: c.halo, angle: 0, bold: true)) }
            }
        }
        if z >= 14 {
            for f in by[.parking] ?? [] { s.ops.append(.letter("P", at: at(f.parts[0][0]), Ink(0xFFFFFF), back: c.waterText)) }
            for k in [VectorMap.Kind.shelter, .waterfall, .cave] {
                for f in by[k] ?? [] {
                    let p = at(f.parts[0][0])
                    s.ops.append(.dot(at: p, radius: 2.6, k == .waterfall ? c.waterText : c.text, ring: c.halo))
                    if z >= 15, !f.name.isEmpty { s.ops.append(.text(f.name, at: .init(x: p.x, y: p.y + 10), size: 9, c.text, halo: c.halo, angle: 0, bold: false)) }
                }
            }
        }
        if z >= 16 { for f in by[.guidepost] ?? [] { s.ops.append(.dot(at: at(f.parts[0][0]), radius: 1.8, c.text, ring: c.halo)) } }
        return s
    }
}
