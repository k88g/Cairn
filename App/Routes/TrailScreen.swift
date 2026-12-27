import CairnCore
import Charts
import SwiftData
import SwiftUI

/// A mapped route, with what is known and not known about it.
struct RouteScreen: View {
    let route: MappedRoute
    let contents: Library.Contents
    @Environment(Prefs.self) private var prefs
    @Environment(Desk.self) private var desk
    @Environment(\.openURL) private var open

    var body: some View {
        if route.continuous, let line = route.lines.first {
            TrailScreen(trail: Trail(id: route.id, name: route.name, line: line, waypoints: stops(line), origin: .mapped), contents: contents, route: route)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: Gap.large) {
                    StatGrid(items: [("Mapped length", prefs.measure.distance(route.distance))])
                    RouteNotes(route: route)
                    Button("Show on the map", systemImage: "map") {
                        desk.focus = .fit(route.lines.flatMap { $0 })
                        UserDefaults.standard.set(true, forKey: "showRoutes")
                        desk.tab = .map
                    }.buttonStyle(MainButton())
                    if let w = route.website.flatMap(URL.init) { Button("Route website", systemImage: "safari") { open(w) }.buttonStyle(QuietButton()) }
                }
                .padding(Gap.base)
            }
            .background(Color.paper)
            .navigationTitle(route.name)
        }
    }

    /// Summits on the route, in walking order.
    private func stops(_ line: [Coordinate]) -> [Waypoint] {
        let l = RouteLine(line)
        return route.peaks.compactMap(contents.atlas.peak).compactMap { p in l.locate(p.coordinate).map { ($0.along, Waypoint(id: p.id, name: p.name, coordinate: p.coordinate)) } }.sorted { $0.0 < $1.0 }.map(\.1)
    }
}

struct RouteNotes: View {
    let route: MappedRoute

    var body: some View {
        VStack(alignment: .leading, spacing: Gap.small) {
            ForEach(route.notes, id: \.self) { Notice(level: .caution, text: $0) }
            Text("Mapped by OpenStreetMap volunteers\(route.operator.map { ", run by \($0)" } ?? ""). Checked for gaps on \(route.checked), not walked to check it.")
                .font(.footnote).foregroundStyle(Color.quiet)
        }
    }
}

struct TrailScreen: View {
    let trail: Trail
    let contents: Library.Contents
    var route: MappedRoute?
    @Environment(Prefs.self) private var prefs
    @Environment(Desk.self) private var desk
    @Environment(HikeSession.self) private var session
    @Environment(\.openURL) private var open
    @Environment(\.colorScheme) private var scheme
    @State private var backwards = false
    @State private var profile: ElevationProfile?
    @State private var file: URL?
    @State private var tracking = Tracking.free
    @State private var focus: MapFocus?

    private var shown: Trail { backwards ? trail.reversed : trail }

    var body: some View {
        let line = RouteLine(shown.line)
        ScrollView {
            VStack(alignment: .leading, spacing: Gap.huge) {
                MapCanvas(composer: contents.composer, lines: [MapLine(id: trail.id, points: trail.line, style: .route)], night: scheme == .dark, showsUser: false, tracking: $tracking, focus: $focus)
                    .frame(height: 280).allowsHitTesting(false)
                VStack(alignment: .leading, spacing: Gap.huge) {
                    VStack(spacing: Gap.small) {
                        Button("Follow this route", systemImage: "location.north.fill") {
                            session.follow(shown)
                            desk.show(shown)
                        }.buttonStyle(MainButton())
                        HStack(spacing: Gap.small) {
                            Button("Map", systemImage: "map") { desk.show(shown) }
                            Button("Reverse", systemImage: "arrow.left.arrow.right") { backwards.toggle() }
                        }.buttonStyle(QuietButton())
                    }
                    figures(line)
                    if let p = profile { Block(title: "Height along the way") { ProfileChart(profile: p) } }
                    ends
                    if !shown.waypoints.isEmpty {
                        Block(title: "On the way") {
                            ForEach(shown.waypoints) { w in
                                Fact(label: w.name, value: line.locate(w.coordinate).map { prefs.measure.distance($0.along) } ?? "")
                            }
                        }
                    }
                    Block(title: "How far to trust this") {
                        Notice(level: trail.origin == .drawn ? .danger : .info, text: trail.origin.rawValue + ".")
                        if let r = route { RouteNotes(route: r) }
                        Text("Paths wash out, gates close and mist hides the way. Carry a paper map and a compass, and know how to use them.").font(.subheadline).foregroundStyle(Color.ink)
                    }
                    if let w = route?.website.flatMap(URL.init) { Button("Route website", systemImage: "safari") { open(w) }.buttonStyle(QuietButton()) }
                }
                .padding(.horizontal, Gap.base)
            }
            .padding(.bottom, Gap.huge)
        }
        .background(Color.paper)
        .navigationTitle(trail.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if let file { ShareLink(item: file) { Label("Export GPX", systemImage: "square.and.arrow.up") } } }
        .onAppear { focus = .fit(trail.line) }
        .task(id: backwards) {
            let (l, t) = (line, contents.terrain)
            profile = await Task.detached { ElevationProfile(l, terrain: t) }.value
            file = try? shown.gpx.file()
        }
    }

    private func figures(_ line: RouteLine) -> some View {
        VStack(alignment: .leading, spacing: Gap.base) {
            if let p = profile {
                StatGrid(items: [("Distance", prefs.measure.distance(line.length)), ("Climb", prefs.measure.height(p.ascent)), ("Descent", prefs.measure.height(p.descent)),
                                 ("Walking time", Measure.duration(WalkingTime.seconds(distance: line.length, ascent: p.ascent))), ("Highest", prefs.measure.height(p.highest)), ("Lowest", prefs.measure.height(p.lowest)),
                                 ("Effort", Effort(distance: line.length, ascent: p.ascent, steepest: p.steepest).rawValue), ("Steepest 100 m", "\(Int(p.steepest * 100))%"), ("Average slope", "\(Int(p.average * 100))%")])
                if p.coverage < 0.98 { Notice(level: .caution, text: "Only \(Int(p.coverage * 100))% of this route has height data, so the real climb is higher.") }
                Text("Time is for steady walking without stops (Naismith's rule). Effort comes from length, climb and steepness only.").font(.footnote).foregroundStyle(Color.quiet)
            } else {
                StatGrid(items: [("Distance", prefs.measure.distance(line.length))])
            }
        }
    }

    @ViewBuilder private var ends: some View {
        if let a = shown.line.first, let b = shown.line.last {
            Block(title: "Start and finish") {
                VStack(spacing: Gap.small) {
                    Fact(label: "Start", value: IrishGrid(a).reference() ?? "")
                    if Geo.distance(a, b) > 150 { Fact(label: "Finish", value: IrishGrid(b).reference() ?? "") } else { Fact(label: "Finish", value: "Same place") }
                    if let p = contents.atlas.nearestParking(to: a, count: 1).first { Fact(label: "Nearest parking", value: "\(p.place.name ?? "Unnamed"), \(prefs.measure.distance(p.distance))") }
                }
            }
        }
    }
}

struct ProfileChart: View {
    let profile: ElevationProfile
    @Environment(Prefs.self) private var prefs
    @State private var picked: Double?

    var body: some View {
        // Enough points for a sharp line without drawing thousands.
        let step = max(1, profile.samples.count / 240)
        let shown = profile.samples.enumerated().filter { $0.offset % step == 0 || $0.offset == profile.samples.count - 1 }.map(\.element)
        Chart {
            ForEach(shown, id: \.distance) { s in
                AreaMark(x: .value("Distance", s.distance), yStart: .value("Base", profile.lowest), yEnd: .value("Height", s.height)).foregroundStyle(Color.accent.opacity(0.14))
                LineMark(x: .value("Distance", s.distance), y: .value("Height", s.height)).foregroundStyle(Color.accent).lineStyle(StrokeStyle(lineWidth: 2))
            }
            if let d = picked, let h = profile.height(at: d) {
                RuleMark(x: .value("Distance", d)).foregroundStyle(Color.quiet)
                PointMark(x: .value("Distance", d), y: .value("Height", h)).foregroundStyle(Color.route)
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        Text("\(prefs.measure.height(h)) at \(prefs.measure.distance(d))").font(.footnote.weight(.semibold)).foregroundStyle(Color.ink)
                    }
            }
        }
        .chartYScale(domain: profile.lowest...max(profile.highest, profile.lowest + 50))
        .chartXAxis { AxisMarks(values: .automatic(desiredCount: 4)) { v in AxisGridLine(); AxisValueLabel { if let d = v.as(Double.self) { Text(prefs.measure.distance(d)) } } } }
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 4)) { v in AxisGridLine(); AxisValueLabel { if let h = v.as(Double.self) { Text(prefs.measure.height(h)) } } } }
        .chartXSelection(value: $picked)
        .frame(height: 180)
        .accessibilityLabel("Height profile from \(prefs.measure.height(profile.lowest)) to \(prefs.measure.height(profile.highest))")
    }
}

struct TrailCard: View {
    let trail: Trail
    let contents: Library.Contents
    let open: () -> Void
    let close: () -> Void
    @Environment(HikeSession.self) private var session
    @Environment(Prefs.self) private var prefs

    var body: some View {
        Card(title: trail.name, close: close) {
            Text("\(prefs.measure.distance(RouteLine(trail.line).length)). \(trail.origin.rawValue).").font(.subheadline).foregroundStyle(trail.origin == .drawn ? Color.caution : Color.quiet)
            HStack(spacing: Gap.small) {
                Button("Details", action: open).buttonStyle(QuietButton())
                Button("Follow") { session.follow(trail) }.buttonStyle(MainButton())
            }
        }
    }
}
