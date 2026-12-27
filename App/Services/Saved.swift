import CairnCore
import Foundation
import SwiftData

@Model
final class SavedRoute {
    @Attribute(.unique) var id: UUID
    var name: String
    var created: Date
    /// "Planned" or "Imported". Neither is a checked route, and the app says so.
    var origin: String
    var line: Data
    var stops: Data
    /// False when any part is only a straight line between points.
    var followsPaths: Bool

    init(name: String, origin: String, line: [Coordinate], stops: [Waypoint], followsPaths: Bool) {
        id = UUID()
        created = .now
        self.name = name
        self.origin = origin
        self.line = (try? JSONEncoder().encode(line)) ?? Data()
        self.stops = (try? JSONEncoder().encode(stops)) ?? Data()
        self.followsPaths = followsPaths
    }

    var coordinates: [Coordinate] { (try? JSONDecoder().decode([Coordinate].self, from: line)) ?? [] }
    var waypoints: [Waypoint] { (try? JSONDecoder().decode([Waypoint].self, from: stops)) ?? [] }
    var trail: Trail { Trail(id: "saved-\(id)", name: name, line: coordinates, waypoints: waypoints, origin: followsPaths ? .planned : .drawn) }
}

@Model
final class SavedHike {
    @Attribute(.unique) var id: UUID
    var name: String
    var started: Date
    var ended: Date
    var duration: Double
    var distance: Double
    var ascent: Double
    var descent: Double
    var highest: Double?
    @Attribute(.externalStorage) var track: Data

    init(name: String, recorder r: HikeRecorder, ended: Date) {
        id = UUID()
        self.name = name
        started = r.startedAt ?? ended
        self.ended = ended
        duration = r.elapsed(at: ended)
        distance = r.distance
        ascent = r.climb.up
        descent = r.climb.down
        highest = r.highest
        track = (try? JSONEncoder().encode(r.segments)) ?? Data()
    }

    var segments: [[HikeRecorder.Point]] { (try? JSONDecoder().decode([[HikeRecorder.Point]].self, from: track)) ?? [] }
    var gpx: GPXTrack { GPXTrack(name: name, segments: segments.map { $0.map { .init($0.coordinate, height: $0.height, time: $0.time) } }) }
}

@Model
final class Favourite {
    @Attribute(.unique) var peakID: String
    var added: Date

    init(peakID: String) {
        self.peakID = peakID
        added = .now
    }
}

/// Any line that can be shown or followed, wherever it came from.
struct Trail: Identifiable, Hashable {
    enum Origin: String {
        case mapped = "Mapped in OpenStreetMap"
        case planned = "Planned along mapped paths"
        case drawn = "Includes straight lines that are not paths"
        case recorded = "Recorded track"
    }

    let id: String
    var name: String
    var line: [Coordinate]
    var waypoints: [Waypoint] = []
    var origin: Origin

    var reversed: Trail { Trail(id: id + "-back", name: name, line: line.reversed(), waypoints: waypoints.reversed(), origin: origin) }
    var gpx: GPXTrack { GPXTrack(name: name, segments: [line.map { .init($0) }], waypoints: waypoints) }
}

extension GPXTrack {
    /// Writes a file that can be shared.
    func file() throws -> URL {
        let safe = String(name.map { $0.isLetter || $0.isNumber || $0 == " " || $0 == "-" ? $0 : "-" }).trimmingCharacters(in: .whitespaces)
        let u = URL.temporaryDirectory.appending(path: (safe.isEmpty ? "Route" : safe) + ".gpx")
        try GPX.write(self).write(to: u, atomically: true, encoding: .utf8)
        return u
    }
}
