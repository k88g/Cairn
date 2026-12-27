import CairnCore
import Observation
import SwiftUI
import UserNotifications

/// The walk in progress: recording, route following and warnings.
@MainActor @Observable
final class HikeSession {
    enum Target: Equatable {
        case none
        case route(Trail)
        /// Straight-line bearing only. Never drawn or described as a route.
        case place(name: String, Coordinate)
    }

    private(set) var recorder = HikeRecorder()
    private(set) var target = Target.none
    private(set) var follower: RouteFollower?
    private(set) var battery: Float = 1
    private(set) var isCharging = false
    /// A hike found on the phone that was still going when the app closed.
    private(set) var unfinished: HikeRecorder?

    private let locator: Locator
    private var terrain: TerrainModel?
    private var hills: [Peak] = []
    private var routeSummits: [(peak: Peak, along: Double)] = []
    private let card = LiveCard()
    private var ticker: Task<Void, Never>?
    private var lastSave = Date.distantPast
    private var wasOff = false
    private var warnedBattery = false

    var isActive: Bool { recorder.phase == .recording || recorder.phase == .paused }
    var isNavigating: Bool { target != .none }
    var lowBattery: Bool { battery >= 0 && battery <= 0.2 && !isCharging }

    private static var file: URL { URL.applicationSupportDirectory.appending(path: "hike.json") }

    init(locator: Locator) {
        self.locator = locator
        locator.onFix = { [weak self] in self?.take($0) }
        locator.onHeading = { [weak self] in self?.refreshCard() }
        UIDevice.current.isBatteryMonitoringEnabled = true
        readBattery()
        if let d = try? Data(contentsOf: Self.file), let r = try? JSONDecoder().decode(HikeRecorder.self, from: d), !r.points.isEmpty { unfinished = r }
    }

    func use(_ c: Library.Contents) {
        terrain = c.terrain
        hills = c.atlas.peaks.filter { $0.kind == .hill }
    }

    // MARK: Lock Screen card

    /// The place being headed for, or the next summit on the route, or the nearest one.
    private var goal: SummitGoal? {
        if case let .place(name, c) = target { return SummitGoal(name: name, coordinate: c, reason: .chosen) }
        if let s = follower?.state, let next = SummitGoal.next(routeSummits, after: s.along) { return next }
        guard let f = locator.fix else { return nil }
        return hills.min { Geo.distance($0.coordinate, f.coordinate) < Geo.distance($1.coordinate, f.coordinate) }
            .map { SummitGoal(name: $0.name, coordinate: $0.coordinate, reason: .nearest) }
    }

    private func refreshCard(now: Bool = false) {
        let t = Date.now
        guard isActive, now || card.isReady(at: t) else { return }
        let m = Measure(UnitSystem(rawValue: UserDefaults.standard.string(forKey: "units") ?? "") ?? .metric)
        var warning: String?
        if case let .offRoute(d) = follower?.state.status { warning = "Off route by \(m.distance(d))" } else if lowBattery { warning = "Battery at \(Int(battery * 100))%" }
        var c = locator.compass
        if let h = locator.steadyTrue { c?.trueHeading = h }
        card.show(HikeGlance(recorder: recorder, fix: locator.fix, compass: c, compassAge: t.timeIntervalSince(locator.compassTime), goal: goal,
                             height: locator.fix.flatMap { terrain?.height($0.coordinate) }, warning: warning, measure: m, now: t), at: t)
    }

    /// Standing still gives no new positions, so the card is also refreshed on a clock.
    private func keepCardFresh() {
        refreshCard(now: true)
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(15))
                if Task.isCancelled { return }
                self?.refreshCard()
            }
        }
    }

    // MARK: Navigation

    func follow(_ trail: Trail) {
        let line = RouteLine(trail.line)
        guard line.points.count > 1 else { return }
        target = .route(trail)
        follower = RouteFollower(line: line, profile: terrain.flatMap { ElevationProfile(line, terrain: $0) }, waypoints: trail.waypoints)
        routeSummits = SummitGoal.summits(on: line, from: hills)
        wasOff = false
        if let f = locator.fix { follower?.update(f) }
        locator.start()
        refreshCard(now: true)
    }

    func head(to name: String, _ c: Coordinate) {
        target = .place(name: name, c)
        follower = nil
        locator.start()
        refreshCard(now: true)
    }

    func stopNavigating() {
        target = .none
        follower = nil
        refreshCard(now: true)
    }

    // MARK: Recording

    func start() {
        guard !isActive else { return }
        recorder = HikeRecorder()
        recorder.start(at: .now)
        locator.setRecording(true)
        warnedBattery = false
        // Warnings need to reach a phone in a pocket.
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        save(force: true)
        keepCardFresh()
    }

    func pause() {
        recorder.pause(at: .now)
        locator.setRecording(false)
        save(force: true)
        ticker?.cancel()
        refreshCard(now: true)
    }

    func resume() {
        recorder.resume(at: .now)
        locator.setRecording(true)
        save(force: true)
        keepCardFresh()
    }

    /// Ends the hike and hands back the finished record to be stored.
    func finish() -> HikeRecorder {
        recorder.finish(at: .now)
        locator.setRecording(false)
        let done = recorder
        recorder = HikeRecorder()
        stopNavigating()
        ticker?.cancel()
        card.end()
        return done
    }

    /// Called once the finished hike is safely stored, never before.
    func clearFile() { try? FileManager.default.removeItem(at: Self.file) }

    func continueUnfinished() {
        guard var r = unfinished else { return }
        // Time while the app was closed is not walking time that was measured, so it counts as a pause.
        r.pause(at: r.points.last?.time ?? .now)
        recorder = r
        unfinished = nil
        resume()
    }

    func takeUnfinished() -> HikeRecorder? {
        guard var r = unfinished else { return nil }
        r.finish(at: r.points.last?.time ?? .now)
        unfinished = nil
        return r
    }

    // MARK: Positions

    private func take(_ fix: Fix) {
        if recorder.phase == .recording {
            recorder.add(fix, height: terrain?.height(fix.coordinate))
            save(force: false)
        }
        if follower != nil {
            follower?.update(fix)
            if case let .offRoute(m) = follower?.state.status {
                if !wasOff { warn("Off route", "You are about \(Int(m)) m from the route.") }
                wasOff = true
            } else if follower?.state.status == .onRoute { wasOff = false }
        }
        readBattery()
        refreshCard()
        if isActive, lowBattery, !warnedBattery {
            warnedBattery = true
            warn("Battery at \(Int(battery * 100))%", "Recording uses power. Keep some charge for an emergency call.")
        }
    }

    private func readBattery() {
        let d = UIDevice.current
        if battery != d.batteryLevel { battery = d.batteryLevel }
        let c = d.batteryState == .charging || d.batteryState == .full
        if isCharging != c { isCharging = c }
    }

    private func warn(_ title: String, _ text: String) {
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        guard UIApplication.shared.applicationState != .active else { return }
        let n = UNMutableNotificationContent()
        n.title = title
        n.body = text
        n.sound = .default
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: title, content: n, trigger: nil))
    }

    private func save(force: Bool) {
        guard force || Date.now.timeIntervalSince(lastSave) > 20 else { return }
        lastSave = .now
        let r = recorder, to = Self.file
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? JSONEncoder().encode(r).write(to: to, options: .atomic)
        }
    }
}
