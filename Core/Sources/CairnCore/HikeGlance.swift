import Foundation
#if os(iOS)
import ActivityKit

/// Names the Lock Screen card, so the app and the card agree on what is sent between them.
public struct HikeCard: ActivityAttributes {
    public typealias ContentState = HikeGlance
    public init() {}
}
#endif

/// The summit an arrow should point to, and why that one.
public struct SummitGoal: Sendable, Equatable {
    public enum Reason: String, Codable, Sendable { case chosen = "Heading for", next = "Next summit", nearest = "Nearest summit" }

    public let name: String, coordinate: Coordinate, reason: Reason

    public init(name: String, coordinate: Coordinate, reason: Reason) {
        self.name = name
        self.coordinate = coordinate
        self.reason = reason
    }

    /// Hills on a route, in walking order.
    public static func summits(on line: RouteLine, from peaks: [Peak]) -> [(peak: Peak, along: Double)] {
        peaks.compactMap { p in
            guard p.kind == .hill, let at = line.locate(p.coordinate), at.offset < 100 else { return nil }
            return (p, at.along)
        }.sorted { $0.along < $1.along }
    }

    /// The first summit not yet passed. Nil once they are all behind you.
    public static func next(_ list: [(peak: Peak, along: Double)], after along: Double) -> SummitGoal? {
        list.first { $0.along > along - 40 }.map { SummitGoal(name: $0.peak.name, coordinate: $0.peak.coordinate, reason: .next) }
    }
}

/// A hike at a glance, already in words, for the Lock Screen.
public struct HikeGlance: Codable, Hashable, Sendable {
    public struct Summit: Codable, Hashable, Sendable {
        public var name: String, label: String
        /// Nil when the position is too poor to say.
        public var away: String?
        /// True bearing. Nil at the summit or without a good position.
        public var bearing: Double?
        /// Turn from the way the phone points, negative for left. Nil unless the compass is fresh and trustworthy.
        public var turn: Double?
        public var arrived: Bool
    }

    /// Set while the clock runs, so the card can count by itself.
    public var runningSince: Date?
    public var time: String, distance: String, climb: String, height: String
    public var summit: Summit?
    public var warning: String?

    /// - compassAge: seconds since the compass last reported. An old heading must never aim an arrow.
    public init(recorder r: HikeRecorder, fix: Fix?, compass: CompassReading?, compassAge: Double, goal: SummitGoal?, height: Double?, warning: String?, measure m: Measure, now: Date) {
        let walked = r.elapsed(at: now), moving = r.phase == .recording
        // Rounded, so the start does not appear to change by a hair at every update.
        runningSince = moving ? Date(timeIntervalSince1970: (now.timeIntervalSince1970 - walked).rounded()) : nil
        time = moving ? "" : Measure.clock(walked)
        distance = m.distance(r.distance)
        climb = m.height(r.climb.up)
        self.height = height.map(m.height) ?? "--"
        let q = FixQuality(fix, now: now)
        self.warning = warning ?? (moving && !q.isUsable ? q.rawValue : nil)
        if let g = goal {
            var s = Summit(name: g.name, label: g.reason.rawValue, away: nil, bearing: nil, turn: nil, arrived: false)
            if moving, q.isUsable, let f = fix {
                let sure = (compass?.accuracy).map { $0 >= 0 && $0 <= 25 } ?? false
                let d = DirectBearing(from: f.coordinate, to: g.coordinate, heading: compassAge <= 10 && sure ? compass : nil)
                s.arrived = d.distance <= max(25, f.accuracy * 1.5)
                s.away = m.distance(d.distance)
                if !s.arrived {
                    s.bearing = d.trueBearing.rounded()
                    s.turn = d.turn?.rounded()
                }
            }
            summit = s
        }
    }
}