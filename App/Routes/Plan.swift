import CairnCore
import Observation
import SwiftData
import SwiftUI

/// A route being put together on the map.
@MainActor @Observable
final class Plan {
    struct Piece: Identifiable {
        let id = UUID()
        let leg: PathPlanner.Leg
    }

    enum Finish: String, CaseIterable { case oneWay = "One way", back = "There and back", circular = "Circular" }

    private(set) var stops: [Waypoint]
    private(set) var legs: [Piece] = []
    private(set) var isWorking = false
    var finish = Finish.oneWay
    var snaps = true
    private var job: Task<Void, Never>?

    init(stops: [Waypoint] = []) { self.stops = stops }

    var line: [Coordinate] { legs.flatMap(\.leg.points) }
    var followsPaths: Bool { !legs.isEmpty && legs.allSatisfy(\.leg.followsPaths) }
    var road: Double { legs.reduce(0) { $0 + $1.leg.onRoad } }
    var faint: Double { legs.reduce(0) { $0 + $1.leg.onFaintPath } }
    var offPath: Double { legs.reduce(0) { $0 + $1.leg.offPath } }

    /// Uses the name of a hill or car park when the point is right on it.
    static func name(_ c: Coordinate, _ k: Library.Contents) -> Waypoint {
        if let p = k.atlas.nearestPeaks(to: c, count: 1, tops: true).first, p.distance < 80 { return Waypoint(name: p.peak.name, coordinate: p.peak.coordinate) }
        if let p = k.atlas.nearestParking(to: c, count: 1).first, p.distance < 80 { return Waypoint(name: p.place.name ?? "Parking", coordinate: p.place.coordinate) }
        return Waypoint(name: IrishGrid(c).reference() ?? "Point", coordinate: c)
    }

    func add(_ c: Coordinate, contents: Library.Contents) {
        stops.append(Self.name(c, contents))
        work(contents)
    }

    func removeLast(_ contents: Library.Contents) {
        if !stops.isEmpty { stops.removeLast() }
        work(contents)
    }

    /// Works the whole route out again off the main thread. A newer change replaces one still running.
    func work(_ contents: Library.Contents) {
        job?.cancel()
        guard stops.count > 1 else { legs = []; isWorking = false; return }
        isWorking = true
        let (at, finish, snaps, planner) = (stops.map(\.coordinate), finish, snaps, contents.planner)
        job = Task {
            let found = await Task.detached(priority: .userInitiated) { () -> [PathPlanner.Leg] in
                func leg(_ a: Coordinate, _ b: Coordinate, avoiding: [Coordinate] = []) -> PathPlanner.Leg {
                    snaps ? planner.leg(from: a, to: b, avoiding: avoiding) : .straight(a, b)
                }
                var out = zip(at, at.dropFirst()).map { leg($0, $1) }
                switch finish {
                case .oneWay: break
                case .back: out += out.reversed().map(\.reversed)
                case .circular: out.append(leg(at.last!, at[0], avoiding: out.flatMap(\.points)))
                }
                return out
            }.value
            guard !Task.isCancelled else { return }
            legs = found.map { Piece(leg: $0) }
            isWorking = false
        }
    }
}

struct PlanPanel: View {
    @Bindable var plan: Plan
    let contents: Library.Contents
    @Environment(Desk.self) private var desk
    @Environment(Prefs.self) private var prefs
    @Environment(\.modelContext) private var store
    @State private var naming = false
    @State private var name = ""
    @State private var figures: ElevationProfile?

    var body: some View {
        Card(title: "Plan a walk", close: { desk.plan = nil }) {
            if plan.stops.count < 2 {
                Text(plan.stops.isEmpty ? "Tap the map where the walk starts." : "Tap the next place, or a summit.").foregroundStyle(Color.quiet)
            } else {
                Text(plan.stops.map(\.name).joined(separator: " to ")).font(.subheadline).foregroundStyle(Color.quiet).lineLimit(2)
                if let line = Optional(RouteLine(plan.line)), line.length > 0 {
                    StatGrid(items: [("Distance", prefs.measure.distance(line.length)), ("Climb", figures.map { prefs.measure.height($0.ascent) } ?? "No data"),
                                     ("Walking time", figures.map { Measure.duration(WalkingTime.seconds(distance: line.length, ascent: $0.ascent)) } ?? "No data")])
                }
                Picker("Finish", selection: $plan.finish) { ForEach(Plan.Finish.allCases, id: \.self) { Text($0.rawValue) } }.pickerStyle(.segmented)
                Toggle("Follow mapped paths", isOn: $plan.snaps).foregroundStyle(Color.ink)
                notes
            }
            HStack(spacing: Gap.small) {
                Button("Undo", systemImage: "arrow.uturn.backward") { plan.removeLast(contents) }.buttonStyle(QuietButton()).disabled(plan.stops.isEmpty)
                Button { name = plan.stops.count > 1 ? "\(plan.stops[0].name) to \(plan.stops.last!.name)" : ""; naming = true } label: {
                    if plan.isWorking { ProgressView() } else { Text("Save route") }
                }
                .buttonStyle(MainButton()).disabled(plan.legs.isEmpty || plan.isWorking)
            }
        }
        .onChange(of: plan.finish) { plan.work(contents) }
        .onChange(of: plan.snaps) { plan.work(contents) }
        .onAppear { if plan.legs.isEmpty { plan.work(contents) } }
        .task(id: plan.legs.map(\.id)) {
            let (pts, t) = (plan.line, contents.terrain)
            figures = await Task.detached { ElevationProfile(RouteLine(pts), terrain: t) }.value
        }
        .alert("Name this route", isPresented: $naming) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") {
                let r = SavedRoute(name: name.isEmpty ? "My route" : name, origin: "Planned", line: plan.line, stops: plan.stops, followsPaths: plan.followsPaths)
                store.insert(r)
                desk.plan = nil
                desk.trail = r.trail
            }
        }
    }

    @ViewBuilder private var notes: some View {
        if !plan.legs.isEmpty, !plan.isWorking {
            if !plan.followsPaths { Notice(level: .danger, text: "Dotted parts are straight lines with no mapped path. They may cross cliffs, bog or water.") }
            else if plan.offPath > 60 { Notice(level: .caution, text: "About \(prefs.measure.distance(plan.offPath)) is off the mapped paths.") }
            if plan.faint > 100 { Notice(level: .caution, text: "\(prefs.measure.distance(plan.faint)) is on faint or informal paths.") }
            if plan.road > 200 { Notice(level: .info, text: "\(prefs.measure.distance(plan.road)) is on public roads.") }
        }
    }
}
