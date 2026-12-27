import CairnCore
import UIKit

/// Drawn map squares, kept on the phone so each one is only drawn once.
/// Squares seen while browsing go in the cache folder, which iOS may empty. The offline download is kept for good.
final class TileStore: @unchecked Sendable {
    /// Raise this when the drawing changes, so old pictures are not reused.
    private static let version = 1

    let composer: MapComposer
    private let kept: URL, passing: URL
    private let memory = NSCache<NSString, NSData>()

    init(composer: MapComposer) {
        self.composer = composer
        // A new terrain pack changes the picture too, so it gets its own folder.
        let stamp = "\(Self.version)-" + composer.terrain.grids.map { "\($0.name)\($0.byteCount)" }.joined(separator: "-")
        kept = URL.applicationSupportDirectory.appending(path: "Tiles/\(stamp)", directoryHint: .isDirectory)
        passing = URL.cachesDirectory.appending(path: "Tiles/\(stamp)", directoryHint: .isDirectory)
        memory.totalCostLimit = 48_000_000
        for home in [kept, passing] {
            let old = (try? FileManager.default.contentsOfDirectory(at: home.deletingLastPathComponent(), includingPropertiesForKeys: nil)) ?? []
            for f in old where f.lastPathComponent != stamp { try? FileManager.default.removeItem(at: f) }
        }
    }

    static func set(_ look: MapLook, night: Bool) -> String { "\(look)-\(night ? "night" : "day")" }

    func picture(_ t: TileKey, look: MapLook, night: Bool, scale: CGFloat) -> Data? {
        let set = Self.set(look, night: night), name = "\(set)/\(t.z)-\(t.x)-\(t.y).jpg", key = name as NSString
        if let d = memory.object(forKey: key) { return d as Data }
        if let d = (try? Data(contentsOf: kept.appending(path: name))) ?? (try? Data(contentsOf: passing.appending(path: name))) {
            memory.setObject(d as NSData, forKey: key, cost: d.count)
            return d
        }
        guard let d = draw(t, look, night, scale) else { return nil }
        memory.setObject(d as NSData, forKey: key, cost: d.count)
        let to = passing.appending(path: name)
        try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? d.write(to: to, options: .atomic)
        return d
    }

    private func draw(_ t: TileKey, _ look: MapLook, _ night: Bool, _ scale: CGFloat) -> Data? {
        autoreleasepool { TilePainter.image(composer.scene(z: t.z, x: t.x, y: t.y, look: look, night: night), scale: scale).jpegData(compressionQuality: 0.85) }
    }

    // MARK: Offline download

    /// Draws one square and keeps it. Skips squares already kept, so a stopped download carries on where it left off.
    func keep(_ t: TileKey, look: MapLook, night: Bool, scale: CGFloat) throws {
        let name = "\(Self.set(look, night: night))/\(t.z)-\(t.x)-\(t.y).jpg", to = kept.appending(path: name)
        if FileManager.default.fileExists(atPath: to.path) { return }
        guard let d = (try? Data(contentsOf: passing.appending(path: name))) ?? draw(t, look, night, scale) else { throw CocoaError(.fileWriteUnknown) }
        try d.write(to: to, options: .atomic)
    }

    func prepareFolder(_ look: MapLook, night: Bool) throws {
        try FileManager.default.createDirectory(at: kept.appending(path: Self.set(look, night: night)), withIntermediateDirectories: true)
        // It can be drawn again at any time, so it should not fill up iCloud backups.
        var home = kept, v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? home.setResourceValues(v)
    }

    func finish(_ look: MapLook, night: Bool) throws { try Data().write(to: kept.appending(path: Self.set(look, night: night) + ".done")) }
    func isFinished(_ look: MapLook, night: Bool) -> Bool { FileManager.default.fileExists(atPath: kept.appending(path: Self.set(look, night: night) + ".done").path) }
    func removeKept() throws { if FileManager.default.fileExists(atPath: kept.path) { try FileManager.default.removeItem(at: kept) } }

    var keptBytes: Int64 {
        guard let all = FileManager.default.enumerator(at: kept, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
        return all.reduce(0) { n, f in n + Int64(((f as? URL).flatMap { try? $0.resourceValues(forKeys: [.fileSizeKey]) })?.fileSize ?? 0) }
    }
}