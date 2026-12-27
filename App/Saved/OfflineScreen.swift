import CairnCore
import SwiftUI
import UniformTypeIdentifiers
/// What works without signal, and how detailed it is where.
struct OfflineScreen: View {
    let contents: Library.Contents
    @Environment(WeatherDesk.self) private var weather
    @Environment(OfflineDesk.self) private var offline
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    @State private var adding = false
    @State private var note: String?
    @State private var packs = TerrainPacks.imported()

    var body: some View {
        List {
            Section {
                switch offline.step {
                case .idle:
                    if offline.mapReady { Label("The whole map is ready", systemImage: "checkmark.circle.fill").foregroundStyle(Color.good).frame(minHeight: 44) }
                    Button(offline.mapReady ? "Update the forecasts" : "Download everything", systemImage: "arrow.down.circle.fill") {
                        offline.start(contents, weather: weather, night: scheme == .dark, scale: scale)
                    }
                    .buttonStyle(MainButton())
                case let .map(done): working("Drawing the map", done)
                case let .weather(done): working("Fetching forecasts", done)
                }
                if let p = offline.problem { Notice(level: .caution, text: p) }
                if offline.bytes > 0, !offline.isWorking {
                    Button("Remove the drawn map (\(ByteCountFormatter.string(fromByteCount: offline.bytes, countStyle: .file)))", role: .destructive) {
                        Task { await offline.remove(contents.tiles, night: scheme == .dark) }
                    }.frame(minHeight: 44)
                }
            } header: { Text("Before you go") } footer: {
                Text("Draws the topographic map ahead of time so it opens at once, and saves the forecast for every mountain. Keep Cairn open until it finishes. You can stop and carry on later.")
            }
            Section {
                Fact(label: "Connection", value: weather.isOnline ? "Online" : "Offline")
                Fact(label: "Map of Northern Ireland", value: "On this phone")
                Fact(label: "Mountains, routes and photos", value: "On this phone")
                Fact(label: "Compass, GPS and route planning", value: "Work offline")
                Fact(label: "Satellite view", value: "Offline map takes over")
                Fact(label: "Forecasts", value: "Last saved, with its time")
            } footer: { Text("The map data comes with the app, so it works even without the download above. Only new forecasts, new warnings, satellite pictures and driving directions need a connection.") }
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
        .task(id: scheme) { await offline.check(contents.tiles, night: scheme == .dark) }
        .fileImporter(isPresented: $adding, allowedContentTypes: [.data]) { r in
            do { try TerrainPacks.add(try r.get()); packs = TerrainPacks.imported(); note = "Added. It will be used next time the app opens." } catch { note = "That file is not a terrain pack." }
        }
    }

    private func working(_ what: String, _ done: Double) -> some View {
        VStack(alignment: .leading, spacing: Gap.medium) {
            ProgressView(value: done) { Text("\(what), \(Int(done * 100))%").foregroundStyle(Color.ink).monospacedDigit() }
            Button("Stop") { offline.stop() }.buttonStyle(QuietButton())
        }
        .padding(.vertical, Gap.small)
    }

    private func title(_ n: String) -> String { n == "ni50" ? "All of Northern Ireland" : n == "mourne10" ? "Mournes and Slieve Gullion, detailed" : n }
}
