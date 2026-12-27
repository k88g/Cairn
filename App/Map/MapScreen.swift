import CairnCore
import SwiftData
import SwiftUI

struct MapScreen: View {
    let contents: Library.Contents
    @Environment(Desk.self) private var desk
    @Environment(Prefs.self) private var prefs
    @Environment(Locator.self) private var locator
    @Environment(HikeSession.self) private var session
    @Environment(WeatherDesk.self) private var weather
    @Environment(\.colorScheme) private var scheme
    @AppStorage("base") private var base = BaseMap.topo
    @AppStorage("showPeaks") private var showPeaks = true
    @AppStorage("showRoutes") private var showRoutes = false
    @State private var tracking = Tracking.free
    @State private var layers = false
    @State private var ruler: [Coordinate]?
    @State private var centre: Coordinate?
    @State private var openPeak: Peak?
    @State private var openTrail: Trail?
    @State private var panelHeight = 0.0

    var body: some View {
        @Bindable var desk = desk
        MapCanvas(store: contents.tiles, peaks: showPeaks ? contents.atlas.peaks.filter { $0.kind == .hill || prefs.showTops } : [],
                  lines: lines, stops: ruler ?? desk.plan?.stops.map(\.coordinate) ?? [], areas: litArea, litRange: desk.picked?.range, litPeak: desk.picked?.id, base: shownBase, night: scheme == .dark,
                  tracking: $tracking, focus: $desk.focus, onPeak: { desk.picked = $0 }, onTap: tap, onHold: hold,
                  onMove: { centre = $0 }, bottomInset: panelHeight)
            .ignoresSafeArea(edges: .top)
            .overlay(alignment: .topLeading) { readout }
            .overlay(alignment: .topTrailing) { controls }
            .overlay(alignment: .top) {
                if base == .satellite, !weather.isOnline {
                    Text("No connection, so this is the offline map").font(.footnote).foregroundStyle(Color.ink)
                        .padding(.horizontal, Gap.medium).padding(.vertical, Gap.small).background(Color.paper, in: Capsule()).padding(.top, 72)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                panel.padding(.horizontal, Gap.small).padding(.bottom, Gap.small)
                    .onGeometryChange(for: Double.self) { $0.size.height } action: { panelHeight = $0 }
            }
            .sheet(isPresented: $layers) { LayersSheet(base: $base, showPeaks: $showPeaks, showRoutes: $showRoutes, online: weather.isOnline) }
            .sheet(item: $openPeak) { p in NavigationStack { PeakScreen(peak: p, contents: contents).atlasDestinations(contents) } }
            .sheet(item: $openTrail) { t in NavigationStack { TrailScreen(trail: t, contents: contents) } }
            .onAppear { locator.start() }
            .onDisappear { if !session.isActive { locator.rest() } }
            // Anything opened from a sheet sends the map somewhere, so get out of the way.
            .onChange(of: desk.focus) { _, f in if f != nil { openPeak = nil; openTrail = nil; tracking = .free } }
    }

    // MARK: What is drawn

    /// Satellite pictures cannot be kept on the phone, so without a signal the offline map takes over.
    private var shownBase: BaseMap { base == .satellite && !weather.isOnline ? .topo : base }
    private var litArea: [RangeArea] { desk.picked.flatMap { contents.atlas.area($0.range) }.map { [$0] } ?? [] }

    private var lines: [MapLine] {
        var out: [MapLine] = []
        if showRoutes {
            out += contents.atlas.routes.flatMap { r in r.lines.enumerated().map { MapLine(id: "\(r.id)-\($0.offset)", points: $0.element, style: .faint) } }
        }
        if let p = desk.plan { out += p.legs.map { MapLine(id: $0.id.uuidString, points: $0.leg.points, style: $0.leg.followsPaths ? .route : .bearing) } }
        else if let t = desk.trail { out.append(MapLine(id: t.id, points: t.line, style: .route)) }
        if case let .route(t) = session.target, desk.trail?.id != t.id { out.append(MapLine(id: t.id, points: t.line, style: .route)) }
        if case let .place(_, c) = session.target, let f = locator.fix { out.append(MapLine(id: "bearing", points: [f.coordinate, c], style: .bearing)) }
        if case let .offRoute(m)? = session.follower?.state.status, m > 0, let f = locator.fix, let n = session.follower?.state.nearest {
            out.append(MapLine(id: "return", points: [f.coordinate, n], style: .bearing))
        }
        for (i, s) in session.recorder.segments.enumerated() where s.count > 1 { out.append(MapLine(id: "track\(i)", points: s.map(\.coordinate), style: .track)) }
        if let r = ruler, r.count > 1 { out.append(MapLine(id: "ruler", points: r, style: .bearing)) }
        return out
    }

    private var tap: ((Coordinate) -> Void)? {
        if ruler != nil { return { ruler?.append($0) } }
        if let p = desk.plan { return { p.add($0, contents: contents) } }
        return nil
    }

    private func hold(_ c: Coordinate) {
        guard ruler == nil else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        if let p = desk.plan { p.add(c, contents: contents) } else { desk.startPlan([Plan.name(c, contents)]) }
    }

    // MARK: Controls

    /// Grid reference and height of the middle of the map.
    @ViewBuilder private var readout: some View {
        if let c = centre, let g = IrishGrid(c).reference() {
            VStack(alignment: .leading, spacing: 0) {
                Text(g).font(.subheadline.weight(.semibold))
                Text(contents.terrain.height(c).map(prefs.measure.height) ?? "No height data").font(.footnote).foregroundStyle(Color.quiet)
            }
            .monospacedDigit().foregroundStyle(Color.ink)
            .padding(.horizontal, Gap.medium).padding(.vertical, Gap.small)
            .background(Color.paper, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.hairline))
            .padding(Gap.medium)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Middle of the map")
        }
    }

    private var controls: some View {
        VStack(spacing: Gap.small) {
            MapButton(symbol: "square.3.layers.3d", label: "Layers") { layers = true }
            MapButton(symbol: tracking == .headingUp ? "location.north.line.fill" : tracking == .northUp ? "location.fill" : "location",
                      label: tracking == .free ? "Follow my position" : tracking == .northUp ? "Turn the map with me" : "Keep north at the top", active: tracking != .free) {
                locator.start()
                // Without a compass there is no heading to turn with.
                tracking = tracking == .free ? .northUp : tracking == .northUp && locator.hasCompass ? .headingUp : .northUp
            }
            MapButton(symbol: "ruler", label: ruler == nil ? "Measure distance" : "Stop measuring", active: ruler != nil) { ruler = ruler == nil ? [] : nil }
        }
        .padding(Gap.medium)
        // Leaves room for the built-in compass, which appears when the map is turned.
        .padding(.top, 48)
    }

    // One panel at a time, most urgent first.
    @ViewBuilder private var panel: some View {
        if let r = ruler {
            RulerPanel(points: r, contents: contents) { ruler = $0 }
        } else if let p = desk.plan {
            PlanPanel(plan: p, contents: contents)
        } else if let p = desk.picked {
            PeakCard(peak: p, contents: contents, open: { openPeak = p }, close: { withAnimation(.leave) { desk.picked = nil } }).id(p.id)
        } else if session.isNavigating || session.isActive {
            NavPanel(contents: contents)
        } else if let t = desk.trail {
            TrailCard(trail: t, contents: contents, open: { openTrail = t }, close: { desk.trail = nil })
        }
    }
}

struct Card<Content: View>: View {
    let title: String
    let close: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Gap.medium) {
            HStack(alignment: .top) {
                Text(title).font(.title3.weight(.semibold)).foregroundStyle(Color.ink).lineLimit(2)
                Spacer()
                Button("Close", systemImage: "xmark", action: close).labelStyle(.iconOnly).foregroundStyle(Color.quiet).frame(width: 44, height: 32, alignment: .topTrailing)
            }
            content
        }
        .padding(Gap.base)
        .background(Color.paper, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color.hairline))
    }
}

struct PeakCard: View {
    let peak: Peak
    let contents: Library.Contents
    let open: () -> Void
    let close: () -> Void
    @Environment(Locator.self) private var locator
    @Environment(Prefs.self) private var prefs

    var body: some View {
        Card(title: peak.name, close: close) {
            HStack(spacing: Gap.medium) {
                PeakPicture(peak: peak, contents: contents, small: true).frame(width: 104, height: 84).clipShape(RoundedRectangle(cornerRadius: 10))
                StatGrid(items: items, columns: 2)
            }
            Button("See mountain", action: open).buttonStyle(MainButton())
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private var items: [(String, String)] {
        let n = contents.atlas.routes(passing: peak.id).count
        var out = [("Height", prefs.measure.height(peak.height)), ("Mapped routes", "\(n)")]
        if let f = locator.fix {
            let d = DirectBearing(from: f.coordinate, to: peak.coordinate, heading: locator.compass)
            let b = prefs.magneticNorth ? d.magneticBearing ?? d.trueBearing : d.trueBearing
            out += [("Straight line", prefs.measure.distance(d.distance)), (prefs.magneticNorth && d.magneticBearing != nil ? "Magnetic bearing" : "True bearing", "\(Measure.degrees(b)) \(Angle360.compassPoint(d.trueBearing))")]
        }
        return out
    }
}

struct RulerPanel: View {
    let points: [Coordinate]
    let contents: Library.Contents
    let change: ([Coordinate]?) -> Void
    @Environment(Prefs.self) private var prefs

    var body: some View {
        Card(title: "Measure", close: { change(nil) }) {
            if points.count < 2 {
                Text(points.isEmpty ? "Tap the map to set the first point." : "Tap again to measure.").foregroundStyle(Color.quiet)
            } else {
                let line = RouteLine(points), a = contents.terrain.height(points.first!), b = contents.terrain.height(points.last!)
                StatGrid(items: [("Straight lines", prefs.measure.distance(line.length)),
                                 ("Height change", a.flatMap { x in b.map { ($0 < x ? "-" : "+") + prefs.measure.height(abs($0 - x)) } } ?? "No data"),
                                 ("True bearing", Measure.degrees(Geo.bearing(points[points.count - 2], points.last!)))])
            }
            if !points.isEmpty { Button("Remove last point") { change(points.dropLast()) }.buttonStyle(QuietButton()) }
        }
    }
}

struct LayersSheet: View {
    @Binding var base: BaseMap
    @Binding var showPeaks: Bool
    @Binding var showRoutes: Bool
    let online: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Map") {
                    ForEach(BaseMap.allCases) { b in
                        Button { base = b } label: {
                            HStack(spacing: Gap.medium) {
                                Image(systemName: b.symbol).frame(width: 28).foregroundStyle(Color.accent)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(b.rawValue).foregroundStyle(Color.ink)
                                    Text(b == .satellite ? (online ? "Needs a connection" : "Shows the topographic map until you are online") : "Works offline").font(.footnote).foregroundStyle(b == .satellite && !online ? Color.caution : Color.quiet)
                                }
                                Spacer()
                                if b == base { Image(systemName: "checkmark").foregroundStyle(Color.accent) }
                            }
                            .frame(minHeight: 44)
                        }
                        .accessibilityAddTraits(b == base ? .isSelected : [])
                    }
                }
                Section {
                    Toggle("Summits", isOn: $showPeaks)
                    Toggle("Walking routes", isOn: $showRoutes)
                } header: { Text("On top") } footer: {
                    Text("Contours are every 10 m when zoomed in, bold every 50 m. Dashed black lines are paths and tracks, dotted ones are faint. The thick grey line is the Mourne Wall.")
                }
            }
            .navigationTitle("Layers").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
    }
}
