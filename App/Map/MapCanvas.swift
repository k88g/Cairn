import CairnCore
import MapKit
import SwiftUI

enum BaseMap: String, CaseIterable, Identifiable {
    case topo = "Topographic", relief = "Terrain", contours = "Contours", satellite = "Satellite"
    var id: String { rawValue }
    var look: MapLook? { self == .topo ? .topo : self == .relief ? .relief : self == .contours ? .contours : nil }
    var symbol: String { self == .topo ? "map" : self == .relief ? "mountain.2" : self == .contours ? "circle.circle" : "globe.europe.africa" }
}

enum Tracking: Equatable { case free, northUp, headingUp }

extension Coordinate {
    var cl: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
    init(_ c: CLLocationCoordinate2D) { self.init(c.latitude, c.longitude) }
}

final class PeakPin: NSObject, MKAnnotation {
    let peak: Peak
    let coordinate: CLLocationCoordinate2D
    var title: String? { peak.name }
    init(_ p: Peak) { peak = p; coordinate = p.coordinate.cl }
}

final class StopPin: NSObject, MKAnnotation {
    let number: Int
    let coordinate: CLLocationCoordinate2D
    init(_ n: Int, _ c: Coordinate) { number = n; coordinate = c.cl }
}

/// A line on the map. Dashed lines are guesses or straight bearings, solid lines are paths.
struct MapLine: Equatable, Identifiable {
    enum Style { case route, bearing, faint, track }
    let id: String
    let points: [Coordinate]
    let style: Style
}

private final class StyledLine: MKPolyline {
    var style = MapLine.Style.route
    var casing = false
}

/// The map itself. MapKit handles gestures and the blue dot. The ground comes from TopoOverlay.
struct MapCanvas: UIViewRepresentable {
    let composer: MapComposer
    var peaks: [Peak] = []
    var lines: [MapLine] = []
    var stops: [Coordinate] = []
    var base = BaseMap.topo
    var night = false
    var showsUser = true
    @Binding var tracking: Tracking
    /// Set to move the map, then cleared.
    @Binding var focus: MapFocus?
    var onPeak: (Peak?) -> Void = { _ in }
    var onTap: ((Coordinate) -> Void)?
    var onHold: ((Coordinate) -> Void)?
    var onMove: ((Coordinate) -> Void)?
    var bottomInset = 0.0

    static let country = MKCoordinateRegion(center: .init(latitude: 54.62, longitude: -6.75), span: .init(latitudeDelta: 1.7, longitudeDelta: 3.0))

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let m = MKMapView()
        m.delegate = context.coordinator
        m.isPitchEnabled = false
        m.showsScale = true
        m.showsCompass = true
        m.pointOfInterestFilter = .excludingAll
        m.cameraBoundary = MKMapView.CameraBoundary(coordinateRegion: Self.country)
        m.cameraZoomRange = MKMapView.CameraZoomRange(minCenterCoordinateDistance: 350, maxCenterCoordinateDistance: 420_000)
        m.region = Self.country
        m.register(PeakView.self, forAnnotationViewWithReuseIdentifier: "peak")
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped))
        tap.delegate = context.coordinator
        tap.cancelsTouchesInView = false
        m.addGestureRecognizer(tap)
        m.addGestureRecognizer(UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.held)))
        return m
    }

    func updateUIView(_ m: MKMapView, context: Context) { context.coordinator.update(m, self) }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate, UIGestureRecognizerDelegate {
        private var parent: MapCanvas
        private var tiles: TopoOverlay?
        private var shownBase: BaseMap?
        private var shownPeaks: Set<String> = []
        private var shownLines: [MapLine] = []
        private var shownStops: [Coordinate] = []

        init(_ p: MapCanvas) { parent = p }

        func update(_ m: MKMapView, _ p: MapCanvas) {
            parent = p
            if m.showsUserLocation != p.showsUser { m.showsUserLocation = p.showsUser }
            if m.layoutMargins.bottom != p.bottomInset { m.layoutMargins.bottom = p.bottomInset }
            if shownBase != p.base || tiles.map({ $0.night != p.night }) ?? false { swapBase(m) }

            let want = Set(p.peaks.map(\.id))
            if want != shownPeaks {
                m.removeAnnotations(m.annotations.filter { ($0 as? PeakPin).map { !want.contains($0.peak.id) } ?? false })
                m.addAnnotations(p.peaks.filter { !shownPeaks.contains($0.id) }.map(PeakPin.init))
                shownPeaks = want
            }
            if p.lines != shownLines {
                m.removeOverlays(m.overlays.filter { $0 is StyledLine })
                for l in p.lines where l.points.count > 1 {
                    for casing in [true, false] where !(casing && l.style == .bearing) {
                        var c = l.points.map(\.cl)
                        let o = StyledLine(coordinates: &c, count: c.count)
                        o.style = l.style
                        o.casing = casing
                        m.addOverlay(o, level: .aboveLabels)
                    }
                }
                shownLines = p.lines
            }
            if p.stops != shownStops {
                m.removeAnnotations(m.annotations.filter { $0 is StopPin })
                m.addAnnotations(p.stops.enumerated().map { StopPin($0.offset + 1, $0.element) })
                shownStops = p.stops
            }
            if let f = p.focus {
                if m.bounds.isEmpty {
                    // Not laid out yet. Moving now would pick a wrong zoom, so try again in a moment.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self, weak m] in
                        guard let self, let m else { return }
                        self.update(m, self.parent)
                    }
                } else {
                    move(m, f)
                    Task { @MainActor in parent.focus = nil }
                }
            }
            let mode: MKUserTrackingMode = p.tracking == .free ? .none : p.tracking == .northUp ? .follow : .followWithHeading
            if m.userTrackingMode != mode { m.setUserTrackingMode(mode, animated: true) }
        }

        private func swapBase(_ m: MKMapView) {
            if let t = tiles { m.removeOverlay(t) }
            tiles = nil
            if let look = parent.base.look {
                m.preferredConfiguration = MKStandardMapConfiguration()
                let t = TopoOverlay(composer: parent.composer, look: look, night: parent.night)
                m.insertOverlay(t, at: 0, level: .aboveLabels)
                tiles = t
            } else {
                m.preferredConfiguration = MKImageryMapConfiguration()
            }
            shownBase = parent.base
        }

        private func move(_ m: MKMapView, _ f: MapFocus) {
            switch f {
            case let .place(c, metres):
                m.setRegion(MKCoordinateRegion(center: c.cl, latitudinalMeters: metres, longitudinalMeters: metres), animated: true)
            case let .fit(points):
                guard let first = points.first else { return }
                var r = MKMapRect(origin: MKMapPoint(first.cl), size: MKMapSize(width: 0, height: 0))
                for p in points { r = r.union(MKMapRect(origin: MKMapPoint(p.cl), size: MKMapSize(width: 1, height: 1))) }
                m.setVisibleMapRect(r, edgePadding: UIEdgeInsets(top: 90, left: 40, bottom: 60 + parent.bottomInset, right: 40), animated: true)
            }
        }

        func mapView(_ m: MKMapView, rendererFor o: any MKOverlay) -> MKOverlayRenderer {
            if let t = o as? MKTileOverlay { return MKTileOverlayRenderer(tileOverlay: t) }
            guard let l = o as? StyledLine else { return MKOverlayRenderer(overlay: o) }
            let r = MKPolylineRenderer(polyline: l)
            r.lineCap = .round
            r.lineJoin = .round
            let night = parent.night
            if l.casing {
                r.strokeColor = UIColor(hex: night ? 0x101712 : 0xFFFFFF, alpha: 0.9)
                r.lineWidth = l.style == .faint ? 4.5 : 8
                return r
            }
            switch l.style {
            case .route: r.strokeColor = UIColor(hex: night ? 0xFF8557 : 0xC7401B); r.lineWidth = 4.5
            case .track: r.strokeColor = UIColor(hex: night ? 0x74C894 : 0x1D6B41); r.lineWidth = 4
            case .faint: r.strokeColor = UIColor(hex: night ? 0x74C894 : 0x1D6B41, alpha: 0.8); r.lineWidth = 2.5
            case .bearing: r.strokeColor = UIColor(hex: night ? 0xFF8557 : 0xC7401B); r.lineWidth = 3; r.lineDashPattern = [2, 8]
            }
            return r
        }

        func mapView(_ m: MKMapView, viewFor a: any MKAnnotation) -> MKAnnotationView? {
            if let p = a as? PeakPin {
                let v = m.dequeueReusableAnnotationView(withIdentifier: "peak", for: p) as? PeakView
                v?.show(p.peak)
                return v
            }
            if let s = a as? StopPin {
                let v = MKMarkerAnnotationView(annotation: s, reuseIdentifier: nil)
                v.glyphText = "\(s.number)"
                v.markerTintColor = UIColor(hex: 0xC7401B)
                v.displayPriority = .required
                v.animatesWhenAdded = true
                return v
            }
            return nil
        }

        func mapView(_ m: MKMapView, didSelect a: any MKAnnotation) {
            guard let p = a as? PeakPin else { return }
            if let tap = parent.onTap { tap(p.peak.coordinate) } else { parent.onPeak(p.peak) }
            m.deselectAnnotation(a, animated: false)
        }

        func mapView(_ m: MKMapView, didChange mode: MKUserTrackingMode, animated: Bool) {
            // Dragging the map stops tracking, and the button must show that.
            let t: Tracking = mode == .none ? .free : mode == .follow ? .northUp : .headingUp
            Task { @MainActor in if parent.tracking != t { parent.tracking = t } }
        }

        func mapViewDidChangeVisibleRegion(_ m: MKMapView) { parent.onMove?(Coordinate(m.centerCoordinate)) }

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let m = g.view as? MKMapView else { return }
            let at = g.location(in: m)
            // Taps on a pin are handled by the pin.
            if m.annotations(in: m.visibleMapRect).contains(where: { a in (a as? PeakPin).flatMap { m.view(for: $0) }.map { $0.frame.contains(at) } ?? false }) { return }
            if let tap = parent.onTap { tap(Coordinate(m.convert(at, toCoordinateFrom: m))) } else { parent.onPeak(nil) }
        }

        @objc func held(_ g: UILongPressGestureRecognizer) {
            guard g.state == .began, let m = g.view as? MKMapView else { return }
            parent.onHold?(Coordinate(m.convert(g.location(in: m), toCoordinateFrom: m)))
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }
    }
}

enum MapFocus: Equatable {
    case place(Coordinate, metres: Double)
    case fit([Coordinate])
}

/// Summit marker: a small triangle with the name and height. Higher summits win when names would overlap.
final class PeakView: MKAnnotationView {
    private let label = UILabel()
    private let mark = UIImageView()

    override init(annotation: (any MKAnnotation)?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        collisionMode = .rectangle
        // Bigger than it looks, so it is easy to tap while walking.
        frame = CGRect(x: 0, y: 0, width: 110, height: 44)
        centerOffset = CGPoint(x: 0, y: 14)
        mark.image = UIImage(systemName: "triangle.fill")
        mark.frame = CGRect(x: 50, y: 2, width: 10, height: 10)
        label.frame = CGRect(x: 0, y: 12, width: 110, height: 30)
        label.numberOfLines = 2
        label.textAlignment = .center
        addSubview(mark)
        addSubview(label)
        isAccessibilityElement = true
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    func show(_ p: Peak) {
        let hill = p.kind == .hill
        displayPriority = MKFeatureDisplayPriority(Float(hill ? 300 + p.height / 850 * 600 : 100 + p.height / 850 * 150))
        mark.tintColor = UIColor(Color.ink)
        mark.alpha = hill ? 1 : 0.6
        let shadow = NSShadow()
        shadow.shadowColor = UIColor(Color.paper)
        shadow.shadowBlurRadius = 3
        let s = NSMutableAttributedString(string: p.name, attributes: [.font: UIFont.systemFont(ofSize: hill ? 12 : 11, weight: hill ? .semibold : .regular), .foregroundColor: UIColor(Color.ink), .shadow: shadow])
        if hill { s.append(NSAttributedString(string: "\n\(Int(p.height.rounded()))", attributes: [.font: UIFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular), .foregroundColor: UIColor(Color.ink), .shadow: shadow])) }
        label.attributedText = s
        accessibilityLabel = "\(p.name), \(Int(p.height.rounded())) metres"
        accessibilityTraits = .button
    }
}
