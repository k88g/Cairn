import CairnCore
import Foundation
import Network
import Observation

/// Forecasts and warnings, kept on the phone with the time they were fetched.
@MainActor @Observable
final class WeatherDesk {
    enum Warnings: Equatable { case unknown, known([WeatherWarning], Date) }

    private(set) var forecasts: [String: MountainForecast] = [:]
    private(set) var failed: Set<String> = []
    private(set) var loading: Set<String> = []
    private(set) var warnings = Warnings.unknown
    private(set) var isOnline = true

    private let monitor = NWPathMonitor()
    private static var folder: URL { URL.applicationSupportDirectory.appending(path: "Weather", directoryHint: .isDirectory) }

    init() {
        monitor.pathUpdateHandler = { [weak self] p in
            let on = p.status == .satisfied
            Task { @MainActor in self?.isOnline = on }
        }
        monitor.start(queue: .global(qos: .utility))
    }

    /// Shows any saved forecast at once, then fetches a new one if it is more than half an hour old.
    func refresh(_ peak: Peak, force: Bool = false) async {
        let file = Self.folder.appending(path: peak.id + ".json")
        if forecasts[peak.id] == nil, let d = try? Data(contentsOf: file) { forecasts[peak.id] = try? JSONDecoder().decode(MountainForecast.self, from: d) }
        if !force, let f = forecasts[peak.id], Date.now.timeIntervalSince(f.fetched) < 1800 { return }
        guard !loading.contains(peak.id) else { return }
        loading.insert(peak.id)
        defer { loading.remove(peak.id) }
        do {
            let (d, r) = try await URLSession.shared.data(from: MountainForecast.url(peak.coordinate, elevation: peak.height))
            guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let f = try MountainForecast(json: d, fetched: .now)
            forecasts[peak.id] = f
            failed.remove(peak.id)
            try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            try? JSONEncoder().encode(f).write(to: file, options: .atomic)
        } catch {
            failed.insert(peak.id)
        }
    }

    func refreshWarnings() async {
        if case let .known(_, t) = warnings, Date.now.timeIntervalSince(t) < 900 { return }
        guard let (d, r) = try? await URLSession.shared.data(from: WeatherWarning.feed), (r as? HTTPURLResponse)?.statusCode == 200,
              let list = WeatherWarning.read(d) else {
            if case let .known(_, t) = warnings, Date.now.timeIntervalSince(t) > 3 * 3600 { warnings = .unknown }
            return
        }
        warnings = .known(list, .now)
    }
}
