import Foundation

/// One height grid (.nit file), memory-mapped so even large grids use almost no memory.
public final class TerrainGrid: @unchecked Sendable {
    public let name: String
    public let cols: Int, rows: Int
    public let originE: Double, originN: Double, cell: Double
    private let data: Data

    public enum LoadError: Error, Equatable { case notTerrain, truncated }

    public init(url: URL) throws {
        name = url.deletingPathExtension().lastPathComponent
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        self.data = data
        guard data.count > 24, data.prefix(4) == Data("NIT1".utf8) else { throw LoadError.notTerrain }
        func int(_ at: Int) -> Int {
            Int(Int32(littleEndian: data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: Int32.self) }))
        }
        cols = int(4); rows = int(8)
        originE = Double(int(12)); originN = Double(int(16)); cell = Double(int(20))
        guard cols > 1, rows > 1, cols < 100_000, rows < 100_000, cell > 0 else { throw LoadError.notTerrain }
        guard data.count == 24 + cols * rows * 2 else { throw LoadError.truncated }
    }

    public var byteCount: Int { data.count }

    /// South-west and north-east corners in Irish Grid metres.
    public var bounds: (sw: IrishGrid, ne: IrishGrid) {
        (IrishGrid(easting: originE, northing: originN),
         IrishGrid(easting: originE + Double(cols - 1) * cell, northing: originN + Double(rows - 1) * cell))
    }

    /// Height in metres, blended from the four surrounding measurements. Nil where there is no data.
    public func height(_ g: IrishGrid) -> Double? {
        let x = (g.easting - originE) / cell, y = (g.northing - originN) / cell
        guard x >= 0, y >= 0, x < Double(cols - 1), y < Double(rows - 1) else { return nil }
        let i = Int(x), j = Int(y), fx = x - Double(i), fy = y - Double(j)
        let base = 24 + (j * cols + i) * 2
        return data.withUnsafeBytes { p -> Double? in
            func v(_ o: Int) -> Int16 { Int16(littleEndian: p.loadUnaligned(fromByteOffset: base + o, as: Int16.self)) }
            let a = v(0), b = v(2), c = v(cols * 2), d = v(cols * 2 + 2)
            if a == .min || b == .min || c == .min || d == .min { return nil }
            let lo = Double(a) * (1 - fx) + Double(b) * fx, hi = Double(c) * (1 - fx) + Double(d) * fx
            return (lo * (1 - fy) + hi * fy) / 10
        }
    }
}

/// All installed grids, finest first.
public struct TerrainModel: Sendable {
    public private(set) var grids: [TerrainGrid]

    public init(_ grids: [TerrainGrid]) { self.grids = grids.sorted { $0.cell < $1.cell } }

    public func height(_ g: IrishGrid) -> Double? {
        for t in grids { if let h = t.height(g) { return h } }
        return nil
    }

    public func height(_ c: Coordinate) -> Double? { height(IrishGrid(c)) }

    /// Spacing in metres of the measurements used here, so the app can say how much detail to expect.
    public func resolution(_ c: Coordinate) -> Double? {
        let g = IrishGrid(c)
        return grids.first { $0.height(g) != nil }?.cell
    }
}
