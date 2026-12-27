import CairnCore
import Observation
import SwiftUI

/// Gets everything ready for a walk with no signal: draws the whole map ahead of time and fetches the latest forecasts.
@MainActor @Observable
final class OfflineDesk {
    enum Step: Equatable { case idle, map(Double), weather(Double) }

    private(set) var step = Step.idle
    /// What went wrong, in words. The parts that worked are kept.
    private(set) var problem: String?
    private(set) var bytes: Int64 = 0
    private(set) var mapReady = false
    private var job: Task<Void, Never>?

    var isWorking: Bool { step != .idle }

    func check(_ store: TileStore, night: Bool) async {
        let (ready, size) = await Task.detached { (store.isFinished(.topo, night: night), store.keptBytes) }.value
        mapReady = ready
        bytes = size
    }

    func start(_ c: Library.Contents, weather: WeatherDesk, night: Bool, scale: CGFloat) {
        guard !isWorking else { return }
        problem = nil
        step = .map(0)
        job = Task {
            // Weather goes out of date, so it comes last and is as fresh as possible.
            do {
                try await drawMap(c, night: night, scale: scale)
                step = .weather(0)
                let ok = await weather.refreshAll(c.atlas.peaks) { self.step = .weather($0) }
                if !ok, !Task.isCancelled { problem = "Some forecasts could not be fetched. Connect to the internet and try again. The map is not affected." }
            } catch is CancellationError {
            } catch {
                problem = "The map could not be saved. Check that the phone has free space. (\(error.localizedDescription))"
            }
            await check(c.tiles, night: night)
            step = .idle
        }
    }

    func stop() { job?.cancel() }

    func remove(_ store: TileStore, night: Bool) async {
        do { try await Task.detached { try store.removeKept() }.value } catch { problem = error.localizedDescription }
        await check(store, night: night)
    }

    private func drawMap(_ c: Library.Contents, night: Bool, scale: CGFloat) async throws {
        let store = c.tiles, areas = c.atlas.areas
        if store.isFinished(.topo, night: night) { return }
        let all = await Task.detached { TilePlan.tiles(for: areas) }.value
        try store.prepareFolder(.topo, night: night)
        // One core is left free so the app stays smooth.
        let hands = max(1, min(4, ProcessInfo.processInfo.activeProcessorCount - 1)), batch = 48
        for from in stride(from: 0, to: all.count, by: batch) {
            try Task.checkCancellation()
            let part = Array(all[from..<min(from + batch, all.count)])
            try await withThrowingTaskGroup(of: Void.self) { g in
                for h in 0..<hands {
                    g.addTask(priority: .utility) {
                        for i in stride(from: h, to: part.count, by: hands) {
                            try Task.checkCancellation()
                            try store.keep(part[i], look: .topo, night: night, scale: scale)
                        }
                    }
                }
                try await g.waitForAll()
            }
            step = .map(Double(from + part.count) / Double(all.count))
        }
        try store.finish(.topo, night: night)
    }
}