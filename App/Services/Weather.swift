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
        // Warnings from the last few hours are still worth showing without a signal. Older ones are not.
        if let d = try? Data(contentsOf: Self.saved), let k = try? JSONDecoder().decode(Kept.self, from: d), Date.now.timeIntervalSince(k.time) < 3 * 3600 { warnings = .known(k.list, k.time) }
    }

    private struct Kept: Codable { let list: [WeatherWarning], time: Date }
    private static var saved: URL { folder.appending(path: "warnings.json") }

    private static func save<T: Encodable>(_ v: T, _ to: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(v).write(to: to, options: .atomic)
    }

    /// Fetches every summit's forecast for use without a signal. False when any of them failed.
    func refreshAll(_ peaks: [Peak], progress: (Double) -> Void) async -> Bool {
        await refreshWarnings()
        var ok = true
        for from in stride(from: 0, to: peaks.count, by: 40) {
            if Task.isCancelled { return false }
            let part = Array(peaks[from..<min(from + 40, peaks.count)])
            do {
                let (d, r) = try await URLSession.shared.data(from: MountainForecast.url(part.map { ($0.coordinate, $0.height) }))
                guard (r as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
                let list = try MountainForecast.list(json: d, fetched: .now)
                guard list.count == part.count else { throw URLError(.cannotParseResponse) }
                for (p, f) in zip(part, list) {
                    forecasts[p.id] = f
                    failed.remove(p.id)
                    Self.save(f, Self.folder.appending(path: p.id + ".json"))
                }
            } catch { ok = false }
            progress(Double(from + part.count) / Double(peaks.count))
        }
        return ok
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
            Self.save(f, file)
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
        Self.save(Kept(list: list, time: .now), Self.saved)
    }
}
