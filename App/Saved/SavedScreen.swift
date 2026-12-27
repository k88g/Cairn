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
