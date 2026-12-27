import CairnCore
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

struct SavedScreen: View {
    let contents: Library.Contents
    @Environment(\.modelContext) private var store
    @Query(sort: \Favourite.added, order: .reverse) private var favourites: [Favourite]
    @Query(sort: \SavedRoute.created, order: .reverse) private var routes: [SavedRoute]
    @State private var showSettings = false

    var body: some View {
        NavigationStack {
            List {
                Section("Mountains") {
                    if favourites.isEmpty { Text("Tap the bookmark on a mountain to keep it here.").foregroundStyle(Color.quiet) }
                    ForEach(favourites) { f in
                        if let p = contents.atlas.peak(f.peakID) { NavigationLink(value: p) { PeakRow(peak: p, contents: contents, showsRange: true) } }
                    }
                    .onDelete { $0.map { favourites[$0] }.forEach(store.delete) }
                }
                Section("Routes") {
                    if routes.isEmpty { Text("Routes you plan or import are kept here.").foregroundStyle(Color.quiet) }
                    ForEach(routes) { r in NavigationLink { TrailScreen(trail: r.trail, contents: contents) } label: { MyRouteRow(route: r) } }
                }
                Section { NavigationLink("Offline maps") { OfflineScreen(contents: contents) }.frame(minHeight: 44) }
            }
            .listStyle(.plain)
            .navigationTitle("Saved")
            .toolbar { Button("Settings", systemImage: "gearshape") { showSettings = true } }
            .sheet(isPresented: $showSettings) { SettingsScreen(contents: contents) }
            .atlasDestinations(contents)
        }
    }
}

/// What works without signal, and how detailed it is where.
struct OfflineScreen: View {
    let contents: Library.Contents
    @Environment(WeatherDesk.self) private var weather
    @State private var adding = false
    @State private var note: String?
    @State private var packs = TerrainPacks.imported()

    var body: some View {
        List {
            Section {
                Fact(label: "Connection", value: weather.isOnline ? "Online" : "Offline")
                Fact(label: "Map of Northern Ireland", value: "On this phone")
                Fact(label: "Mountains, routes and photos", value: "On this phone")
                Fact(label: "Compass, GPS and route planning", value: "Work offline")
                Fact(label: "Satellite pictures", value: "Need a connection")
                Fact(label: "New forecasts and warnings", value: "Need a connection")
            } footer: { Text("The mountain map comes with the app, so there is nothing to download before a walk. The last forecast for each mountain is kept, with its time.") }
            Section {
                ForEach(contents.terrain.grids, id: \.name) { g in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title(g.name)).foregroundStyle(Color.ink)
                        Text("A height every \(Int(g.cell)) m, \(ByteCountFormatter.string(fromByteCount: Int64(g.byteCount), countStyle: .file))").font(.subheadline).foregroundStyle(Color.quiet)
                    }.frame(minHeight: 44)
                }
                Button("Add a terrain pack") { adding = true }.frame(minHeight: 44)
                ForEach(packs, id: \.self) { p in
                    HStack {
                        Text(p.lastPathComponent)
                        Spacer()
                        Button("Remove", role: .destructive) {
                            do { try TerrainPacks.remove(p); packs = TerrainPacks.imported(); note = "Removed. It stops being used next time the app opens." } catch { note = error.localizedDescription }
                        }
                    }
                }
            } header: { Text("Terrain detail") } footer: {
                Text(note ?? "Outside the Mournes and Slieve Gullion, heights are 50 m apart, so small crags and dips are smoothed out. Finer packs can be made from OSNI's open data and added here.")
            }
        }
        .navigationTitle("Offline maps")
        .fileImporter(isPresented: $adding, allowedContentTypes: [.data]) { r in
            do { try TerrainPacks.add(try r.get()); packs = TerrainPacks.imported(); note = "Added. It will be used next time the app opens." } catch { note = "That file is not a terrain pack." }
        }
    }

    private func title(_ n: String) -> String { n == "ni50" ? "All of Northern Ireland" : n == "mourne10" ? "Mournes and Slieve Gullion, detailed" : n }
}
