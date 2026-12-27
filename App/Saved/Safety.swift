import CairnCore
import SwiftUI

struct EmergencyScreen: View {
    let contents: Library.Contents
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            EmergencyDetails(contents: contents).toolbar { Button("Done") { dismiss() } }
        }
    }
}

struct EmergencyDetails: View {
    let contents: Library.Contents
    @Environment(Locator.self) private var locator
    @Environment(\.openURL) private var open

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Gap.large) {
                Text("Call 999 or 112. Ask for the Police, then Mountain Rescue.").font(.title2.weight(.bold)).foregroundStyle(Color.ink)
                Button("Call 999", systemImage: "phone.fill") { if let u = URL(string: "tel:999") { open(u) } }.buttonStyle(MainButton(tint: .danger))
                TimelineView(.periodic(from: .now, by: 5)) { t in place(t.date) }
                Block(title: "Tell them") {
                    Text("Your name and phone number.\nThe grid reference above, and what you can see around you.\nWho is hurt and how.\nHow many people are with you.").foregroundStyle(Color.ink).lineSpacing(5)
                }
                Block(title: "No signal") {
                    Text("Try 999 or 112 anyway. The phone can use any network in range. A call may work from higher or more open ground, if it is safe to move.").foregroundStyle(Color.ink)
                    Text("999 also takes texts, but only from phones already registered. To register, text \"register\" to 999 before your walk.").foregroundStyle(Color.ink)
                    Text("Six whistle blasts or torch flashes a minute, then a minute's pause, is the signal for help.").foregroundStyle(Color.ink)
                }
            }
            .padding(Gap.base)
        }
        .background(Color.paper)
        .navigationTitle("Emergency").navigationBarTitleDisplayMode(.inline)
        .onAppear { locator.start() }
    }

    @ViewBuilder private func place(_ now: Date) -> some View {
        Block(title: "Where you are") {
            if let f = locator.fix {
                let g = IrishGrid(f.coordinate).reference() ?? "Outside the grid"
                Text(g).font(.system(size: 40, weight: .bold)).monospacedDigit().foregroundStyle(Color.ink).textSelection(.enabled).minimumScaleFactor(0.6).lineLimit(1)
                VStack(spacing: Gap.small) {
                    Fact(label: "Latitude, longitude", value: String(format: "%.5f, %.5f", f.coordinate.lat, f.coordinate.lon))
                    Fact(label: "Accurate to", value: "\(Int(f.accuracy)) m")
                    Fact(label: "Updated", value: f.time.formatted(date: .omitted, time: .standard))
                    if let p = contents.atlas.nearestPeaks(to: f.coordinate, count: 1).first { Fact(label: "Nearest hill", value: "\(p.peak.name), \(Measure().distance(p.distance))") }
                }
                if !FixQuality(f, now: now).isUsable { Notice(level: .danger, text: "This position is old or vague. Say so when you call.") }
                ShareLink(item: "I need help. Irish Grid \(g), \(String(format: "%.5f, %.5f", f.coordinate.lat, f.coordinate.lon)), accurate to \(Int(f.accuracy)) m at \(f.time.formatted(date: .omitted, time: .shortened)).") { Label("Share my position", systemImage: "square.and.arrow.up") }
                    .buttonStyle(QuietButton())
            } else {
                Notice(level: .danger, text: locator.problem ?? "No GPS position yet. Describe where you started, your route and what you can see.")
            }
        }
    }
}

/// Shown once, before first use.
struct SafetyIntro: View {
    @Environment(Prefs.self) private var prefs
    @Environment(Locator.self) private var locator

    var body: some View {
        VStack(alignment: .leading, spacing: Gap.large) {
            Spacer()
            Text("Cairn helps you find your way. It does not replace a map and compass.").font(.largeTitle.weight(.bold)).foregroundStyle(Color.ink)
            VStack(alignment: .leading, spacing: Gap.base) {
                Text("Phones run flat, get wet and lose GPS. Carry a paper map and a compass, and know how to use them.")
                Text("A route in this app is not a promise that it is safe, open or suitable for you.")
                Text("In an emergency call 999 or 112, ask for the Police, then Mountain Rescue.")
            }
            .font(.body).foregroundStyle(Color.ink)
            Spacer()
            Text("Next, iPhone will ask to use your location. It never leaves your phone.").font(.footnote).foregroundStyle(Color.quiet)
            Button("I understand") { prefs.acceptedSafety = true; locator.start() }.buttonStyle(MainButton())
        }
        .padding(Gap.large)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Color.paper)
    }
}
