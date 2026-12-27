import CairnCore
import Observation
import SwiftData
import SwiftUI

@main
struct CairnApp: App {
    @State private var library = Library()
    @State private var prefs = Prefs()
    @State private var weather = WeatherDesk()
    @State private var desk = Desk()
    @State private var offline = OfflineDesk()
    @State private var locator: Locator
    @State private var session: HikeSession

    init() {
        let l = Locator()
        _locator = State(initialValue: l)
        _session = State(initialValue: HikeSession(locator: l))
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(library).environment(prefs).environment(weather).environment(desk).environment(offline).environment(locator).environment(session)
                .preferredColorScheme(prefs.scheme)
                .tint(Color.accent)
        }
        .modelContainer(for: [SavedRoute.self, SavedHike.self, Favourite.self])
    }
}

/// What the app is showing, shared by the tabs so any screen can hand something to the map.
@MainActor @Observable
final class Desk {
    enum Tab: Hashable { case explore, map, routes, activities, saved }

    var tab = Tab.explore
    var focus: MapFocus?
    var picked: Peak?
    var trail: Trail?
    var plan: Plan?
    var importProblem: String?

    func show(_ p: Peak) {
        picked = p
        trail = nil
        focus = .place(p.coordinate, metres: 3500)
        tab = .map
    }

    func show(_ t: Trail) {
        trail = t
        picked = nil
        focus = .fit(t.line)
        tab = .map
    }

    func startPlan(_ stops: [Waypoint] = []) {
        plan = Plan(stops: stops)
        picked = nil
        trail = nil
        if stops.count > 1 { focus = .fit(stops.map(\.coordinate)) } else if let s = stops.first { focus = .place(s.coordinate, metres: 5000) }
        tab = .map
    }
}

struct RootView: View {
    @Environment(Library.self) private var library
    @Environment(Prefs.self) private var prefs
    @Environment(Desk.self) private var desk
    @Environment(Locator.self) private var locator
    @Environment(HikeSession.self) private var session
    @Environment(OfflineDesk.self) private var offline
    @Environment(\.scenePhase) private var phase
    @Environment(\.modelContext) private var store

    var body: some View {
        @Bindable var desk = desk
        Group {
            switch library.state {
            case .loading:
                ProgressView("Opening the map").frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.paper)
            case let .failed(why):
                ContentUnavailableView("Map data missing", systemImage: "exclamationmark.triangle", description: Text(why))
            case let .ready(c):
                TabView(selection: $desk.tab) {
                    Tab("Explore", systemImage: "mountain.2", value: Desk.Tab.explore) { ExploreScreen(contents: c) }
                    Tab("Map", systemImage: "map", value: Desk.Tab.map) { MapScreen(contents: c) }
                    Tab("Routes", systemImage: "point.topleft.down.to.point.bottomright.curvepath", value: Desk.Tab.routes) { RoutesScreen(contents: c) }
                    Tab("Activities", systemImage: "figure.hiking", value: Desk.Tab.activities) { ActivitiesScreen(contents: c) }
                    Tab("Saved", systemImage: "bookmark", value: Desk.Tab.saved) { SavedScreen(contents: c) }
                }
                .onAppear { session.use(c.terrain) }
            }
        }
        .task { if library.contents == nil { await library.load() } }
        .onChange(of: phase) { _, now in
            if now == .active { if desk.tab == .map || session.isActive { locator.start() } } else if now == .background { locator.rest() }
        }
        .onChange(of: stayAwake) { _, on in UIApplication.shared.isIdleTimerDisabled = on }
        .onOpenURL { url in importGPX(url) }
        .alert("Could not open the file", isPresented: Binding(get: { desk.importProblem != nil }, set: { if !$0 { desk.importProblem = nil } })) {
            Button("OK") {}
        } message: { Text(desk.importProblem ?? "") }
        .fullScreenCover(isPresented: Binding(get: { !prefs.acceptedSafety }, set: { _ in })) { SafetyIntro() }
    }

    private var stayAwake: Bool { (session.recorder.phase == .recording && prefs.keepAwake) || offline.isWorking }

    private func importGPX(_ url: URL) {
        do {
            let r = try SavedRoute.read(url)
            store.insert(r)
            desk.show(r.trail)
        } catch { desk.importProblem = error.localizedDescription }
    }
}

extension SavedRoute {
    /// Reads a GPX file chosen by the user. Its line is used exactly as it is.
    static func read(_ url: URL) throws -> SavedRoute {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let t = try GPX.read(Data(contentsOf: url), fallbackName: url.deletingPathExtension().lastPathComponent)
        return SavedRoute(name: t.name, origin: "Imported", line: t.coordinates, stops: t.waypoints, followsPaths: true)
    }
}
