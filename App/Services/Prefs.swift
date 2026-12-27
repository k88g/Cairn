import CairnCore
import Foundation
import Observation
import SwiftUI

/// Choices from the Settings screen, kept on the phone.
@MainActor @Observable
final class Prefs {
    enum Appearance: String, CaseIterable { case system = "Automatic", light = "Light", dark = "Dark" }

    var units: UnitSystem { didSet { save("units", units.rawValue) } }
    var appearance: Appearance { didSet { save("appearance", appearance.rawValue) } }
    /// Bearings for a paper map use grid or true north. A hand compass uses magnetic.
    var magneticNorth: Bool { didSet { save("magnetic", magneticNorth) } }
    var keepAwake: Bool { didSet { save("awake", keepAwake) } }
    var showTops: Bool { didSet { save("tops", showTops) } }
    var acceptedSafety: Bool { didSet { save("safety", acceptedSafety) } }

    var measure: Measure { Measure(units) }
    var scheme: ColorScheme? { appearance == .system ? nil : appearance == .light ? .light : .dark }

    init() {
        let d = UserDefaults.standard
        units = UnitSystem(rawValue: d.string(forKey: "units") ?? "") ?? .metric
        appearance = Appearance(rawValue: d.string(forKey: "appearance") ?? "") ?? .system
        magneticNorth = d.bool(forKey: "magnetic")
        keepAwake = d.object(forKey: "awake") as? Bool ?? true
        showTops = d.object(forKey: "tops") as? Bool ?? true
        acceptedSafety = d.bool(forKey: "safety")
    }

    private func save(_ key: String, _ value: Any) { UserDefaults.standard.set(value, forKey: key) }
}
