import CairnCore
import SwiftData
import SwiftUI

struct ActivitiesScreen: View {
    let contents: Library.Contents
    @Environment(HikeSession.self) private var session
    @Environment(Locator.self) private var locator
    @Environment(Prefs.self) private var prefs
    @Environment(Desk.self) private var desk
    @Environment(\.modelContext) private var store
    @Query(sort: \SavedHike.started, order: .reverse) private var hikes: [SavedHike]
    @State private var done: SavedHike?
    @State private var askFinish = false
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            List {
                // A new hike would write over an unfinished one, so that is dealt with first.
                if session.unfinished != nil, !session.isActive { recovery } else {
                    VStack(alignment: .leading, spacing: Gap.large) { if session.isActive { live } else { ready } }.listRowSeparator(.hidden)
                }
                if !hikes.isEmpty {
                    Section("All hikes") {
                        StatGrid(items: [("Hikes", "\(hikes.count)"), ("Walked", prefs.measure.distance(hikes.reduce(0) { $0 + $1.distance })), ("Climbed", prefs.measure.height(hikes.reduce(0) { $0 + $1.ascent }))])
                            .listRowSeparator(.hidden)
                        ForEach(hikes) { h in
                            NavigationLink { HikeScreen(hike: h, contents: contents) } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(h.name).font(.body.weight(.semibold)).foregroundStyle(Color.ink)
                                    Text("\(h.started.formatted(date: .abbreviated, time: .omitted)), \(prefs.measure.distance(h.distance)), \(Measure.duration(h.duration))").font(.subheadline).foregroundStyle(Color.quiet).monospacedDigit()
                                }.frame(minHeight: 44)
                            }
                        }
                        .onDelete { $0.map { hikes[$0] }.forEach(store.delete) }
                    }
                }
            }
            .listStyle(.plain)
            .navigationTitle("Activities")
            .navigationDestination(item: $done) { HikeScreen(hike: $0, contents: contents) }
            .confirmationDialog("Finish this hike?", isPresented: $askFinish, titleVisibility: .visible) { Button("Finish and save") { keep(session.finish()) } }
            .alert("The hike could not be saved", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) { Button("OK") {} } message: { Text(problem ?? "") }
        }
    }

    @ViewBuilder private var ready: some View {
        if let p = locator.problem { Notice(level: .danger, text: p) }
        Text("Records your track, distance and climb, also with the screen off and without signal.").foregroundStyle(Color.quiet)
        Button("Start hike", systemImage: "record.circle") { session.start() }.buttonStyle(MainButton()).disabled(locator.permission == .denied || locator.permission == .restricted)
    }

    private var live: some View {
        TimelineView(.periodic(from: .now, by: 1)) { t in
            let r = session.recorder, fix = locator.fix
            VStack(alignment: .leading, spacing: Gap.large) {
                HStack {
                    Stat(label: r.phase == .paused ? "Paused" : "Time", value: Measure.clock(r.elapsed(at: t.date)), big: true)
                    Stat(label: "Walked", value: prefs.measure.distance(r.distance), big: true)
                }
                StatGrid(items: [("Climbed", prefs.measure.height(r.climb.up)), ("Height here", r.points.last?.height.map(prefs.measure.height) ?? "Not known"),
                                 ("Speed", r.speed.map(prefs.measure.speed) ?? "Not known"), ("Average", r.averageSpeed(at: t.date).map(prefs.measure.speed) ?? "Not yet"),
                                 ("GPS", fix.map { "±\(Int($0.accuracy)) m" } ?? "None"), ("Left to go", session.follower.map { prefs.measure.distance($0.state.remaining) } ?? "No route")])
                if let f = fix {
                    VStack(spacing: Gap.small) {
                        Fact(label: "Grid reference", value: IrishGrid(f.coordinate).reference(digits: 4) ?? "Outside the grid")
                        Fact(label: "Latitude, longitude", value: String(format: "%.5f, %.5f", f.coordinate.lat, f.coordinate.lon))
                        if case let .route(trail) = session.target { Fact(label: "Following", value: trail.name) }
                    }
                }
                if session.lowBattery { Notice(level: .danger, text: "Battery at \(Int(session.battery * 100))%. Keep some for an emergency call.") }
                SensorNotices()
                if r.rejected > 5 { Text("\(r.rejected) positions were too vague to use.").font(.footnote).foregroundStyle(Color.quiet) }
                Button("Show map and compass", systemImage: "map") { desk.picked = nil; desk.tab = .map }.buttonStyle(MainButton())
                HStack(spacing: Gap.small) {
                    if r.phase == .paused { Button("Resume") { session.resume() } } else { Button("Pause") { session.pause() } }
                    Button("Finish") { askFinish = true }
                }.buttonStyle(QuietButton())
            }
        }
    }

    private var recovery: some View {
        Section("Unfinished hike") {
            Text("Cairn closed while recording. The track up to then is safe.").foregroundStyle(Color.ink)
            Button("Carry on recording") { session.continueUnfinished() }.frame(minHeight: 44)
            Button("Save it as it is") { if let r = session.takeUnfinished() { keep(r) } }.frame(minHeight: 44)
        }
    }

    /// The working file is only cleared after the hike is safely in the database.
    private func keep(_ r: HikeRecorder) {
        guard r.points.count > 1 else {
            session.clearFile()
            problem = "There were not enough good GPS positions to make a track."
            return
        }
        let peak = r.points.max { ($0.height ?? 0) < ($1.height ?? 0) }.flatMap { contents.atlas.nearestPeaks(to: $0.coordinate, count: 1).first }
        let name = peak.flatMap { $0.distance < 150 ? $0.peak.name : nil } ?? "Hike"
        let h = SavedHike(name: name, recorder: r, ended: r.endedAt ?? .now)
        store.insert(h)
        do {
            try store.save()
            session.clearFile()
            done = h
        } catch { problem = "It is still on the phone. Close and reopen Cairn to try again before starting another hike. (\(error.localizedDescription))" }
    }
}

struct HikeScreen: View {
    @Bindable var hike: SavedHike
    let contents: Library.Contents
    @Environment(Prefs.self) private var prefs
    @Environment(\.colorScheme) private var scheme
    @State private var tracking = Tracking.free
    @State private var focus: MapFocus?
    @State private var file: URL?
    @State private var segments: [[HikeRecorder.Point]] = []

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Gap.large) {
                MapCanvas(composer: contents.composer, lines: segments.enumerated().map { MapLine(id: "\($0.offset)", points: $0.element.map(\.coordinate), style: .track) },
                          night: scheme == .dark, showsUser: false, tracking: $tracking, focus: $focus).frame(height: 340)
                VStack(alignment: .leading, spacing: Gap.large) {
                    TextField("Name", text: $hike.name).font(.title2.weight(.semibold)).foregroundStyle(Color.ink)
                    Text("\(hike.started.formatted(date: .complete, time: .shortened)) to \(hike.ended.formatted(date: .omitted, time: .shortened))").font(.subheadline).foregroundStyle(Color.quiet)
                    StatGrid(items: [("Distance", prefs.measure.distance(hike.distance)), ("Time", Measure.clock(hike.duration)), ("Average", hike.duration > 0 ? prefs.measure.speed(hike.distance / hike.duration) : "Not known"),
                                     ("Climbed", prefs.measure.height(hike.ascent)), ("Descended", prefs.measure.height(hike.descent)), ("Highest", hike.highest.map(prefs.measure.height) ?? "Not known")])
                    if let p = ElevationProfile(RouteLine(segments.flatMap { $0.map(\.coordinate) }), terrain: contents.terrain) { Block(title: "Height along the way") { ProfileChart(profile: p) } }
                }
                .padding(.horizontal, Gap.base)
            }
            .padding(.bottom, Gap.huge)
        }
        .background(Color.paper)
        .navigationTitle("Hike").navigationBarTitleDisplayMode(.inline)
        .toolbar { if let file { ShareLink(item: file) { Label("Export GPX", systemImage: "square.and.arrow.up") } } }
        .onAppear {
            segments = hike.segments
            focus = .fit(segments.flatMap { $0.map(\.coordinate) })
            file = try? hike.gpx.file()
        }
    }
}
