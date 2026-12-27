import Foundation

/// Records a hike from live positions. Codable, so the app can save it as it goes and pick it up after a crash or flat battery.
public struct HikeRecorder: Codable, Sendable {
    public enum Phase: String, Codable, Sendable { case idle, recording, paused, finished }

    public struct Point: Codable, Sendable, Hashable {
        public var coordinate: Coordinate
        public var time: Date
        public var accuracy: Double
        public var height: Double?
        /// True for the first point after a pause. The gap before it is not counted.
        public var startsSegment: Bool
    }

    public private(set) var phase: Phase = .idle
    public private(set) var points: [Point] = []
    public private(set) var distance = 0.0
    public private(set) var climb = ClimbCounter(gate: 5)
    public private(set) var highest: Double?
    public private(set) var speed: Double?
    /// Positions thrown away for being too vague. Shown to the walker, not hidden.
    public private(set) var rejected = 0
    public private(set) var startedAt: Date?
    public private(set) var endedAt: Date?
    private var banked: TimeInterval = 0
    private var resumedAt: Date?
    private var newSegment = true

    public init() {}

    public mutating func start(at now: Date) {
        guard phase == .idle else { return }
        phase = .recording
        startedAt = now
        resumedAt = now
    }

    public mutating func pause(at now: Date) {
        guard phase == .recording else { return }
        bank(now)
        phase = .paused
        speed = nil
    }

    public mutating func resume(at now: Date) {
        guard phase == .paused else { return }
        phase = .recording
        resumedAt = now
        newSegment = true
        climb.rebase()
    }

    public mutating func finish(at now: Date) {
        guard phase == .recording || phase == .paused else { return }
        bank(now)
        phase = .finished
        endedAt = now
        speed = nil
    }

    private mutating func bank(_ now: Date) {
        if let r = resumedAt { banked += max(0, now.timeIntervalSince(r)) }
        resumedAt = nil
    }

    /// Walking time without pauses.
    public func elapsed(at now: Date) -> TimeInterval {
        banked + (resumedAt.map { max(0, now.timeIntervalSince($0)) } ?? 0)
    }

    public func averageSpeed(at now: Date) -> Double? {
        let t = elapsed(at: now)
        return t > 30 ? distance / t : nil
    }

    /// - height: ground height from terrain data. GPS altitude is only used when there is none.
    public mutating func add(_ fix: Fix, height: Double?) {
        guard phase == .recording else { return }
        guard fix.accuracy >= 0, fix.accuracy <= 30, fix.coordinate.isValid else { rejected += 1; return }
        if let r = resumedAt, fix.time < r.addingTimeInterval(-2) { return }
        let gps = (fix.altitudeAccuracy ?? -1) > 0 && fix.altitudeAccuracy! <= 15 ? fix.altitude : nil
        let h = height ?? gps
        speed = fix.speed.flatMap { $0 >= 0 ? $0 : nil }
        if let last = points.last, !newSegment {
            let dt = fix.time.timeIntervalSince(last.time)
            guard dt > 0 else { return }
            let d = Geo.distance(last.coordinate, fix.coordinate)
            // Standing still, GPS wanders. Only count a move once it is bigger than the likely error.
            guard d >= max(5, min(fix.accuracy, 20) * 0.7) else { return }
            // Nobody walks at 12 m/s. Such a jump is a bad fix.
            guard d / dt < 12 else { rejected += 1; return }
            distance += d
        }
        if let h {
            climb.add(h)
            highest = max(highest ?? h, h)
        }
        points.append(Point(coordinate: fix.coordinate, time: fix.time, accuracy: fix.accuracy, height: h, startsSegment: newSegment))
        newSegment = false
    }

    /// The track split at pauses.
    public var segments: [[Point]] {
        var out: [[Point]] = []
        for p in points {
            if p.startsSegment || out.isEmpty { out.append([p]) } else { out[out.count - 1].append(p) }
        }
        return out
    }
}
