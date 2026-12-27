import ActivityKit
import CairnCore
import SwiftUI
import WidgetKit

@main
struct CairnWidgets: WidgetBundle {
    var body: some Widget { HikeCardWidget() }
}

/// The hike being recorded, on the Lock Screen and in the Dynamic Island.
struct HikeCardWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: HikeCard.self) { context in
            LockCard(hike: context.state, old: context.isStale)
                .padding(16)
                .activityBackgroundTint(Shade.paper)
                .activitySystemActionForegroundColor(Shade.ink)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { SummitArrow(summit: context.state.summit, old: context.isStale, size: 52) }
                DynamicIslandExpandedRegion(.center) { SummitWords(hike: context.state, old: context.isStale) }
                DynamicIslandExpandedRegion(.bottom) { Figures(hike: context.state) }
            } compactLeading: {
                SummitArrow(summit: context.state.summit, old: context.isStale, size: 22)
            } compactTrailing: {
                Text(context.state.summit?.away ?? context.state.distance).font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(Shade.ink)
            } minimal: {
                SummitArrow(summit: context.state.summit, old: context.isStale, size: 20)
            }
            .keylineTint(Shade.route)
        }
    }
}

/// The app's night colours. The card is always dark, so it reads the same on any wallpaper.
enum Shade {
    static let paper = Color(red: 0.063, green: 0.090, blue: 0.071)
    static let ink = Color(red: 0.890, green: 0.925, blue: 0.890)
    static let quiet = Color(red: 0.612, green: 0.678, blue: 0.620)
    static let accent = Color(red: 0.455, green: 0.784, blue: 0.580)
    static let caution = Color(red: 0.941, green: 0.722, blue: 0.290)
    static let route = Color(red: 1.0, green: 0.522, blue: 0.341)
}

struct LockCard: View {
    let hike: HikeGlance
    let old: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                SummitArrow(summit: hike.summit, old: old, size: 60)
                SummitWords(hike: hike, old: old)
                Spacer(minLength: 0)
            }
            Figures(hike: hike)
        }
    }
}

/// Points to the summit from the way the phone is held. Without a sure compass it becomes a small dial with north at the top.
struct SummitArrow: View {
    let summit: HikeGlance.Summit?
    let old: Bool
    let size: CGFloat

    var body: some View {
        ZStack {
            if let s = summit, s.arrived, !old {
                Image(systemName: "mountain.2.fill").font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(Shade.accent)
            } else if let t = summit?.turn, !old {
                Image(systemName: "location.north.fill").font(.system(size: size * 0.72, weight: .semibold)).foregroundStyle(Shade.route).rotationEffect(.degrees(t))
            } else if let b = summit?.bearing, !old {
                Circle().strokeBorder(Shade.quiet, lineWidth: 1)
                if size > 40 { Text("N").font(.system(size: size * 0.2, weight: .bold)).foregroundStyle(Shade.quiet).offset(y: -size * 0.34) }
                Image(systemName: "arrow.up").font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(Shade.route).rotationEffect(.degrees(b))
            } else {
                Image(systemName: "mountain.2").font(.system(size: size * 0.5)).foregroundStyle(Shade.quiet)
            }
        }
        .frame(width: size, height: size)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(spoken)
    }

    private var spoken: String {
        guard let s = summit, !old else { return "No direction" }
        if s.arrived { return "At \(s.name)" }
        if let t = s.turn { return abs(t) < 10 ? "\(s.name) is straight ahead" : "\(s.name) is \(Int(abs(t))) degrees to the \(t < 0 ? "left" : "right")" }
        return s.bearing.map { "\(s.name) is \(Angle360.compassPoint($0))" } ?? "No direction"
    }
}

struct SummitWords: View {
    let hike: HikeGlance
    let old: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let s = hike.summit {
                Text(s.arrived ? "At the summit" : s.label).font(.footnote).foregroundStyle(Shade.quiet)
                Text(s.name).font(.headline).foregroundStyle(Shade.ink).lineLimit(1).minimumScaleFactor(0.7)
            } else {
                Text(hike.runningSince == nil ? "Hike paused" : "Recording your hike").font(.headline).foregroundStyle(Shade.ink)
            }
            if let line = detail { Text(line.text).font(.footnote.weight(.medium)).monospacedDigit().foregroundStyle(line.warns ? Shade.caution : Shade.ink).lineLimit(1).minimumScaleFactor(0.8) }
        }
    }

    /// One line, most important first.
    private var detail: (text: String, warns: Bool)? {
        if old { return ("Not updating. Open Cairn.", true) }
        if let w = hike.warning { return (w, true) }
        if hike.runningSince == nil { return ("Paused", true) }
        guard let s = hike.summit, let away = s.away, !s.arrived else { return nil }
        return ("\(away) straight line" + (s.bearing.map { ", \(Measure.degrees($0)) \(Angle360.compassPoint($0))" } ?? ""), false)
    }
}

struct Figures: View {
    let hike: HikeGlance

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            cell("Time") { if let s = hike.runningSince { Text(s, style: .timer) } else { Text(hike.time) } }
            cell("Walked") { Text(hike.distance) }
            cell("Climbed") { Text(hike.climb) }
            cell("Height") { Text(hike.height) }
        }
    }

    private func cell<V: View>(_ label: String, @ViewBuilder _ value: () -> V) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            value().font(.subheadline.weight(.semibold)).monospacedDigit().foregroundStyle(Shade.ink).lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(.caption2).foregroundStyle(Shade.quiet)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}