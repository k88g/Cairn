import Foundation

/// One position report from the phone, or from a recorded track.
public struct Fix: Codable, Sendable, Hashable {
    public var coordinate: Coordinate
    public var time: Date
    /// Radius in metres the true position is probably within. Negative means the fix is not valid.
    public var accuracy: Double
    public var altitude: Double?
    public var altitudeAccuracy: Double?
    /// Metres a second. Nil when the phone does not know.
    public var speed: Double?

    public init(_ coordinate: Coordinate, time: Date, accuracy: Double, altitude: Double? = nil, altitudeAccuracy: Double? = nil, speed: Double? = nil) {
        self.coordinate = coordinate
        self.time = time
        self.accuracy = accuracy
        self.altitude = altitude
        self.altitudeAccuracy = altitudeAccuracy
        self.speed = speed
    }
}

public enum FixQuality: String, Sendable {
    case none = "No position", stale = "Position is old", poor = "Weak GPS", fair = "Fair GPS", good = "Good GPS"

    public init(_ fix: Fix?, now: Date) {
        guard let fix, fix.accuracy >= 0 else { self = .none; return }
        if now.timeIntervalSince(fix.time) > 20 { self = .stale } else if fix.accuracy > 50 { self = .poor } else if fix.accuracy > 15 { self = .fair } else { self = .good }
    }

    /// Good enough to tell someone which way to go.
    public var isUsable: Bool { self == .good || self == .fair }
}

public struct Waypoint: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var coordinate: Coordinate

    public init(id: String = UUID().uuidString, name: String, coordinate: Coordinate) {
        self.id = id
        self.name = name
        self.coordinate = coordinate
    }
}

/// Follows a route from live positions. Only ever fed real fixes.
public struct RouteFollower: Sendable {
    public enum Status: Equatable, Sendable {
        case waiting
        /// Never been near the line yet.
        case approaching(metres: Double)
        case onRoute
        /// Probably off, but GPS error could explain it.
        case checking(metres: Double)
        case offRoute(metres: Double)
        case uncertain(accuracy: Double)
        case finished
    }

    public struct State: Sendable {
        public var status: Status = .waiting
        public var along = 0.0
        public var remaining = 0.0
        public var ascentRemaining: Double?
        /// Nearest point of the route, to walk back to.
        public var nearest: Coordinate?
        public var next: (waypoint: Waypoint, distance: Double)?
    }

    public let line: RouteLine
    public let profile: ElevationProfile?
    public private(set) var state = State()
    private let stops: [(waypoint: Waypoint, along: Double)]
    private let limit: Double
    private var joined = false
    private var strikes = 0
    private var furthest = 0.0

    /// - limit: metres from the line before a warning, on top of the GPS error.
    public init(line: RouteLine, profile: ElevationProfile?, waypoints: [Waypoint] = [], limit: Double = 40) {
        self.line = line
        self.profile = profile
        self.limit = limit
        var from = 0.0
        stops = waypoints.compactMap { w in
            guard let p = line.locate(w.coordinate, near: from), p.offset < 150 else { return nil }
            from = p.along
            return (w, p.along)
        }.sorted { $0.along < $1.along }
        state.remaining = line.length
        state.ascentRemaining = profile?.ascent
    }

    public mutating func update(_ fix: Fix) {
        guard fix.accuracy >= 0, let at = line.locate(fix.coordinate, near: state.along) else { return }
        if fix.accuracy > 50 {
            state.status = .uncertain(accuracy: fix.accuracy)
            return
        }
        state.nearest = at.point
        let allowed = limit + fix.accuracy
        if at.offset <= allowed {
            strikes = 0
            joined = true
            state.along = at.along
            furthest = max(furthest, at.along)
            state.remaining = max(0, line.length - at.along)
            state.ascentRemaining = profile?.ascentRemaining(from: at.along)
            state.next = stops.first { $0.along > at.along + 15 }.map { ($0.waypoint, $0.along - at.along) }
            // A circular walk starts where it ends, so finishing also needs most of the route behind you.
            state.status = state.remaining < 30 && furthest > line.length * 0.8 ? .finished : .onRoute
        } else if !joined {
            state.status = .approaching(metres: at.offset)
        } else {
            strikes += 1
            state.status = strikes >= 3 || at.offset > allowed * 3 ? .offRoute(metres: at.offset) : .checking(metres: at.offset)
        }
    }
}

/// Straight-line guidance to a place. This is a bearing, never a promise that the ground between is walkable.
public struct DirectBearing: Sendable, Equatable {
    public let distance: Double
    public let trueBearing: Double
    /// Bearing for a magnetic compass, when the phone knows the local difference.
    public let magneticBearing: Double?
    /// Turn needed from the current heading, negative for left.
    public let turn: Double?

    public init(from: Coordinate, to: Coordinate, heading: CompassReading?) {
        distance = Geo.distance(from, to)
        trueBearing = Geo.bearing(from, to)
        magneticBearing = heading?.declination.map { [trueBearing] in Angle360.wrap(trueBearing - $0) }
        turn = heading?.trueHeading.map { [trueBearing] in Angle360.turn(from: $0, to: trueBearing) }
    }

    /// Below this distance GPS error makes the arrow meaningless.
    public func isMeaningful(accuracy: Double) -> Bool { distance > max(15, accuracy * 1.5) }
}

public struct CompassReading: Sendable, Equatable {
    public var magneticHeading: Double
    /// Nil until the phone has a position, because true north depends on where you are.
    public var trueHeading: Double?
    /// Largest likely error in degrees. Negative means the reading cannot be trusted.
    public var accuracy: Double

    public init(magneticHeading: Double, trueHeading: Double?, accuracy: Double) {
        self.magneticHeading = magneticHeading
        self.trueHeading = trueHeading
        self.accuracy = accuracy
    }

    /// Degrees that magnetic north lies east of true north here.
    public var declination: Double? { trueHeading.map { Angle360.turn(from: magneticHeading, to: $0) } }

    public enum Quality: String, Sendable {
        case unreliable = "Compass disturbed", poor = "Compass needs calibrating", fair = "Compass fair", good = "Compass good"
    }

    public var quality: Quality { accuracy < 0 ? .unreliable : accuracy > 25 ? .poor : accuracy > 12 ? .fair : .good }
}

/// Steadies the needle without lagging behind a real turn.
public struct HeadingFilter: Sendable {
    public private(set) var value: Double?
    public init() {}

    @discardableResult
    public mutating func add(_ heading: Double) -> Double {
        guard let v = value else { value = Angle360.wrap(heading); return value! }
        let d = Angle360.turn(from: v, to: heading)
        value = Angle360.wrap(v + d * min(1, 0.15 + abs(d) / 40))
        return value!
    }
}
