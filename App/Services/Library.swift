import CairnCore
import Foundation
import Observation

/// The mountain database, terrain and offline map. Loaded once, from files that ship inside the app.
@MainActor @Observable
final class Library {
    struct Contents: Sendable {
        let atlas: Atlas
        let terrain: TerrainModel
        let tiles: TileStore
        let planner: PathPlanner
        let photos: [String: [Photo]]
    }

    struct Photo: Codable, Hashable, Sendable, Identifiable {
        let file: String, title: String, author: String, licence: String, licenceUrl: String?, page: String
        var id: String { file }
        var url: URL? { Library.bundled(file) }
    }

    enum State {
        case loading, ready(Contents), failed(String)
    }

    private(set) var state = State.loading

    var contents: Contents? {
        if case let .ready(c) = state { return c }
        return nil
    }

    func load() async {
        do {
            state = .ready(try await Self.read())
        } catch {
            state = .failed("The map data could not be opened. Reinstall the app. (\(error.localizedDescription))")
        }
    }

    /// MapData is copied into the app as a whole folder.
    nonisolated static func bundled(_ name: String) -> URL? { Bundle.main.url(forResource: name, withExtension: nil, subdirectory: "MapData") }

    nonisolated private static func read() async throws -> Contents {
        @Sendable func file(_ name: String) throws -> URL {
            guard let u = bundled(name) else { throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: name]) }
            return u
        }
        // The slow parts do not depend on each other, so they are read at the same time.
        async let atlas = Atlas(atlas: Data(contentsOf: file("atlas.json")), routes: Data(contentsOf: file("routes.json")), areas: Data(contentsOf: file("areas.json")))
        async let detail = VectorMap(url: file("map12.niv"))
        async let overview = VectorMap(url: file("map8.niv"))
        var grids = try [TerrainGrid(url: file("ni50.nit")), TerrainGrid(url: file("mourne10.nit"))]
        // A damaged extra pack is skipped. The built-in terrain must always work.
        grids += TerrainPacks.imported().compactMap { try? TerrainGrid(url: $0) }
        let terrain = TerrainModel(grids)
        let photos = (try? JSONDecoder().decode([String: [Photo]].self, from: Data(contentsOf: file("photos.json")))) ?? [:]
        let paths = try await detail
        return Contents(atlas: try await atlas, terrain: terrain, tiles: TileStore(composer: MapComposer(detail: paths, overview: try await overview, terrain: terrain)),
                        planner: PathPlanner(map: paths), photos: photos)
    }
}

/// Extra 10 m terrain, made with tools/build_terrain.py and added through the Files app.
enum TerrainPacks {
    static var folder: URL { URL.applicationSupportDirectory.appending(path: "Terrain", directoryHint: .isDirectory) }

    static func imported() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "nit" }
    }

    /// Checks the pack opens before it is kept.
    static func add(_ url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        _ = try TerrainGrid(url: url)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let to = folder.appending(path: url.lastPathComponent)
        if FileManager.default.fileExists(atPath: to.path) { try FileManager.default.removeItem(at: to) }
        try FileManager.default.copyItem(at: url, to: to)
    }

    static func remove(_ url: URL) throws { try FileManager.default.removeItem(at: url) }
}
