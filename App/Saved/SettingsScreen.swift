import CairnCore
import SwiftUI

struct SettingsScreen: View {
    let contents: Library.Contents
    @Environment(Prefs.self) private var prefs
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var open

    var body: some View {
        @Bindable var prefs = prefs
        NavigationStack {
            Form {
                Section("Measurements") {
                    Picker("Units", selection: $prefs.units) { ForEach(UnitSystem.allCases, id: \.self) { Text($0.rawValue) } }
                }
                Section {
                    Picker("Bearings from", selection: $prefs.magneticNorth) { Text("True north").tag(false); Text("Magnetic north").tag(true) }
                } header: { Text("Compass") } footer: { Text("Use magnetic to match a hand-held compass.") }
                Section("Map") {
                    Toggle("Show minor tops", isOn: $prefs.showTops)
                    Picker("Appearance", selection: $prefs.appearance) { ForEach(Prefs.Appearance.allCases, id: \.self) { Text($0.rawValue) } }
                }
                Section {
                    Toggle("Keep the screen on while recording", isOn: $prefs.keepAwake)
                } footer: { Text("Turn this off to save battery. Recording carries on with the screen off.") }
                Section {
                    Button("Location access") { if let u = URL(string: UIApplication.openSettingsURLString) { open(u) } }
                } header: { Text("Privacy") } footer: {
                    Text("Your position, hikes and routes stay on this phone. Forecasts are requested for mountains, never for where you are. Satellite pictures come from Apple, which sees the area you look at.")
                }
                Section("Help and data") {
                    NavigationLink("Emergency information") { EmergencyDetails(contents: contents) }
                    NavigationLink("Offline maps") { OfflineScreen(contents: contents) }
                    NavigationLink("Sources and licences") { SourcesScreen(contents: contents) }
                }
            }
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
    }
}

struct SourcesScreen: View {
    let contents: Library.Contents

    var body: some View {
        List {
            ForEach(contents.atlas.sources) { s in
                if let u = URL(string: s.url) {
                    Link(destination: u) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.name).foregroundStyle(Color.ink)
                            Text("\(s.use). \(s.licence).").font(.subheadline).foregroundStyle(Color.quiet)
                        }
                    }
                }
            }
            Section {
                Text("Weather by Open-Meteo.com (CC BY 4.0). Warnings from the Met Office, Crown copyright. Contains public sector information licensed under the Open Government Licence v3.0.").font(.subheadline).foregroundStyle(Color.quiet)
                Text("Mountain data checked \(contents.atlas.checked).").font(.subheadline).foregroundStyle(Color.quiet)
            }
            Section("Photos") {
                ForEach(contents.photos.values.flatMap { $0 }.sorted { $0.title < $1.title }) { p in
                    if let u = URL(string: p.page) { Link("\(p.title), \(p.author), \(p.licence)", destination: u).font(.footnote) }
                }
            }
        }
        .navigationTitle("Sources")
    }
}
