import CairnCore
import SwiftUI

/// Colours from the Forest preset in the design notes. Named by job, never by colour.
extension Color {
    static let paper = Color(day: 0xF6F9F5, night: 0x101712)
    static let panel = Color(day: 0xE9F0E8, night: 0x19221B)
    static let hairline = Color(day: 0xCCD8CB, night: 0x2F3D32)
    static let ink = Color(day: 0x18241B, night: 0xE3ECE3)
    static let quiet = Color(day: 0x54634F, night: 0x9CAD9E)
    static let accent = Color(day: 0x1D6B41, night: 0x74C894)
    static let onAccent = Color(day: 0xFFFFFF, night: 0x101712)
    static let good = Color(day: 0x1B6E3A, night: 0x6FCF8E)
    static let caution = Color(day: 0x855300, night: 0xF0B84A)
    static let danger = Color(day: 0xB3261E, night: 0xFF8A80)
    /// Only for the line being followed and the way to the destination.
    static let route = Color(day: 0xC7401B, night: 0xFF8557)

    init(day: UInt32, night: UInt32) {
        self.init(uiColor: UIColor { UIColor(hex: $0.userInterfaceStyle == .dark ? night : day) })
    }
}

extension UIColor {
    convenience init(hex: UInt32, alpha: Double = 1) {
        self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: alpha)
    }
}

/// Fixed spacing steps from the design notes.
enum Gap {
    static let hair = 4.0, small = 8.0, medium = 12.0, base = 16.0, large = 24.0, huge = 32.0
    /// Big enough to hit with cold hands or gloves.
    static let touch = 52.0
    static let corner = 14.0
}

/// Opening 200 ms, closing 120 ms: things leave faster than they arrive.
extension Animation {
    static let arrive = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.2)
    static let leave = Animation.easeIn(duration: 0.12)
}

struct MainButton: ButtonStyle {
    var tint = Color.accent
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Color.onAccent)
            .frame(maxWidth: .infinity, minHeight: Gap.touch)
            .background(tint.opacity(enabled ? (configuration.isPressed ? 0.8 : 1) : 0.4), in: RoundedRectangle(cornerRadius: Gap.corner))
    }
}

struct QuietButton: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Color.accent)
            .frame(maxWidth: .infinity, minHeight: Gap.touch)
            .background(Color.panel.opacity(configuration.isPressed ? 0.6 : 1), in: RoundedRectangle(cornerRadius: Gap.corner))
    }
}

/// A round map control. Solid, because see-through controls are hard to read over a map in sunlight.
struct MapButton: View {
    let symbol: String
    let label: String
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .semibold))
                .foregroundStyle(active ? Color.onAccent : Color.ink)
                .frame(width: 48, height: 48)
                .background(active ? Color.accent : Color.paper, in: Circle())
                .overlay(Circle().strokeBorder(Color.hairline))
        }
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }
}

/// One measurement: the number is what you read, the label sits under it.
struct Stat: View {
    let label: String
    let value: String
    var big = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(big ? .title.weight(.semibold) : .title3.weight(.semibold)).monospacedDigit().foregroundStyle(Color.ink)
                .lineLimit(1).minimumScaleFactor(0.6)
            Text(label).font(.footnote).foregroundStyle(Color.quiet).lineLimit(1).minimumScaleFactor(0.8)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct StatGrid: View {
    let items: [(label: String, value: String)]
    var columns = 3

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), alignment: .leading), count: columns), alignment: .leading, spacing: Gap.base) {
            ForEach(Array(items.enumerated()), id: \.offset) { Stat(label: $0.element.label, value: $0.element.value) }
        }
    }
}

/// A short notice with a symbol and words, so meaning never rests on colour alone.
struct Notice: View {
    enum Level { case info, caution, danger }
    let level: Level
    let text: String

    var body: some View {
        Label {
            Text(text).font(.subheadline).foregroundStyle(Color.ink).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: level == .info ? "info.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(level == .danger ? Color.danger : level == .caution ? Color.caution : Color.quiet)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A titled block on a detail page. Blocks are split by space, not boxes inside boxes.
struct Block<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Gap.medium) {
            Text(title).font(.title3.weight(.semibold)).foregroundStyle(Color.ink).accessibilityAddTraits(.isHeader)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Label on the left line, value on the right line.
struct Fact: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(Color.quiet)
            Spacer(minLength: Gap.base)
            Text(value).foregroundStyle(Color.ink).monospacedDigit().multilineTextAlignment(.trailing).textSelection(.enabled)
        }
        .font(.subheadline)
        .accessibilityElement(children: .combine)
    }
}
