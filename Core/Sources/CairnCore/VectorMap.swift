import Foundation

/// Reader for the offline map files made by tools/build_map.py.
public final class VectorMap: @unchecked Sendable {
    public enum Kind: UInt8, Sendable {
        case land = 1, wood, water, river, stream, roadMajor, roadMinor, track, path, pathFaint, mourneWall, wall, cliff, street, roadMain
        case placeLabel = 20, waterLabel, parking, guidepost, shelter, waterfall, cave, border, cityLabel

        /// Ground a walker can be routed along.
        public var walkable: Bool { [.roadMain, .roadMinor, .street, .track, .path, .pathFaint].contains(self) }
    }

    /// Web Mercator scaled to 2^29, about 4 cm in Northern Ireland.
    public struct Point: Hashable, Sendable {
        public var x: Int32, y: Int32
        public init(x: Int32, y: Int32) { self.x = x; self.y = y }

        public init(_ c: Coordinate) {
            let s = sin(c.lat.rad)
            x = Int32(((c.lon + 180) / 360 * VectorMap.world).rounded())
            y = Int32(((0.5 - log((1 + s) / (1 - s)) / (4 * .pi)) * VectorMap.world).rounded())
        }

        public var coordinate: Coordinate {
            Coordinate(atan(sinh(.pi * (1 - 2 * Double(y) / VectorMap.world))).deg, Double(x) / VectorMap.world * 360 - 180)
        }
    }

    public struct Feature: Sendable {
        public let kind: Kind
        public let name: String
        public let parts: [[Point]]
    }

    public struct Cell: Hashable, Sendable {
        public let x: Int32, y: Int32
        public init(x: Int32, y: Int32) { self.x = x; self.y = y }
    }

    public static let bits = 29
    static let world = Double(1 << bits)

    public let zoom: Int
    private let data: Data
    private let index: [Cell: (Int, Int)]
    private let names: [String]
    private let lock = NSLock()
    private var cache: [Cell: [Feature]] = [:]
    private var order: [Cell] = []
    private let capacity = 24

    public enum LoadError: Error { case notMap }

    public init(url: URL) throws {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count > 16, data.prefix(4) == Data("NIV1".utf8) else { throw LoadError.notMap }
        func int(_ at: Int) -> Int32 {
            Int32(littleEndian: data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: Int32.self) })
        }
        zoom = Int(int(4))
        let count = Int(int(8)), strings = Int(int(12))
        guard count >= 0, 16 + count * 16 <= data.count, strings + 4 <= data.count else { throw LoadError.notMap }
        var idx: [Cell: (Int, Int)] = [:]
        idx.reserveCapacity(count)
        for i in 0..<count {
            let o = 16 + i * 16
            idx[Cell(x: int(o), y: int(o + 4))] = (Int(int(o + 8)), Int(int(o + 12)))
        }
        index = idx
        var reader = Reader(data: data, at: strings + 4, end: data.count)
        var list: [String] = []
        for _ in 0..<Int(int(strings)) {
            let n = reader.uint()
            list.append(String(decoding: data[reader.at..<min(reader.at + n, data.count)], as: UTF8.self))
            reader.at += n
        }
        names = list
        self.data = data
    }

    private struct Reader {
        let data: Data
        var at: Int
        let end: Int

        mutating func uint() -> Int {
            var r = 0, s = 0
            while at < end {
                let b = Int(data[at])
                at += 1
                r |= (b & 127) << s
                if b < 128 { break }
                s += 7
            }
            return r
        }

        mutating func int() -> Int {
            let v = uint()
            return v & 1 == 0 ? v >> 1 : -((v + 1) >> 1)
        }
    }

    public func features(in cell: Cell) -> [Feature] {
        lock.lock()
        if let hit = cache[cell] {
            lock.unlock()
            return hit
        }
        lock.unlock()
        guard let (offset, length) = index[cell] else { return [] }
        var r = Reader(data: data, at: offset, end: offset + length)
        let shift = Self.bits - zoom
        var out: [Feature] = []
        for _ in 0..<r.uint() {
            let kind = Kind(rawValue: UInt8(truncatingIfNeeded: r.uint())), name = r.uint()
            var parts: [[Point]] = []
            for _ in 0..<r.uint() {
                var x = Int(cell.x) << shift, y = Int(cell.y) << shift
                let n = r.uint()
                var p: [Point] = []
                p.reserveCapacity(n)
                for _ in 0..<n {
                    x += r.int()
                    y += r.int()
                    p.append(Point(x: Int32(truncatingIfNeeded: x), y: Int32(truncatingIfNeeded: y)))
                }
                parts.append(p)
            }
            if let kind { out.append(Feature(kind: kind, name: name < names.count ? names[name] : "", parts: parts)) }
        }
        lock.lock()
        if cache[cell] == nil {
            cache[cell] = out
            order.append(cell)
            if order.count > capacity { cache[order.removeFirst()] = nil }
        }
        lock.unlock()
        return out
    }

    /// Cells covering a box in 2^29 coordinates.
    public func cells(minX: Double, minY: Double, maxX: Double, maxY: Double) -> [Cell] {
        let s = Double(1 << (Self.bits - zoom))
        let x0 = Int32((minX / s).rounded(.down)), x1 = Int32((maxX / s).rounded(.down))
        let y0 = Int32((minY / s).rounded(.down)), y1 = Int32((maxY / s).rounded(.down))
        guard x0 <= x1, y0 <= y1 else { return [] }
        return (x0...x1).flatMap { x in (y0...y1).map { Cell(x: x, y: $0) } }.filter { index[$0] != nil }
    }
}
