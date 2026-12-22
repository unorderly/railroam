import Foundation

/// Decides whether the iPhone may serve as a connection. On a train always. Elsewhere only
/// while nothing else works, so the phone's data and battery are left alone at a desk.
public struct HotspotRule: Sendable {
    public var onlyOnTrains = true
    /// Long enough for the train's portal to hiccup, or a Wi-Fi to prove itself.
    public var patience: TimeInterval = 60

    private var lastTrain = Date.distantPast
    private var otherWorksSince: Date?

    public init() {}

    public mutating func allowsPhone(now: Date, onTrain: Bool, otherWorks: Bool) -> Bool {
        if onTrain { lastTrain = now }
        if !otherWorks { otherWorksSince = nil } else if otherWorksSince == nil { otherWorksSince = now }
        guard onlyOnTrains, now.timeIntervalSince(lastTrain) > patience, let since = otherWorksSince else { return true }
        return now.timeIntervalSince(since) < patience
    }
}

/// Whether we're on a journey, for settings that are only changed for its length.
public struct TripRule: Sendable {
    /// Long enough for a stop without a portal, or for changing trains.
    public var patience: TimeInterval = 600
    private var lastSign = Date.distantPast

    public init() {}

    public mutating func isOnTrip(now: Date, onTrain: Bool, kmh: Double?) -> Bool {
        if onTrain || kmh ?? 0 > 60 { lastSign = now }
        return now.timeIntervalSince(lastSign) < patience
    }
}
