import CairnCore
import SwiftUI

/// The panel over the map while following a route or heading for a place. Opens up to show the full compass.
struct NavPanel: View {
    let contents: Library.Contents
    @Environment(Locator.self) private var locator
    @Environment(HikeSession.self) private var session
    @Environment(Prefs.self) private var prefs
    @State private var open = false
    @State private var showHelp = false

    var body: some View {
        VStack(alignment: .leading, spacing: Gap.medium) {
            Button { withAnimation(open ? .leave : .arrive) { open.toggle() } } label: {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title).font(.headline).foregroundStyle(Color.ink).lineLimit(1)
                        Text(status.text).font(.subheadline.weight(.medium)).foregroundStyle(status.color)
                    }
                    Spacer()
                    Image(systemName: open ? "chevron.down" : "chevron.up").foregroundStyle(Color.quiet).frame(width: 32, height: 32)
                }
                .contentShape(Rectangle())
            }
            .accessibilityHint(open ? "Shows less" : "Shows the compass and more")

            if open {
                ScrollView {
                    VStack(alignment: .leading, spacing: Gap.base) {
                        CompassDial(heading: heading, bearing: shownBearing, size: 230).frame(maxWidth: .infinity)
                        Text(prefs.magneticNorth ? "Degrees from magnetic north" : "Degrees from true north").font(.footnote).foregroundStyle(Color.quiet).frame(maxWidth: .infinity)
                        turnHint
                        figures
                        more
                        SensorNotices()
                    }
                }
                .frame(maxHeight: 460)
                .scrollBounceBehavior(.basedOnSize)
            } else {
                HStack(spacing: Gap.base) {
                    CompassDial(heading: heading, bearing: shownBearing, size: 92)
                    figures
                }
            }
            if session.recorder.phase != .idle { RecordingStrip() }
            HStack(spacing: Gap.small) {
                Button("Emergency", systemImage: "cross.case") { showHelp = true }.buttonStyle(QuietButton())
                if session.isNavigating { Button("Stop") { session.stopNavigating() }.buttonStyle(QuietButton()) }
            }
        }
        .padding(Gap.base)
        .background(Color.paper, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.hairline))
        .sheet(isPresented: $showHelp) { EmergencyScreen(contents: contents) }
    }

    // MARK: Values

    private var title: String {
        switch session.target {
        case .none: "Recording"
        case let .route(t): t.name
        case let .place(n, _): n
        }
    }

    private var heading: Double? { prefs.magneticNorth ? locator.steadyMagnetic : locator.steadyTrue }

    /// Where the arrow points: the place itself, or for a route the line a little ahead, or back to it when off route.
    private var aim: Coordinate? {
        switch session.target {
        case .none: return nil
        case let .place(_, c): return c
        case .route:
            guard let f = session.follower else { return nil }
            switch f.state.status {
            case .onRoute, .finished: return f.line.coordinate(at: f.state.along + 60)
            default: return f.state.nearest
            }
        }
    }

    private var direct: DirectBearing? {
        guard let f = locator.fix, let a = aim else { return nil }
        let d = DirectBearing(from: f.coordinate, to: a, heading: locator.compass)
        return d.isMeaningful(accuracy: f.accuracy) ? d : nil
    }

    private var shownBearing: Double? { prefs.magneticNorth ? direct?.magneticBearing : direct?.trueBearing }

    private var status: (text: String, color: Color) {
        let q = FixQuality(locator.fix, now: .now)
        if !q.isUsable { return (q.rawValue, .caution) }
        switch session.target {
        case .none: return ("Map only, no destination", .quiet)
        case .place: return ("Straight line, not a route", .caution)
        case .route:
            switch session.follower?.state.status ?? .waiting {
            case .waiting: return ("Waiting for GPS", .caution)
            case let .approaching(m): return ("Route is \(prefs.measure.distance(m)) away", .quiet)
            case .onRoute: return ("On route", .good)
            case let .checking(m): return ("Checking, \(prefs.measure.distance(m)) from the route", .caution)
            case let .offRoute(m): return ("Off route by \(prefs.measure.distance(m))", .danger)
            case let .uncertain(a): return ("Position only good to \(Int(a)) m", .caution)
            case .finished: return ("End of route", .good)
            }
        }
    }

    @ViewBuilder private var turnHint: some View {
        if let h = heading, let b = shownBearing {
            let t = Angle360.turn(from: h, to: b)
            Text(abs(t) < 8 ? "Straight ahead" : "Turn \(t < 0 ? "left" : "right") \(Int(abs(t)))°").font(.title2.weight(.semibold)).foregroundStyle(Color.ink).frame(maxWidth: .infinity)
        }
    }

    private var figures: some View {
        var items: [(String, String)] = []
        if case let .place(_, c) = session.target, let f = locator.fix { items.append(("Straight line", prefs.measure.distance(Geo.distance(f.coordinate, c)))) }
        if let s = session.follower?.state {
            items.append(("Left to go", prefs.measure.distance(s.remaining)))
            if let a = s.ascentRemaining { items.append(("Climb left", prefs.measure.height(a))) }
        }
        items.append(("Height here", here.map(prefs.measure.height) ?? "Not known"))
        if let b = shownBearing { items.append(("Bearing", Measure.degrees(b))) }
        items.append(("GPS", locator.fix.map { "±\(Int($0.accuracy)) m" } ?? "None"))
        return StatGrid(items: open ? items : Array(items.prefix(4)), columns: open ? 3 : 2)
    }

    /// Ground height from terrain data. GPS height is often 10 m or more out.
    private var here: Double? { locator.fix.flatMap { contents.terrain.height($0.coordinate) } }

    @ViewBuilder private var more: some View {
        VStack(spacing: Gap.small) {
            if let f = locator.fix {
                Fact(label: "Your grid reference", value: IrishGrid(f.coordinate).reference(digits: 4) ?? "Outside the grid")
                if let a = f.altitude { Fact(label: "GPS height, less reliable", value: "\(prefs.measure.height(a)) ±\(Int(f.altitudeAccuracy ?? 0)) m") }
                if let n = contents.atlas.nearestLandmarks(to: f.coordinate, count: 1).first, n.distance < 5000, let name = n.landmark.name { Fact(label: "Nearest landmark", value: "\(name), \(prefs.measure.distance(n.distance))") }
                Fact(label: "Position updated", value: f.time.formatted(date: .omitted, time: .standard))
            }
            if let n = session.follower?.state.next { Fact(label: "Next stop", value: "\(n.waypoint.name), \(prefs.measure.distance(n.distance))") }
            if let d = locator.compass?.declination { Fact(label: "Magnetic north is", value: String(format: "%.1f° %@ of true north", abs(d), d < 0 ? "west" : "east")) }
        }
    }
}

struct RecordingStrip: View {
    @Environment(HikeSession.self) private var session
    @Environment(Prefs.self) private var prefs

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { t in
            HStack {
                Stat(label: session.recorder.phase == .paused ? "Paused" : "Time", value: Measure.clock(session.recorder.elapsed(at: t.date)))
                Stat(label: "Walked", value: prefs.measure.distance(session.recorder.distance))
                Stat(label: "Climbed", value: prefs.measure.height(session.recorder.climb.up))
            }
        }
        if session.lowBattery { Notice(level: .danger, text: "Battery at \(Int(session.battery * 100))%. Keep some for an emergency call.") }
    }
}
