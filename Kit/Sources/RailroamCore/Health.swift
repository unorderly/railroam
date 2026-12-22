import Foundation

/// What a link really is, independent of the port it is plugged into, so
/// history recorded over a Wi-Fi hotspot also applies to the USB cable.
public enum LinkKind: String, Codable, Sendable, CaseIterable {
    case cellular, train, wifi
}

public struct ProbeResult: Sendable {
    public let time: Date
    public let rttMs: Double?
    public var ok: Bool { rttMs != nil }
    public init(time: Date, rttMs: Double?) {
        self.time = time
        self.rttMs = rttMs
    }
}

public struct LinkHealth: Sendable {
    public enum State: String, Sendable { case unknown, down, weak, good }

    public private(set) var results: [ProbeResult] = []
    public var kbps: Double?
    /// When the probe that is still under way was sent.
    public var waitingSince: Date?

    public init() {}

    /// No answer for three seconds. The probe only fails several seconds later, too late to switch smoothly.
    /// Train links often take two seconds and are fine again right after, so anything shorter means nothing.
    public func isStalled(_ now: Date) -> Bool { waitingSince.map { now.timeIntervalSince($0) > 3 } ?? false }

    public mutating func add(_ result: ProbeResult) {
        waitingSince = nil
        results.append(result)
        if results.count > 10 { results.removeFirst(results.count - 10) }
    }

    public var successRatio: Double {
        results.isEmpty ? 0 : Double(results.filter(\.ok).count) / Double(results.count)
    }

    public var medianRtt: Double? {
        let sorted = results.compactMap(\.rttMs).sorted()
        return sorted.isEmpty ? nil : sorted[sorted.count / 2]
    }

    public var state: State {
        guard let last = results.last else { return .unknown }
        // A failed probe already means two servers stayed silent for several seconds.
        if !last.ok { return .down }
        if successRatio < 0.8 || (medianRtt ?? 0) > 500 { return .weak }
        if let kbps, kbps < 400 { return .weak }
        return .good
    }

    /// 0...4 for a quick look. The worse of speed and delay counts, as either one alone makes a connection feel slow.
    public var bars: Int {
        guard state != .down, state != .unknown, let rtt = medianRtt else { return 0 }
        let delay = rtt < 150 ? 4 : rtt < 400 ? 3 : rtt < 900 ? 2 : 1
        let speed = kbps.map { $0 >= 8000 ? 4 : $0 >= 2000 ? 3 : $0 >= 500 ? 2 : 1 } ?? 4
        return min(delay, speed, state == .weak ? 2 : 4)
    }

    /// 0...100. Reliability counts most, then speed, then latency.
    public var score: Double {
        guard state != .down, state != .unknown, let rtt = medianRtt else { return 0 }
        let latency = 1 / (1 + rtt / 300)
        let speed = kbps.map { min(1, log10(1 + $0 / 100) / 2) } ?? 0.6
        return 100 * successRatio * successRatio * (0.4 * latency + 0.6 * speed)
    }
}

public struct SwitchPolicy: Sendable {
    public var minimumDwell: TimeInterval = 20
    public var betterFactor = 1.4
    public var betterFor: TimeInterval = 15
    /// How long a free link has to be good to take over from one with limited data, or weak to need its help.
    public var goodFor: TimeInterval = 30
    /// Milliseconds. Leaving a stalled link only helps if the other one answers quickly.
    public var quick = 800.0

    private var lastSwitch = Date.distantPast
    private var challenger: String?
    private var challengerSince = Date.distantPast

    public init() {}

    /// Returns the link to switch to, or nil to stay.
    /// - Parameters:
    ///   - dropsSoon: links the route history says are about to fail.
    ///   - limited: links whose data runs out. They only step in while no other link is good.
    public mutating func decide(
        now: Date, active: String?, links: [String: LinkHealth], dropsSoon: Set<String> = [], limited: Set<String> = []
    ) -> String? {
        func score(_ id: String) -> Double {
            (links[id]?.score ?? 0) * (dropsSoon.contains(id) ? 0.2 : 1)
        }
        func isGood(_ id: String) -> Bool { links[id]?.state == .good && !dropsSoon.contains(id) }
        // Only ever move to a link whose latest probe got through.
        var candidates = links.keys.filter {
            $0 != active && links[$0]?.results.last?.ok == true && links[$0]?.isStalled(now) == false && score($0) > 0
        }
        func best() -> String? { candidates.max { (score($0), $1) < (score($1), $0) } }
        let sinceSwitch = now.timeIntervalSince(lastSwitch)

        guard let active, let health = links[active], health.state != .down else {
            guard let best = best(), sinceSwitch >= 4 else { return nil }
            return commit(best, now)
        }
        if health.isStalled(now) {
            candidates.removeAll { links[$0]?.results.last?.rttMs ?? .infinity > quick }
            guard let best = best(), sinceSwitch >= minimumDwell else { return nil }
            return commit(best, now)
        }

        let isSaving = limited.contains(active) && candidates.contains { !limited.contains($0) && isGood($0) }
        if isSaving {
            candidates.removeAll { limited.contains($0) || !isGood($0) }
        } else if !limited.contains(active), isGood(active) {
            candidates.removeAll(where: limited.contains)
        }
        guard health.state != .unknown, let best = best(), isSaving || score(best) >= score(active) * betterFactor else {
            challenger = nil
            return nil
        }
        if challenger != best {
            challenger = best
            challengerSince = now
        }
        // Limited data isn't worth spending on a short dip either.
        let patience = isSaving || limited.contains(best) ? goodFor : betterFor
        guard now.timeIntervalSince(challengerSince) >= patience, sinceSwitch >= minimumDwell else { return nil }
        return commit(best, now)
    }

    private mutating func commit(_ id: String, _ now: Date) -> String {
        lastSwitch = now
        challenger = nil
        return id
    }
}
