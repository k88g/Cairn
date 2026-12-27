import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

public struct GPXTrack: Sendable, Equatable {
    public struct Point: Sendable, Equatable {
        public var coordinate: Coordinate
        public var height: Double?
        public var time: Date?

        public init(_ coordinate: Coordinate, height: Double? = nil, time: Date? = nil) {
            self.coordinate = coordinate
            self.height = height
            self.time = time
        }
    }

    public var name: String
    public var segments: [[Point]]
    public var waypoints: [Waypoint]

    public init(name: String, segments: [[Point]], waypoints: [Waypoint] = []) {
        self.name = name
        self.segments = segments
        self.waypoints = waypoints
    }

    public var coordinates: [Coordinate] { segments.flatMap { $0.map(\.coordinate) } }
}

public enum GPX {
    public enum Problem: Error, Equatable, LocalizedError {
        case unreadable, empty

        public var errorDescription: String? {
            self == .empty ? "This file has no track or route in it." : "This is not a readable GPX file."
        }
    }

    public static func read(_ data: Data, fallbackName: String = "Imported route") throws -> GPXTrack {
        let d = Delegate()
        let p = XMLParser(data: data)
        p.delegate = d
        guard p.parse(), d.sawRoot else { throw Problem.unreadable }
        let segs = d.segments.filter { $0.count > 1 }
        guard !segs.isEmpty else { throw Problem.empty }
        return GPXTrack(name: d.name.isEmpty ? fallbackName : d.name, segments: segs, waypoints: d.waypoints)
    }

    public static func write(_ t: GPXTrack) -> String {
        let iso = ISO8601DateFormatter()
        func esc(_ s: String) -> String {
            var o = ""
            for u in s.unicodeScalars {
                switch u {
                case "&": o += "&amp;"
                case "<": o += "&lt;"
                case ">": o += "&gt;"
                case "\"": o += "&quot;"
                default: if u.value >= 32 || u == "\n" || u == "\t" { o.unicodeScalars.append(u) }
                }
            }
            return o
        }
        func num(_ v: Double, _ d: Int) -> String { String(format: "%.\(d)f", v) }
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<gpx version=\"1.1\" creator=\"Cairn\" xmlns=\"http://www.topografix.com/GPX/1/1\">\n"
        s += "<metadata><name>\(esc(t.name))</name></metadata>\n"
        for w in t.waypoints {
            s += "<wpt lat=\"\(num(w.coordinate.lat, 7))\" lon=\"\(num(w.coordinate.lon, 7))\"><name>\(esc(w.name))</name></wpt>\n"
        }
        s += "<trk><name>\(esc(t.name))</name>\n"
        for g in t.segments {
            s += "<trkseg>\n"
            for p in g {
                s += "<trkpt lat=\"\(num(p.coordinate.lat, 7))\" lon=\"\(num(p.coordinate.lon, 7))\">"
                if let h = p.height { s += "<ele>\(num(h, 1))</ele>" }
                if let d = p.time { s += "<time>\(iso.string(from: d))</time>" }
                s += "</trkpt>\n"
            }
            s += "</trkseg>\n"
        }
        return s + "</trk>\n</gpx>\n"
    }

    private final class Delegate: NSObject, XMLParserDelegate {
        var name = "", sawRoot = false
        var segments: [[GPXTrack.Point]] = []
        var waypoints: [Waypoint] = []
        private var text = "", stack: [String] = []
        private var point: GPXTrack.Point?
        private var pointName = ""
        private let iso = ISO8601DateFormatter()
        private let isoFraction: ISO8601DateFormatter = {
            let f = ISO8601DateFormatter()
            f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return f
        }()

        private func bare(_ s: String) -> String { String(s.split(separator: ":").last ?? "") }

        func parser(_ parser: XMLParser, didStartElement el: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
            let e = bare(el)
            stack.append(e)
            text = ""
            switch e {
            case "gpx": sawRoot = true
            case "trkseg", "rte": segments.append([])
            case "trkpt", "rtept", "wpt":
                pointName = ""
                if let la = a["lat"].flatMap(Double.init), let lo = a["lon"].flatMap(Double.init), Coordinate(la, lo).isValid {
                    point = GPXTrack.Point(Coordinate(la, lo))
                } else { point = nil }
            default: break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters s: String) { text += s }

        func parser(_ parser: XMLParser, didEndElement el: String, namespaceURI: String?, qualifiedName: String?) {
            let e = bare(el), t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            stack.removeLast()
            let parent = stack.last ?? ""
            switch e {
            case "ele": point?.height = Double(t)
            case "time" where point != nil: point?.time = iso.date(from: t) ?? isoFraction.date(from: t)
            case "name":
                if ["trkpt", "rtept", "wpt"].contains(parent) { pointName = t }
                else if ["trk", "rte"].contains(parent) || (parent == "metadata" && name.isEmpty) { name = t }
            case "trkpt", "rtept":
                if let p = point {
                    if segments.isEmpty { segments.append([]) }
                    segments[segments.count - 1].append(p)
                    if e == "rtept", !pointName.isEmpty { waypoints.append(Waypoint(name: pointName, coordinate: p.coordinate)) }
                }
                point = nil
            case "wpt":
                if let p = point { waypoints.append(Waypoint(name: pointName.isEmpty ? "Waypoint" : pointName, coordinate: p.coordinate)) }
                point = nil
            default: break
            }
            text = ""
        }
    }
}
