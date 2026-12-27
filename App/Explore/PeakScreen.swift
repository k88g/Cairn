import CairnCore
import SwiftData
import SwiftUI

struct PeakScreen: View {
    let peak: Peak
    let contents: Library.Contents
    @Environment(Prefs.self) private var prefs
    @Environment(Desk.self) private var desk
    @Environment(Locator.self) private var locator
    @Environment(HikeSession.self) private var session
    @Environment(WeatherDesk.self) private var weather
    @Environment(\.modelContext) private var store
    @Environment(\.openURL) private var open
    @Query private var favourites: [Favourite]
    @State private var askDirect = false

    private var favourite: Favourite? { favourites.first { $0.peakID == peak.id } }
    private var atlas: Atlas { contents.atlas }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Gap.huge) {
                VStack(alignment: .leading, spacing: Gap.small) {
                    PeakPicture(peak: peak, contents: contents).frame(height: 300)
                    PhotoCredit(photos: contents.photos[peak.id] ?? []).padding(.horizontal, Gap.base)
                }
                VStack(alignment: .leading, spacing: Gap.huge) {
                    names
                    actions
                    if peak.kind == .top {
                        Notice(level: .caution, text: "Only OpenStreetMap lists this top. Its position and name have not been cross-checked.")
                    }
                    summary
                    WeatherBlock(peak: peak)
                    ground
                    routes
                    parking
                    nearby
                    heights
                }
                .padding(.horizontal, Gap.base)
            }
            .padding(.bottom, Gap.huge)
        }
        .background(Color.paper)
        .navigationTitle(peak.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button(favourite == nil ? "Save" : "Remove from saved", systemImage: favourite == nil ? "bookmark" : "bookmark.fill") {
                if let f = favourite { store.delete(f) } else { store.insert(Favourite(peakID: peak.id)) }
            }
        }
        .confirmationDialog("Head straight for \(peak.name)?", isPresented: $askDirect, titleVisibility: .visible) {
            Button("Show direction and distance") {
                session.head(to: peak.name, peak.coordinate)
                desk.show(peak)
                desk.picked = nil
            }
        } message: {
            Text("This is a straight-line bearing, not a route. There may be cliffs, bog, water or private land in the way.")
        }
    }

    private var names: some View {
        VStack(alignment: .leading, spacing: Gap.hair) {
            Text(peak.name).font(.largeTitle.weight(.bold)).foregroundStyle(Color.ink)
            if let ga = peak.irishName { Text(ga).font(.title3).foregroundStyle(Color.quiet).environment(\.locale, Locale(identifier: "ga")) }
            if !peak.altNames.isEmpty { Text("Also " + peak.altNames.joined(separator: ", ")).font(.subheadline).foregroundStyle(Color.quiet) }
            Text(atlas.ranges.first { $0.id == peak.range }?.name ?? "").font(.subheadline).foregroundStyle(Color.quiet)
        }
    }

    private var actions: some View {
        VStack(spacing: Gap.small) {
            Button("Plan a walk here", systemImage: "figure.hiking") {
                let start = atlas.nearestParking(to: peak.coordinate, count: 1).first?.place
                desk.startPlan((start.map { [Waypoint(name: $0.name ?? "Parking", coordinate: $0.coordinate)] } ?? []) + [Waypoint(name: peak.name, coordinate: peak.coordinate)])
            }
            .buttonStyle(MainButton())
            HStack(spacing: Gap.small) {
                Button("Map", systemImage: "map") { desk.show(peak) }
                Button("Bearing", systemImage: "location.north.line") { askDirect = true }
            }
            .buttonStyle(QuietButton())
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: Gap.base) {
            StatGrid(items: [("Height", prefs.measure.height(peak.height))]
                + (peak.prominence.map { [("Prominence", prefs.measure.height($0))] } ?? [])
                + (locator.fix.map { [("From you", prefs.measure.distance(Geo.distance($0.coordinate, peak.coordinate)))] } ?? []))
            VStack(spacing: Gap.small) {
                Fact(label: "Irish Grid", value: peak.gridRef)
                Fact(label: "Latitude, longitude", value: String(format: "%.6f, %.6f", peak.lat, peak.lon))
                if !peak.classes.isEmpty { Fact(label: "Listed as", value: peak.classes.joined(separator: ", ")) }
                if let f = peak.feature { Fact(label: "At the summit", value: f.prefix(1).uppercased() + f.dropFirst()) }
            }
        }
    }

    @ViewBuilder private var ground: some View {
        if let t = peak.terrain {
            Block(title: "Ground") {
                Text(shape(t)).foregroundStyle(Color.ink)
                VStack(spacing: Gap.small) {
                    Fact(label: "Steepest side", value: "\(t.steepestSide.capitalized), up to \(Int(t.steepestSlope))°")
                    Fact(label: "Gentlest side", value: "\(t.gentlestSide.capitalized), up to \(Int(t.gentlestSlope))°")
                }
                if t.steepestSlope >= 35 { Notice(level: .caution, text: "The \(t.steepestSide) side is steep enough for a fall to be serious. Take care in mist.") }
                Text("Measured from 10 m terrain data within 500 m of the summit. Small crags do not show up in it.").font(.footnote).foregroundStyle(Color.quiet)
            }
        }
    }

    private func shape(_ t: Peak.Terrain) -> String {
        t.summitSlope < 7 ? "A broad, fairly flat top. In mist it can be hard to tell which way is down."
            : t.summitSlope < 16 ? "A rounded top with moderate slopes around it." : "A sharp top, steep right up to the summit."
    }

    @ViewBuilder private var routes: some View {
        let list = atlas.routes(passing: peak.id)
        Block(title: "Routes") {
            if list.isEmpty { Text("No mapped route passes this summit. You can plan one along mapped paths.").foregroundStyle(Color.quiet) }
            ForEach(list) { r in
                NavigationLink(value: r) { RouteRow(route: r) }.buttonStyle(.plain)
                Divider()
            }
        }
    }

    private var parking: some View {
        Block(title: "Parking nearby") {
            ForEach(atlas.nearestParking(to: peak.coordinate, count: 3), id: \.place.id) { p in
                Button {
                    // Driving directions come from Apple Maps. Without a signal, show the place on our own map instead.
                    guard weather.isOnline else {
                        desk.focus = .place(p.place.coordinate, metres: 1500)
                        desk.tab = .map
                        return
                    }
                    var u = URLComponents(string: "https://maps.apple.com/")!
                    u.queryItems = [.init(name: "daddr", value: "\(p.place.lat),\(p.place.lon)")]
                    if let u = u.url { open(u) }
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.place.name ?? "Unnamed car park").foregroundStyle(Color.ink)
                            Text(p.place.fee == "yes" ? "Charge applies" : p.place.fee == "no" ? "Free" : "Charge not known").font(.subheadline).foregroundStyle(Color.quiet)
                        }
                        Spacer()
                        Text(prefs.measure.distance(p.distance)).monospacedDigit().foregroundStyle(Color.quiet)
                    }
                    .frame(minHeight: 44)
                }
            }
            Text("Straight-line distances, from OpenStreetMap. \(weather.isOnline ? "Tap for driving directions." : "No connection, so a tap shows the car park on the map.") Check signs and access when you arrive.").font(.footnote).foregroundStyle(Color.quiet)
        }
    }

    private var nearby: some View {
        Block(title: "Nearby hills") {
            ForEach(atlas.nearestPeaks(to: peak.coordinate, count: 5, excluding: peak.id), id: \.peak.id) { n in
                NavigationLink(value: n.peak) {
                    HStack {
                        Text(n.peak.name).foregroundStyle(Color.ink)
                        Spacer()
                        Text("\(prefs.measure.distance(n.distance)) \(Angle360.compassPoint(Geo.bearing(peak.coordinate, n.peak.coordinate)))").monospacedDigit().foregroundStyle(Color.quiet)
                    }
                    .frame(minHeight: 44)
                }
            }
        }
    }

    private var heights: some View {
        Block(title: "Where the height comes from") {
            VStack(spacing: Gap.small) {
                ForEach(peak.heights, id: \.self) { h in
                    Fact(label: atlas.source(h.source)?.name ?? h.source, value: prefs.units == .metric ? String(format: "%.1f m", h.metres) : prefs.measure.height(h.metres))
                }
            }
            if !peak.discrepancies.isEmpty {
                Notice(level: .caution, text: "Sources disagree by up to \(prefs.measure.height(peak.discrepancies.map { abs($0.difference) }.max() ?? 0)). The first one is used.")
            }
            Text("\(confidence) Checked \(peak.checked).").font(.footnote).foregroundStyle(Color.quiet)
        }
    }

    private var confidence: String {
        switch peak.confidence {
        case .high: "High confidence: surveyed or measured on site, and the terrain data agrees."
        case .medium: "Medium confidence: the terrain data agrees, but there is no on-site measurement on record."
        case .low: "Low confidence: one source only, or the sources clash."
        }
    }
}

/// Photo licences require the author, licence and source to be shown.
struct PhotoCredit: View {
    let photos: [Library.Photo]
    @Environment(\.openURL) private var open

    var body: some View {
        if let p = photos.first {
            Button { if let u = URL(string: p.page) { open(u) } } label: {
                Text("\(p.title). Photo by \(p.author), \(p.licence).").font(.footnote).foregroundStyle(Color.quiet).multilineTextAlignment(.leading)
            }
            .accessibilityHint("Opens the original photo")
        }
    }
}

struct WeatherBlock: View {
    let peak: Peak
    @Environment(WeatherDesk.self) private var weather
    @Environment(Prefs.self) private var prefs

    var body: some View {
        Block(title: "Summit weather") {
            if let f = weather.forecasts[peak.id] {
                let now = Date.now
                if let h = f.hour(at: now) {
                    StatGrid(items: [("Feels like", temp(h.feelsLike)), ("Wind", h.wind.map(prefs.measure.wind) ?? "Not given"), ("Gusts", h.gust.map(prefs.measure.wind) ?? "Not given"),
                                     ("Wind from", h.windFrom.map(Angle360.compassPoint) ?? "Not given"), ("Rain this hour", h.rain.map { String(format: "%.1f mm", $0) } ?? "Not given"),
                                     ("Visibility", h.visibility.map(prefs.measure.distance) ?? "Not given"), ("Temperature", temp(h.temperature)),
                                     ("Cloud", h.cloud.map { "\(Int($0))%" } ?? "Not given"), ("Freezing level", h.freezingLevel.map(prefs.measure.height) ?? "Not given")])
                    ForEach(MountainForecast.concerns(h, height: peak.height), id: \.self) { Notice(level: .caution, text: $0) }
                    hours(f, now)
                } else {
                    Notice(level: .caution, text: "The saved forecast is too old to use.")
                }
                Text((f.isStale(at: now) ? "Saved forecast, not live. " : "") + "Forecast for \(prefs.measure.height(peak.height)), fetched \(f.fetched.formatted(date: .abbreviated, time: .shortened)). Open-Meteo.")
                    .font(.footnote).foregroundStyle(f.isStale(at: now) ? Color.caution : Color.quiet)
            } else if weather.loading.contains(peak.id) {
                ProgressView()
            } else {
                Text("No forecast. It needs a connection.").foregroundStyle(Color.quiet)
            }
            if weather.failed.contains(peak.id) {
                Button("Try again") { Task { await weather.refresh(peak, force: true) } }.frame(minHeight: 44)
            }
        }
        .task { await weather.refresh(peak) }
    }

    private func temp(_ c: Double?) -> String { c.map { "\(Int($0.rounded()))°C" } ?? "Not given" }

    private func hours(_ f: MountainForecast, _ now: Date) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: Gap.large) {
                ForEach(f.hours.filter { $0.time > now && $0.time < now.addingTimeInterval(36 * 3600) }.enumerated().filter { $0.offset % 3 == 0 }.map(\.element)) { h in
                    VStack(alignment: .leading, spacing: Gap.hair) {
                        Text(h.time.formatted(.dateTime.weekday(.abbreviated).hour())).font(.footnote).foregroundStyle(Color.quiet)
                        Text(temp(h.feelsLike)).font(.headline).foregroundStyle(Color.ink)
                        Text("Gusts \(h.gust.map(prefs.measure.wind) ?? "?")").font(.footnote).foregroundStyle(Color.ink)
                        Text("Rain \(h.rain.map { String(format: "%.1f mm", $0) } ?? "?")").font(.footnote).foregroundStyle(Color.ink)
                    }
                    .monospacedDigit()
                }
            }
        }
    }
}
