import CairnCore
import SwiftUI

/// A working compass. The dial turns, the top of the phone stays put, and the orange marker is the way to go.
struct CompassDial: View {
    /// Heading in the chosen north, or nil when the phone has none.
    let heading: Double?
    /// Bearing to the destination, in the same north.
    let bearing: Double?
    var size = 240.0
    /// Turns past 360 instead of spinning back, so crossing north looks smooth.
    @State private var turned = 0.0

    var body: some View {
        ZStack {
            Circle().fill(Color.paper)
            Circle().strokeBorder(Color.hairline, lineWidth: 1)
            ZStack {
                ForEach(0..<72, id: \.self) { i in
                    Capsule().fill(i % 18 == 0 ? Color.ink : Color.quiet)
                        .frame(width: i % 6 == 0 ? 2 : 1, height: i % 6 == 0 ? size * 0.06 : size * 0.035)
                        .offset(y: -size * 0.45)
                        .rotationEffect(.degrees(Double(i) * 5))
                }
                ForEach(Array(["N", "E", "S", "W"].enumerated()), id: \.offset) { i, s in
                    Text(s).font(.system(size: size * 0.1, weight: i == 0 ? .bold : .medium)).foregroundStyle(i == 0 ? Color.danger : Color.ink)
                        // Letters stay upright while the dial turns.
                        .rotationEffect(.degrees(turned - Double(i) * 90))
                        .offset(y: -size * 0.33)
                        .rotationEffect(.degrees(Double(i) * 90))
                }
                if let b = bearing {
                    Image(systemName: "arrowtriangle.up.fill").font(.system(size: size * 0.11)).foregroundStyle(Color.route)
                        .offset(y: -size * 0.455)
                        .rotationEffect(.degrees(b))
                }
            }
            .rotationEffect(.degrees(-turned))
            .opacity(heading == nil ? 0.3 : 1)
            // Fixed line: the direction the phone points.
            Capsule().fill(Color.ink).frame(width: 3, height: size * 0.09).offset(y: -size * 0.5)
            VStack(spacing: 0) {
                Text(heading.map(Measure.degrees) ?? "--").font(.system(size: size * 0.17, weight: .semibold)).monospacedDigit().foregroundStyle(Color.ink)
                Text(heading.map(Angle360.compassPoint) ?? "No heading").font(.system(size: max(13, size * 0.065))).foregroundStyle(Color.quiet)
            }
        }
        .frame(width: size, height: size)
        .onChange(of: heading, initial: true) { _, h in
            guard let h else { return }
            withAnimation(.linear(duration: 0.12)) { turned += Angle360.turn(from: turned, to: h) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Compass")
        .accessibilityValue(spoken)
    }

    private var spoken: String {
        guard let h = heading else { return "No heading" }
        guard let b = bearing else { return "\(Int(h)) degrees, \(Angle360.compassPoint(h))" }
        let t = Angle360.turn(from: h, to: b)
        return abs(t) < 10 ? "Destination straight ahead" : "Destination \(Int(abs(t))) degrees to the \(t < 0 ? "left" : "right")"
    }
}

/// Compass and GPS health, in words.
struct SensorNotices: View {
    @Environment(Locator.self) private var locator

    var body: some View {
        TimelineView(.periodic(from: .now, by: 5)) { t in
            VStack(alignment: .leading, spacing: Gap.small) {
                let q = FixQuality(locator.fix, now: t.date)
                if let p = locator.problem { Notice(level: .danger, text: p) }
                if locator.isAllowed, !locator.precise {
                    Notice(level: .danger, text: "Precise Location is off, so your position could be kilometres out.")
                    Button("Allow precise location") { locator.askForPrecise() }.frame(minHeight: 44)
                }
                if locator.isAllowed, !q.isUsable {
                    Notice(level: .caution, text: q == .none ? "Waiting for GPS. A clear view of the sky helps." : q == .stale ? "Your position is old. Do not rely on it." : "Weak GPS, about \(Int(locator.fix?.accuracy ?? 0)) m out.")
                }
                if !locator.hasCompass { Notice(level: .caution, text: "This device has no compass.") }
                if let c = locator.compass, c.quality == .unreliable || c.quality == .poor {
                    Notice(level: .caution, text: c.quality == .unreliable ? "Something magnetic is disturbing the compass. Move away from metal, magnets and phone cases with magnets." : "The compass may be \(Int(c.accuracy))° out. Tilt and turn the phone in a figure of eight.")
                } else if locator.isTilted { Notice(level: .info, text: "Hold the phone flat for a true compass reading.") }
            }
        }
    }
}
