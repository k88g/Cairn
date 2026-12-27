import Foundation
#if canImport(FoundationXML)
import FoundationXML
#endif

/// A forecast for one exact place and height, with the time it was fetched kept alongside.
public struct MountainForecast: Codable, Sendable, Equatable {
    public struct Hour: Codable, Sendable, Equatable, Identifiable {
        public var time: Date
        public var temperature, feelsLike: Double?
        /// Metres a second.
        public var wind, gust: Double?
        /// Degrees the wind blows from.
        public var windFrom: Double?
        public var rain, rainChance: Double?
        public var visibility, cloud, lowCloud, freezingLevel: Double?
        public var id: Date { time }
    }

    public var hours: [Hour]
    public var elevation: Double
    public var fetched: Date

    /// Weather changes too fast on a hill for an old forecast to be shown as current.
    public func isStale(at now: Date) -> Bool { now.timeIntervalSince(fetched) > 3 * 3600 }

    public func hour(at now: Date) -> Hour? {
        hours.min { abs($0.time.timeIntervalSince(now)) < abs($1.time.timeIntervalSince(now)) }.flatMap { abs($0.time.timeIntervalSince(now)) <= 3600 ? $0 : nil }
    }

    /// Asks for the forecast at the summit's own height, not the valley's.
    public static func url(_ c: Coordinate, elevation: Double) -> URL { url([(c, elevation)]) }

    /// One request for several summits. The answers come back in the same order.
    public static func url(_ places: [(at: Coordinate, height: Double)]) -> URL {
        func list(_ f: ((at: Coordinate, height: Double)) -> String) -> String { places.map(f).joined(separator: ",") }
        var u = URLComponents(string: "https://api.open-meteo.com/v1/forecast")!
        u.queryItems = [
            .init(name: "latitude", value: list { String(format: "%.4f", $0.at.lat) }), .init(name: "longitude", value: list { String(format: "%.4f", $0.at.lon) }),
            .init(name: "elevation", value: list { String(Int($0.height)) }),
            .init(name: "hourly", value: "temperature_2m,apparent_temperature,wind_speed_10m,wind_gusts_10m,wind_direction_10m,precipitation,precipitation_probability,visibility,cloud_cover,cloud_cover_low,freezing_level_height"),
            .init(name: "forecast_days", value: "3"), .init(name: "wind_speed_unit", value: "ms"),
            .init(name: "timeformat", value: "unixtime"), .init(name: "timezone", value: "GMT"),
        ]
        return u.url!
    }

    private struct Reply: Decodable {
        struct H: Decodable {
            let time: [Double]
            let temperature_2m, apparent_temperature, wind_speed_10m, wind_gusts_10m, wind_direction_10m, precipitation, precipitation_probability, visibility, cloud_cover, cloud_cover_low, freezing_level_height: [Double?]?
        }
        let elevation: Double
        let hourly: H
    }

    public init(json: Data, fetched: Date) throws { self.init(try JSONDecoder().decode(Reply.self, from: json), fetched) }

    /// Reads the answer for several summits. The service sends a plain object when only one was asked for.
    public static func list(json: Data, fetched: Date) throws -> [MountainForecast] {
        if let many = try? JSONDecoder().decode([Reply].self, from: json) { return many.map { Self($0, fetched) } }
        return [try Self(json: json, fetched: fetched)]
    }

    private init(_ r: Reply, _ fetched: Date) {
        let h = r.hourly
        func at(_ a: [Double?]?, _ i: Int) -> Double? { a.flatMap { i < $0.count ? $0[i] : nil } }
        hours = h.time.indices.map { i in
            Hour(time: Date(timeIntervalSince1970: h.time[i]), temperature: at(h.temperature_2m, i), feelsLike: at(h.apparent_temperature, i),
                 wind: at(h.wind_speed_10m, i), gust: at(h.wind_gusts_10m, i), windFrom: at(h.wind_direction_10m, i), rain: at(h.precipitation, i),
                 rainChance: at(h.precipitation_probability, i), visibility: at(h.visibility, i), cloud: at(h.cloud_cover, i),
                 lowCloud: at(h.cloud_cover_low, i), freezingLevel: at(h.freezing_level_height, i))
        }
        elevation = r.elevation
        self.fetched = fetched
    }

    /// Plain warnings about what the forecast means on a hill. Empty does not mean safe.
    public static func concerns(_ h: Hour, height: Double) -> [String] {
        var out: [String] = []
        if let g = h.gust {
            if g >= 22 { out.append("Gusts strong enough to knock you over") } else if g >= 15 { out.append("Gusts will make walking difficult on ridges") }
        }
        if let v = h.visibility, v < 1000 { out.append("Poor visibility, navigation will be difficult") }
        if let f = h.feelsLike, f <= -5 { out.append("Feels like \(Int(f.rounded()))°C with wind chill") }
        if let z = h.freezingLevel, z < height { out.append("Freezing level is below the summit, so expect ice") }
        if let r = h.rain, r >= 2 { out.append("Heavy rain, streams may rise") }
        return out
    }
}

/// Met Office warnings for Northern Ireland, from its public feed.
public struct WeatherWarning: Codable, Sendable, Equatable, Identifiable {
    public var title: String, details: String
    public var link: String?
    public var id: String { title + details }

    public static let feed = URL(string: "https://www.metoffice.gov.uk/public/data/PWSCache/WarningsRSS/Region/ni")!

    /// Nil when the feed could not be read. That must never be shown as "no warnings".
    public static func read(_ data: Data) -> [WeatherWarning]? {
        let d = Feed(), p = XMLParser(data: data)
        p.delegate = d
        return p.parse() && d.isFeed ? d.items : nil
    }

    private final class Feed: NSObject, XMLParserDelegate {
        var items: [WeatherWarning] = [], isFeed = false
        private var current: WeatherWarning?, text = ""

        func parser(_ parser: XMLParser, didStartElement e: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            if e == "channel" { isFeed = true }
            if e == "item" { current = WeatherWarning(title: "", details: "", link: nil) }
            text = ""
        }

        func parser(_ parser: XMLParser, foundCharacters s: String) { text += s }

        func parser(_ parser: XMLParser, didEndElement e: String, namespaceURI: String?, qualifiedName: String?) {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            switch e {
            case "title": current?.title = t
            case "description": current?.details = t
            case "link": current?.link = t
            case "item":
                if let c = current { items.append(c) }
                current = nil
            default: break
            }
        }
    }
}
