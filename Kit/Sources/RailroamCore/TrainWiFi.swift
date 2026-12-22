import Foundation

/// Wi-Fi networks that trains bring along.
public enum TrainWiFi {
    /// Deutsche Bahn's ICE, its regional trains and stations, then others by what they call theirs.
    public static let names: Set<String> = [
        "WIFIonICE", "WIFI@DB", "OEBB", "FlixTrain", "_SNCF_WIFI_INOUI", "EurostarTrainsWiFi", "PORTALEFRECCE",
    ]
}

/// Decides when to ask whether to join a train's Wi-Fi.
public struct JoinRule: Sendable {
    /// In dBm. Weaker ones are in another train or on the next platform.
    public var weakest = -75
    /// A train that only passes is gone again by then. macOS listens about once a minute.
    public var patience: TimeInterval = 70
    /// After "Not Now".
    public var pause: TimeInterval = 3 * 3600

    private var since: [String: Date] = [:]
    private var declined: [String: Date] = [:]
    /// The one offered last may get a little weaker before it's taken back.
    private var offered: String?

    public init() {}

    /// - Parameter nearby: network names with their signal.
    public mutating func offer(now: Date, nearby: [String: Int]) -> String? {
        let heard = nearby.filter { TrainWiFi.names.contains($0.key) && $0.value >= weakest - ($0.key == offered ? 10 : 0) }
        since = since.filter { heard[$0.key] != nil }
        for name in heard.keys where since[name] == nil { since[name] = now }
        offered = heard.filter { name, _ in
            now.timeIntervalSince(since[name] ?? now) >= patience && now.timeIntervalSince(declined[name] ?? .distantPast) >= pause
        }.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
        return offered
    }

    public mutating func decline(_ name: String, now: Date) { declined[name] = now }
}
