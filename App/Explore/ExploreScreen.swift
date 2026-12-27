import CairnCore
import SwiftUI

/// A map of every range. Tapping a mountain, a name or the ground lights up the whole range.
struct ExploreScreen: View {
    let contents: Library.Contents
    @Environment(Prefs.self) private var prefs
    @Environment(WeatherDesk.self) private var weather
    @Environment(\.colorScheme) private var scheme
    @AppStorage("exploreList") private var asList = false
    @State private var search = ""
    @State private var showSettings = false
    @State private var range: MountainRange?
    @State private var peak: Peak?
    @State private var tracking = Tracking.free
    @State private var focus: MapFocus?
    @State private var cardHeight = 0.0

    var body: some View {
        NavigationStack {
            Group {
                if search.isEmpty, !asList { map } else { list }
            }
            .navigationTitle("Northern Ireland").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $search, prompt: "Mountain, in English or Irish")
            .toolbar {
                Button(asList ? "Show the map" : "Show as a list", systemImage: asList ? "map" : "list.bullet") { asList.toggle() }
                Button("Settings", systemImage: "gearshape") { showSettings = true }
            }
            .sheet(isPresented: $showSettings) { SettingsScreen(contents: contents) }
            .atlasDestinations(contents)
            .task { await weather.refreshWarnings() }
        }
    }

    private var map: some View {
        MapCanvas(store: contents.tiles, peaks: contents.atlas.peaks.filter { $0.kind == .hill || prefs.showTops }, areas: contents.atlas.areas,
                  rangeNames: Dictionary(contents.atlas.ranges.map { ($0.id, $0.label) }, uniquingKeysWith: { a, _ in a }), litRange: range?.id, litPeak: peak?.id,
                  night: scheme == .dark, showsUser: false, tracking: $tracking, focus: $focus, onPeak: pick, onRange: pick, bottomInset: cardHeight)
            .overlay(alignment: .top) {
                if case let .known(w, _) = weather.warnings, let first = w.first {
                    Button { asList = true } label: { Notice(level: .danger, text: first.title) }
                        .padding(Gap.medium).background(Color.paper, in: RoundedRectangle(cornerRadius: Gap.corner)).padding(Gap.medium)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                Group {
                    if let r = range { RangeCard(range: r, peak: peak, contents: contents) { withAnimation(.leave) { range = nil; peak = nil } } } else {
                        Text("Tap a mountain or a range").font(.subheadline).foregroundStyle(Color.ink)
                            .padding(.horizontal, Gap.base).padding(.vertical, Gap.medium).background(Color.paper, in: Capsule())
                    }
                }
                .padding(.horizontal, Gap.small).padding(.bottom, Gap.small)
                .onGeometryChange(for: Double.self) { $0.size.height } action: { cardHeight = $0 }
            }
    }

    /// A summit keeps the map still. Empty ground outside every range clears the choice.
    private func pick(_ p: Peak?) {
        withAnimation(p == nil ? .leave : .arrive) {
            peak = p
            range = p.flatMap { contents.atlas.range($0.range) }
        }
    }

    /// A range moves the map to show all of it.
    private func pick(_ id: String) {
        withAnimation(.arrive) {
            peak = nil
            range = contents.atlas.range(id)
        }
        if let a = contents.atlas.area(id) { focus = .fit(a.parts.flatMap { $0 }) }
    }

    private var list: some View {
        List {
                if search.isEmpty {
                    WarningsRow()
                    Section {
                        ForEach(contents.atlas.ranges) { r in
                            NavigationLink(value: r) { RangeRow(range: r, contents: contents) }
                        }
                    } header: { Text("Mountain ranges") }
                    Section {
                        ForEach(featured) { r in NavigationLink(value: r) { RouteRow(route: r) } }
                    } header: { Text("Routes over summits") } footer: {
                        Text("Mapped by OpenStreetMap volunteers. Being listed does not make a route safe.")
                    }
                } else {
                    let found = contents.atlas.search(search)
                    ForEach(found.prefix(60)) { p in NavigationLink(value: p) { PeakRow(peak: p, contents: contents, showsRange: true) } }
                    if found.isEmpty { ContentUnavailableView.search(text: search) }
                }
            }
        .listStyle(.plain)
        .background(Color.paper)
    }

    private var featured: [MappedRoute] { contents.atlas.routes.filter { $0.continuous && $0.ascent != nil && !$0.peaks.isEmpty }.prefix(8).map { $0 } }
}

extension View {
    /// Every tab can open the same pages.
    func atlasDestinations(_ c: Library.Contents) -> some View {
        navigationDestination(for: MountainRange.self) { RangeScreen(range: $0, contents: c) }
            .navigationDestination(for: Peak.self) { PeakScreen(peak: $0, contents: c) }
            .navigationDestination(for: MappedRoute.self) { RouteScreen(route: $0, contents: c) }
    }
}

/// The lit range, and the mountain that was tapped.
struct RangeCard: View {
    let range: MountainRange
    let peak: Peak?
    let contents: Library.Contents
    let close: () -> Void
    @Environment(Prefs.self) private var prefs

    var body: some View {
        let hills = contents.atlas.peaks(in: range.id)
        Card(title: range.name, close: close) {
            Text("\(hills.count) hills, up to \(prefs.measure.height(hills.first?.height ?? 0))").font(.subheadline).foregroundStyle(Color.quiet)
            if let p = peak ?? hills.first {
                NavigationLink(value: p) {
                    HStack(spacing: Gap.medium) {
                        PeakPicture(peak: p, contents: contents, small: true).frame(width: 84, height: 64).clipShape(RoundedRectangle(cornerRadius: 10))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name).font(.headline).foregroundStyle(Color.ink)
                            Text((peak == nil ? "Highest, " : "") + prefs.measure.height(p.height)).font(.subheadline).foregroundStyle(Color.quiet)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").foregroundStyle(Color.quiet)
                    }
                }
                .buttonStyle(.plain)
                // A new mountain needs a new picture.
                .id(p.id)
            }
            NavigationLink(value: range) { Text("See the whole range") }.buttonStyle(MainButton())
        }
        .transition(.move(edge: .bottom).combined(with: .opacity))
    }
}

struct WarningsRow: View {
    @Environment(WeatherDesk.self) private var weather
    @Environment(\.openURL) private var open

    var body: some View {
        switch weather.warnings {
        case .unknown:
            Notice(level: .info, text: "Met Office warnings could not be checked. Look them up before you go.")
        case let .known(list, time):
            if list.isEmpty {
                Notice(level: .info, text: "No Met Office warnings for Northern Ireland, checked \(time.formatted(date: .omitted, time: .shortened)).")
            }
            ForEach(list) { w in
                Button { if let l = w.link.flatMap(URL.init) { open(l) } } label: { Notice(level: .danger, text: w.title + "\n" + w.details) }
            }
        }
    }
}

struct RangeRow: View {
    let range: MountainRange
    let contents: Library.Contents
    @Environment(Prefs.self) private var prefs

    var body: some View {
        let peaks = contents.atlas.peaks(in: range.id)
        HStack(spacing: Gap.medium) {
            if let p = peaks.first { PeakPicture(peak: p, contents: contents, small: true).frame(width: 84, height: 64).clipShape(RoundedRectangle(cornerRadius: 10)) }
            VStack(alignment: .leading, spacing: 2) {
                Text(range.name).font(.headline).foregroundStyle(Color.ink)
                if let p = peaks.first {
                    Text("\(peaks.count) hills, up to \(prefs.measure.height(p.height))").font(.subheadline).foregroundStyle(Color.quiet)
                }
            }
        }
        .padding(.vertical, Gap.hair)
    }
}

struct PeakRow: View {
    let peak: Peak
    let contents: Library.Contents
    var showsRange = false
    @Environment(Prefs.self) private var prefs

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(peak.name).font(.body.weight(peak.kind == .hill ? .semibold : .regular)).foregroundStyle(Color.ink)
                Text(detail).font(.subheadline).foregroundStyle(Color.quiet)
            }
            Spacer()
            Text(prefs.measure.height(peak.height)).font(.body).monospacedDigit().foregroundStyle(Color.ink)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    private var detail: String {
        if showsRange { return contents.atlas.ranges.first { $0.id == peak.range }?.name ?? "" }
        return peak.irishName ?? peak.altNames.first ?? peak.gridRef
    }
}

struct RangeScreen: View {
    let range: MountainRange
    let contents: Library.Contents
    @Environment(Prefs.self) private var prefs
    @Environment(Desk.self) private var desk
    @State private var tracking = Tracking.free
    @State private var focus: MapFocus?
    @State private var showTops = false
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let hills = contents.atlas.peaks(in: range.id)
        let routes = contents.atlas.routes(in: range.id)
        List {
            VStack(alignment: .leading, spacing: Gap.large) {
                MapCanvas(store: contents.tiles, peaks: hills, areas: contents.atlas.area(range.id).map { [$0] } ?? [], litRange: range.id, night: scheme == .dark, showsUser: false, tracking: $tracking, focus: $focus)
                    .frame(height: 260)
                    .clipShape(RoundedRectangle(cornerRadius: Gap.corner))
                    .allowsHitTesting(false)
                    .overlay(alignment: .bottomTrailing) {
                        MapButton(symbol: "arrow.up.left.and.arrow.down.right", label: "Open on the map") {
                            desk.focus = .fit(hills.map(\.coordinate))
                            desk.tab = .map
                        }.padding(Gap.medium)
                    }
                Text(range.about).font(.body).foregroundStyle(Color.ink)
                Text("The highlighted area is drawn around the mountains listed here. It is not an official boundary.").font(.footnote).foregroundStyle(Color.quiet)
                StatGrid(items: [("Highest", prefs.measure.height(hills.first?.height ?? 0)), ("Lowest listed", prefs.measure.height(hills.last?.height ?? 0)),
                                 ("Hills", "\(hills.count)"), ("Mapped routes", "\(routes.count)")], columns: 2)
            }
            .listRowSeparator(.hidden)

            Section("Hills") {
                ForEach(hills) { p in NavigationLink(value: p) { PeakRow(peak: p, contents: contents) } }
            }
            let tops = contents.atlas.peaks(in: range.id, tops: true).filter { $0.kind == .top }
            if !tops.isEmpty {
                Section {
                    DisclosureGroup("\(tops.count) more named tops", isExpanded: $showTops) {
                        ForEach(tops) { p in NavigationLink(value: p) { PeakRow(peak: p, contents: contents) } }
                    }
                } footer: { Text("Only OpenStreetMap lists these, so they are not cross-checked.") }
            }
            if !routes.isEmpty {
                Section("Routes") { ForEach(routes) { r in NavigationLink(value: r) { RouteRow(route: r) } } }
            }
            let marks = landmarks(hills)
            if !marks.isEmpty {
                Section("Landmarks") {
                    ForEach(marks) { m in
                        Button {
                            desk.focus = .place(m.coordinate, metres: 2000)
                            desk.tab = .map
                        } label: {
                            HStack { Text(m.name ?? "").foregroundStyle(Color.ink); Spacer(); Text(m.kind.capitalized).foregroundStyle(Color.quiet) }.frame(minHeight: 44)
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .navigationTitle(range.name)
        .navigationBarTitleDisplayMode(.large)
        .onAppear { focus = .fit(hills.map(\.coordinate)) }
    }

    /// Named lakes, waterfalls, caves and cliffs within 2.5 km of this range's higher hills.
    private func landmarks(_ hills: [Peak]) -> [Landmark] {
        let near = hills.prefix(25)
        return contents.atlas.landmarks.filter { m in
            m.name != nil && m.kind != "historic" && near.contains { abs($0.lat - m.lat) < 0.03 && Geo.distance($0.coordinate, m.coordinate) < 2500 }
        }.prefix(20).map { $0 }
    }
}
