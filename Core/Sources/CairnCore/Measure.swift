import Foundation

public enum UnitSystem: String, Codable, Sendable, CaseIterable { case metric = "Metric", imperial = "Imperial" }

/// Turns measurements into text. Metres in, words out.
public struct Measure: Sendable, Equatable {
    public var units: UnitSystem
    public init(_ units: UnitSystem = .metric) { self.units = units }

    private func f(_ v: Double, _ d: Int) -> String { String(format: "%.\(d)f", v) }

    public func distance(_ m: Double) -> String {
        if units == .metric { return m < 995 ? "\(Int((m / 5).rounded() * 5)) m" : m < 99_950 ? "\(f(m / 1000, 1)) km" : "\(Int(m / 1000)) km" }
        let mi = m / 1609.344
        return mi < 0.19 ? "\(Int((m / 0.9144 / 5).rounded() * 5)) yd" : "\(f(mi, 1)) mi"
    }

    public func height(_ m: Double) -> String { units == .metric ? "\(Int(m.rounded())) m" : "\(Int((m / 0.3048).rounded())) ft" }
    public func speed(_ ms: Double) -> String { units == .metric ? "\(f(ms * 3.6, 1)) km/h" : "\(f(ms * 2.236936, 1)) mph" }
    public func wind(_ ms: Double) -> String { "\(Int((ms * 2.236936).rounded())) mph" }

    public static func degrees(_ d: Double) -> String { "\(Int(Angle360.wrap(d).rounded()) % 360)°" }

    public static func duration(_ s: Double) -> String {
        let m = Int((s / 60).rounded())
        return m < 60 ? "\(m) min" : "\(m / 60) h \(m % 60) min"
    }

    public static func clock(_ s: Double) -> String {
        let t = Int(max(0, s))
        return String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60)
    }
}
