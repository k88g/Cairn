import CairnCore
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

extension UTType { static let gpx = UTType(importedAs: "com.topografix.gpx", conformingTo: .xml) }

struct RouteRow: View {
    let route: MappedRoute
    @Environment(Prefs.self) private var prefs

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(route.name).font(.body.weight(.semibold)).foregroundStyle(Color.ink)
            Text(detail).font(.subheadline).foregroundStyle(Color.quiet).monospacedDigit()
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var detail: String {
        [prefs.measure.distance(route.distance), route.ascent.map { "\(prefs.measure.height($0)) climb" }, route.effort?.rawValue, route.continuous ? nil : "has gaps"].compactMap { $0 }.joined(separator: ", ")
    }
}

struct RoutesScreen: View {
    let contents: Library.Contents
    @Environment(Desk.self) private var desk
    @Environment(\.modelContext) private var store
    @Query(sort: \SavedRoute.created, order: .reverse) private var mine: [SavedRoute]
    @State private var search = ""
    @State private var range = ""
    @State private var length = Length.any
    @State private var importing = false
    @State private var comparing = false

    enum Length: String, CaseIterable {
        case any = "Any length", short = "Under 5 km", medium = "5 to 15 km", long = "Over 15 km"
        func fits(_ m: Double) -> Bool { self == .any || (self == .short ? m < 5000 : self == .medium ? (5000...15_000).contains(m) : m > 15_000) }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if mine.isEmpty { Text("Plan a walk or import a GPX file and it will be kept here.").foregroundStyle(Color.quiet) }
                    ForEach(mine) { r in NavigationLink { TrailScreen(trail: r.trail, contents: contents) } label: { MyRouteRow(route: r) } }
                        .onDelete { $0.map { mine[$0] }.forEach(store.delete) }
                    if mine.count > 1 { Button("Compare my routes") { comparing = true }.frame(minHeight: 44) }
                } header: { Text("My routes") }
                Section {
                    ForEach(found) { r in NavigationLink(value: r) { RouteRow(route: r) } }
                    if found.isEmpty { Text("No routes match.").foregroundStyle(Color.quiet) }
                } header: { Text("Mapped routes (\(found.count))") } footer: {
                    Text("From OpenStreetMap, checked for gaps and measured against terrain data. They have not been walked to check them.")
                }
            }
            .listStyle(.plain)
            .navigationTitle("Routes")
            .searchable(text: $search, prompt: "Route name")
            .atlasDestinations(contents)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu("Filter", systemImage: range.isEmpty && length == .any ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill") {
                        Picker("Area", selection: $range) {
                            Text("All areas").tag("")
                            ForEach(contents.atlas.ranges) { Text($0.name).tag($0.id) }
                        }
                        Picker("Length", selection: $length) { ForEach(Length.allCases, id: \.self) { Text($0.rawValue) } }
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button("Import GPX", systemImage: "square.and.arrow.down") { importing = true }
                    Button("Plan a walk", systemImage: "plus") { desk.startPlan() }
                }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.gpx, .xml]) { r in
                do { store.insert(try SavedRoute.read(try r.get())) } catch { desk.importProblem = error.localizedDescription }
            }
            .sheet(isPresented: $comparing) { CompareScreen(routes: mine, contents: contents) }
        }
    }

    private var found: [MappedRoute] {
        contents.atlas.routes.filter { (range.isEmpty || $0.range == range) && length.fits($0.distance) && (search.isEmpty || $0.name.localizedStandardContains(search)) }
    }
}

struct MyRouteRow: View {
    let route: SavedRoute
    @Environment(Prefs.self) private var prefs

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(route.name).font(.body.weight(.semibold)).foregroundStyle(Color.ink)
            Text("\(prefs.measure.distance(RouteLine(route.coordinates).length)), \(route.origin.lowercased())").font(.subheadline).foregroundStyle(Color.quiet).monospacedDigit()
        }
        .frame(minHeight: 44)
    }
}

/// Routes side by side.
struct CompareScreen: View {
    let routes: [SavedRoute]
    let contents: Library.Contents
    @Environment(Prefs.self) private var prefs
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                Grid(alignment: .trailing, horizontalSpacing: Gap.base, verticalSpacing: Gap.medium) {
                    GridRow { Text("Route").gridColumnAlignment(.leading); Text("Distance"); Text("Climb"); Text("Time") }.font(.footnote).foregroundStyle(Color.quiet)
                    ForEach(routes) { r in
                        let line = RouteLine(r.coordinates), p = ElevationProfile(line, terrain: contents.terrain)
                        Divider()
                        GridRow {
                            Text(r.name).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                            Text(prefs.measure.distance(line.length))
                            Text(p.map { prefs.measure.height($0.ascent) } ?? "No data")
                            Text(p.map { Measure.duration(WalkingTime.seconds(distance: line.length, ascent: $0.ascent)) } ?? "No data")
                        }
                        .font(.subheadline).monospacedDigit().foregroundStyle(Color.ink)
                    }
                }
                .padding(Gap.base)
            }
            .background(Color.paper)
            .navigationTitle("Compare").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}
