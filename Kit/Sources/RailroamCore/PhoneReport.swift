import Foundation

/// What the iPhone app tells the Mac every two seconds, as one line of JSON.
/// The phone listens and the Mac connects: the phone is always the hotspot's router, so
/// neither side has to search for the other.
public struct PhoneReport: Codable, Sendable, Equatable {
    public static let port: UInt16 = 47_223
    /// Every iPhone hotspot uses this address for itself and 172.20.10.2–14 for the others.
    public static let phone = "172.20.10.1"
    public static let network = "172.20.10."

    public struct Position: Codable, Sendable, Equatable {
        public var lat: Double
        public var lon: Double
        /// Metres.
        public var accuracy: Double
        public var kmh: Double?
        /// Seconds since it was measured. Grows in tunnels.
        public var age: Double
        public init(lat: Double, lon: Double, accuracy: Double, kmh: Double?, age: Double) {
            self.lat = lat
            self.lon = lon
            self.accuracy = accuracy
            self.kmh = kmh
            self.age = age
        }

        /// Good enough to say where on the line the train is.
        public var isUsable: Bool { accuracy > 0 && accuracy <= 300 && age < 10 }
    }

    public var position: Position?
    /// 5G, LTE, 3G or EDGE.
    public var network: String?

    public init(position: Position?, network: String?) {
        self.position = position
        self.network = network
    }

    public var line: Data { ((try? JSONEncoder().encode(self)) ?? Data()) + Data("\n".utf8) }
}

/// Cuts a stream into lines, whatever pieces it arrives in.
public struct LineBuffer: Sendable {
    private var rest = Data()
    public init() {}

    public mutating func add(_ data: Data) -> [Data] {
        rest.append(data)
        var lines: [Data] = []
        while let end = rest.firstIndex(of: 10) {
            lines.append(Data(rest[rest.startIndex..<end]))
            rest = Data(rest[rest.index(after: end)...])
        }
        // Nothing we send is this long.
        if rest.count > 65_536 { rest = Data() }
        return lines
    }
}
