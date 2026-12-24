import Foundation

private typealias JSON = [String: Any]

private extension Dictionary where Key == String, Value == Any {
    func object(_ key: String) -> JSON { self[key] as? JSON ?? [:] }
    func rows(_ key: String) -> [JSON] { self[key] as? [JSON] ?? [] }
    func text(_ key: String) -> String? { self[key] as? String }
    func number(_ key: String) -> Double? {
        if let value = self[key] as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() { return value.doubleValue }
        return text(key).flatMap(Double.init)
    }
    func date(_ key: String) -> Date? {
        text(key).flatMap { try? Date($0, strategy: .iso8601) }
    }
    var stationName: String? { text("de") ?? text("en") ?? values.compactMap { $0 as? String }.sorted().first }
}

extension TrainPortal {
    /// Icomera wraps JSON in parentheses, sometimes with a callback name. Never run the script.
    func object(_ data: Data) -> [String: Any]? {
        if let json = try? JSONSerialization.jsonObject(with: data) as? JSON { return json }
        guard self == .icomera || self == .eurostar,
              let match = String(decoding: data, as: UTF8.self).wholeMatch(of: /\s*[\w.]*\(\s*(\{[\s\S]*\})\s*\);?\s*/) else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(match.1.utf8)) as? JSON
    }

    public func status(_ data: Data) -> TrainStatus? {
        if self == .ice { return TrainStatus(json: data) }
        guard let json = object(data) else { return nil }
        let lat: Double?, lon: Double?, kmh: Double?
        switch self {
        case .regional, .ice, .metronom: return nil
        case .railnet:
            let latest = json.object("latestStatus"), gps = latest.object("gpsPosition"), local = json.object("JSON")
            guard local.text("error") == nil || local.text("error") == "none" else { return nil }
            lat = gps.number("latitude") ?? json.number("Latitude") ?? local.number("lat")
            lon = gps.number("longitude") ?? json.number("Longitude") ?? local.number("lon")
            kmh = latest.number("speed") ?? local.number("speed")
        case .cd, .mav:
            lat = json.number("gpsLat")
            lon = json.number("gpsLng")
            kmh = json.number("speed")
        default:
            guard json["success"] as? Bool != false, json.number("fix") != -1 else { return nil }
            if self == .icomera || self == .eurostar {
                guard (json.number("mode") ?? 0) >= 2, json.number("satellites") != 0 else { return nil }
            }
            lat = json.number("latitude")
            lon = json.number("longitude")
            kmh = json.number("speed").map { $0 * 3.6 }
        }
        guard let lat, let lon, (-90...90).contains(lat), (-180...180).contains(lon), lat != 0 || lon != 0 else { return nil }
        return TrainStatus(position: Coordinate(lat: lat, lon: lon), kmh: kmh.flatMap { (0...600).contains($0) ? $0 : nil },
                           now: nil, next: nil, nextIn: nil)
    }

    public func nextStop(_ data: Data, now: Date = .now) -> NextStop? {
        if self == .ice { return NextStop(json: data) }
        guard let json = object(data) else { return nil }
        switch self {
        case .railnet:
            let next = json.object("nextStation")
            let stop = next.text("id").flatMap { id in json.rows("stations").first { $0.text("id") == id } } ?? next
            guard let name = stop.object("name").stationName else { return nil }
            let times = stop.object("arrival")
            let time = times.text("forecast") ?? times.text("scheduled")
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Europe/Vienna")!
            let arrival = time?.wholeMatch(of: /(\d\d?):(\d\d)/).flatMap { match -> Date? in
                guard let hour = Int(match.1), let minute = Int(match.2), hour < 24, minute < 60 else { return nil }
                return calendar.nextDate(after: now, matching: DateComponents(hour: hour, minute: minute), matchingPolicy: .nextTime)
            }
            return NextStop(name: name, arrival: arrival.flatMap { $0.timeIntervalSince(now) < 12 * 3600 ? $0 : nil })
        case .sbb:
            for stop in json.object("journey").rows("calling_points") where stop.text("journey_phase") == "UPCOMING" {
                guard let name = stop.object("display_name").object("values").stationName else { continue }
                let times = stop.object("calling_point").object("arrival_times")
                return NextStop(name: name, arrival: times.date("estimated_time") ?? times.date("scheduled_time"))
            }
        case .cd, .mav:
            for stop in json.rows("connexionTimes") where stop.number("state") != 4 {
                guard let name = stop.object("station").text("name"), let arrival = stop.date("timeArrival") else { continue }
                if stop.number("state") == 0 || arrival > now { return NextStop(name: name, arrival: arrival) }
            }
        case .regional:
            for stop in json.rows("stops") where stop.text("status") == "Normal" {
                let times = stop.object("arrivalTime")
                guard let name = stop.object("station").text("name"),
                      let arrival = times.date("predicted") ?? times.date("target"), arrival > now else { continue }
                return NextStop(name: name, arrival: arrival)
            }
        case .inoui, .intercites, .normandie, .lyria:
            for stop in json.rows("stops") where stop["isRemoved"] as? Bool != true {
                guard let name = stop.text("label"), let arrival = stop.date("realDate") ?? stop.date("theoricDate") else { continue }
                let progress = stop.object("progress").number("progressPercentage")
                if progress.map({ $0 < 100 }) ?? (arrival > now) { return NextStop(name: name, arrival: arrival) }
            }
        default: break
        }
        return nil
    }
}
