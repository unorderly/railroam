import Foundation

/// One journey in numbers.
public struct JourneyStats: Sendable, Equatable {
    public struct Line: Sendable, Equatable {
        /// Share of the time with internet.
        public var online: Double
        public var gaps: Int
        /// Seconds.
        public var longestGap: Double
        public var kbps: Double?
        public var rtt: Double?

        /// `samples` in time order.
        init?(_ samples: [Sample]) {
            let probes = samples.filter { $0.kbps == nil }
            var total = 0.0, offline = 0.0, gap = 0.0
            (gaps, longestGap) = (0, 0)
            for (a, b) in zip(probes, probes.dropFirst()) {
                let seconds = b.time - a.time
                // The Mac slept, or this link wasn't there.
                guard seconds < 30 else {
                    gap = 0
                    continue
                }
                total += seconds
                // A probe is written down when it ends, so it speaks for the time before it.
                if b.rttMs == nil {
                    if gap == 0 { gaps += 1 }
                    gap += seconds
                    offline += seconds
                    longestGap = max(longestGap, gap)
                } else { gap = 0 }
            }
            guard total > 0 else { return nil }
            online = 1 - offline / total
            let speeds = samples.compactMap(\.kbps), delays = probes.compactMap(\.rttMs).sorted()
            kbps = speeds.isEmpty ? nil : speeds.reduce(0, +) / Double(speeds.count)
            rtt = delays.isEmpty ? nil : delays[delays.count / 2]
        }
    }

    public var start: Date
    public var seconds: Double
    public var metres: Double?
    public var averageKmh: Double?
    public var topKmh: Double?
    public var switches: Int
    /// What the Mac really had, with all its switching.
    public var used: Line?
    /// What it would have been with only one link.
    public var links: [LinkKind: Line]

    public init?(samples: [Sample], track: Track?) {
        guard let first = samples.first, let last = samples.last, last.time > first.time else { return nil }
        start = Date(timeIntervalSince1970: first.time)
        seconds = last.time - first.time
        metres = track?.length
        averageKmh = track.flatMap { t in t.points.last.map { t.length / max(1, $0.time) * 3.6 } }
        topKmh = samples.compactMap(\.kmh).max()
        let active = samples.filter(\.active)
        used = Line(active)
        switches = zip(active, active.dropFirst()).filter { $0.kind != $1.kind }.count
        links = Dictionary(grouping: samples, by: \.kind).compactMapValues { Line($0) }
    }
}
