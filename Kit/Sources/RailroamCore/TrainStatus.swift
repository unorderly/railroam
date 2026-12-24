import Foundation

/// What the train reports. Only ICE includes a connection forecast.
public struct TrainStatus: Sendable {
    public var position: Coordinate?
    public var kmh: Double?
    /// The train's own view of its uplink, for example WEAK now and UNSTABLE in 600 seconds.
    public var now: String?
    public var next: String?
    public var nextIn: Double?
    /// Three digits, for example 412.
    public var series: String?

    public init(position: Coordinate?, kmh: Double?, now: String?, next: String?, nextIn: Double?, series: String? = nil) {
        self.position = position
        self.kmh = kmh
        self.now = now
        self.next = next
        self.nextIn = nextIn
        self.series = series
    }

    /// What people call it.
    public var model: String? {
        switch series {
        case "401": "ICE 1"
        case "402": "ICE 2"
        case "403", "406", "407": "ICE 3"
        case "408": "ICE 3neo"
        case "411", "415": "ICE T"
        case "412": "ICE 4"
        case "105": "ICE L"
        default: nil
        }
    }

    /// nil when this is not the portal, for example a login page.
    public init?(json data: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["gpsStatus"] != nil || json["trainType"] != nil || json["connectivity"] != nil else { return nil }
        func number(_ value: Any?) -> Double? { (value as? NSNumber)?.doubleValue }
        if let lat = number(json["latitude"]), let lon = number(json["longitude"]), lat != 0,
           (-90...90).contains(lat), (-180...180).contains(lon),
           (json["gpsStatus"] as? String ?? "VALID") == "VALID" {
            position = Coordinate(lat: lat, lon: lon)
        }
        kmh = number(json["speed"]).flatMap { (0...600).contains($0) ? $0 : nil }
        // Also seen as "BR412" and "412.0".
        series = (json["series"] as? String).flatMap { $0.firstMatch(of: /\d{3}/).map { String($0.output) } }
        let link = json["connectivity"] as? [String: Any]
        now = link?["currentState"] as? String ?? json["internet"] as? String // newer trains only send the latter
        next = link?["nextState"] as? String
        nextIn = number(link?["remainingTimeSeconds"])
    }
}

public struct NextStop: Sendable, Equatable {
    public var name: String
    public var arrival: Date?

    public init(name: String, arrival: Date?) {
        self.name = name
        self.arrival = arrival
    }

    public init?(json data: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let stops = json["stops"] as? [[String: Any]], let index = json["actualNextStop"] as? Int,
              stops.indices.contains(index), let name = stops[index]["stationName"] as? String else { return nil }
        self.name = name
        let time = stops[index]["actualTime"] as? String ?? stops[index]["scheduledTime"] as? String
        arrival = time.flatMap { try? Date($0, strategy: .iso8601) }
    }
}
