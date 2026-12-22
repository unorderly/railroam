import Foundation

public struct Coordinate: Sendable, Equatable {
    public var lat: Double
    public var lon: Double
    public init(lat: Double, lon: Double) {
        self.lat = lat
        self.lon = lon
    }

    public func distance(to other: Coordinate) -> Double {
        let r = 6_371_000.0, d = Double.pi / 180
        let dLat = (other.lat - lat) * d, dLon = (other.lon - lon) * d
        let a = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat * d) * cos(other.lat * d) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * asin(min(1, sqrt(a)))
    }

    public func bearing(to other: Coordinate) -> Double {
        let d = Double.pi / 180
        let y = sin((other.lon - lon) * d) * cos(other.lat * d)
        let x = cos(lat * d) * sin(other.lat * d)
            - sin(lat * d) * cos(other.lat * d) * cos((other.lon - lon) * d)
        return (atan2(y, x) / d + 360).truncatingRemainder(dividingBy: 360)
    }
}

public struct Sample: Sendable {
    public var trip: Int64
    public var time: Double
    public var kind: LinkKind
    public var rttMs: Double?
    public var kbps: Double?
    /// Wi-Fi signal in dBm: how well the Mac hears the access point, not how well the train is connected.
    public var rssi: Double?
    /// The train's own word for its uplink, for example HIGH, or the phone's network, for example 5G.
    public var rating: String?
    /// Whose mobile network the phone's data goes through, for example "Vodafone GmbH".
    public var provider: String?
    public var position: Coordinate?
    public var kmh: Double?
    /// Whether the Mac's traffic went over this link at the time.
    public var active: Bool
    public init(trip: Int64, time: Double, kind: LinkKind, rttMs: Double?, kbps: Double? = nil,
                rssi: Double? = nil, rating: String? = nil, provider: String? = nil, position: Coordinate?, kmh: Double? = nil, active: Bool = false) {
        self.trip = trip
        self.time = time
        self.kind = kind
        self.rttMs = rttMs
        self.kbps = kbps
        self.rssi = rssi
        self.rating = rating
        self.provider = provider
        self.position = position
        self.kmh = kmh
        self.active = active
    }
}

/// What a link was like at one place.
public struct Reading: Sendable, Equatable {
    /// Share of probes that got through.
    public var ok: Double
    public var rtt: Double?
    public var kbps: Double?
    public var rssi: Double?
    /// The phone's network, for example 5G, and whose it is.
    public var network: String?
    public var provider: String?

    public init(ok: Double, rtt: Double? = nil, kbps: Double? = nil, rssi: Double? = nil, network: String? = nil, provider: String? = nil) {
        self.ok = ok
        self.rtt = rtt
        self.kbps = kbps
        self.rssi = rssi
        self.network = network
        self.provider = provider
    }

    public var level: Forecast.Level {
        if ok < 0.4 { return .dead }
        if ok < 0.8 || (rtt ?? 0) > 900 || (kbps ?? .infinity) < 400 { return .weak }
        return .good
    }

    /// Speed and delay vary by factors, so they use the geometric mean. Otherwise one very
    /// fast test would hide several slow ones.
    static func average(_ all: [(reading: Reading, weight: Double)]) -> Reading {
        func mean(_ value: (Reading) -> Double?) -> Double? {
            let known = all.compactMap { entry in value(entry.reading).map { ($0, entry.weight) } }
            let weight = known.reduce(0) { $0 + $1.1 }
            return weight > 0 ? known.reduce(0) { $0 + $1.0 * $1.1 } / weight : nil
        }
        func usual(_ value: (Reading) -> String?) -> String? {
            all.reduce(into: [String: Double]()) { votes, entry in
                if let name = value(entry.reading) { votes[name, default: 0] += entry.weight }
            }.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
        }
        return Reading(ok: mean(\.ok) ?? 0, rtt: mean { $0.rtt.map { log(max(1, $0)) } }.map(exp),
                       kbps: mean { $0.kbps.map { log(max(1, $0)) } }.map(exp), rssi: mean(\.rssi),
                       network: usual(\.network), provider: usual(\.provider))
    }
}

/// What all journeys together say about one place.
public struct Place: Sendable, Equatable {
    public struct Link: Sendable, Equatable {
        public var reading: Reading
        public var journeys: Int
        /// Start of the newest journey that has data here, in seconds since 1970.
        public var newest: Double
        public init(reading: Reading, journeys: Int, newest: Double) {
            self.reading = reading
            self.journeys = journeys
            self.newest = newest
        }
    }
    public var position: Coordinate
    public var links: [LinkKind: Link]
    public init(position: Coordinate, links: [LinkKind: Link]) {
        self.position = position
        self.links = links
    }
}

/// One recorded journey, resampled to fixed time steps.
public struct Track: Sendable {
    public struct Point: Sendable {
        public var time: Double
        public var position: Coordinate
        public var readings: [LinkKind: Reading]
    }

    public static let step = 5.0
    public var points: [Point]
    /// Seconds since 1970.
    public var start: Double

    public init(points: [Point], start: Double = 0) {
        self.points = points
        self.start = start
    }

    /// Positions freeze in tunnels, so only *changed* positions count as fixes
    /// and everything between two fixes is interpolated.
    public init?(samples: [Sample]) {
        let sorted = samples.sorted { $0.time < $1.time }
        var fixes: [(time: Double, position: Coordinate)] = []
        var lastSeen = 0.0
        for sample in sorted {
            guard let position = sample.position else { continue }
            guard let last = fixes.last else {
                fixes.append((sample.time, position))
                lastSeen = sample.time
                continue
            }
            let moved = last.position.distance(to: position)
            if moved < 30 {
                lastSeen = sample.time
                continue
            }
            // Pulling out of a station moves a little at a time. Leaving a tunnel jumps,
            // which means the train was moving all along and only the GPS stood still.
            let wasStanding = moved < 300 + 100 * (sample.time - lastSeen)
            let departure = wasStanding && lastSeen - last.time > 10 ? lastSeen : last.time
            guard moved / max(1, sample.time - departure) < 100 + (wasStanding ? 300 : 0) else { continue }
            if departure > last.time { fixes.append((departure, last.position)) }
            fixes.append((sample.time, position))
            lastSeen = sample.time
        }
        guard let first = fixes.first, let last = fixes.last, last.time > first.time else { return nil }

        var bins: [Int: [LinkKind: [Sample]]] = [:]
        for sample in sorted where sample.time >= first.time && sample.time <= last.time {
            bins[Int((sample.time - first.time) / Self.step), default: [:]][sample.kind, default: []].append(sample)
        }

        var points: [Point] = [], next = 1
        var speeds: [LinkKind: (kbps: Double, time: Double)] = [:]
        for bin in 0...Int((last.time - first.time) / Self.step) {
            let time = first.time + Double(bin) * Self.step
            while next < fixes.count - 1, fixes[next].time < time { next += 1 }
            let a = fixes[next - 1], b = fixes[next]
            guard b.time - a.time < 900 else { continue }
            let f = min(1, max(0, (time - a.time) / (b.time - a.time)))
            let readings = (bins[bin] ?? [:]).reduce(into: [LinkKind: Reading]()) { result, entry in
                let (kind, samples) = entry
                func mean(_ values: [Double]) -> Double? { values.isEmpty ? nil : values.reduce(0, +) / Double(values.count) }
                // Speed is only measured now and then, so it holds until the next test.
                if let kbps = mean(samples.compactMap(\.kbps)) { speeds[kind] = (kbps, time) }
                result[kind] = Reading(
                    ok: Double(samples.filter { $0.rttMs != nil }.count) / Double(samples.count),
                    rtt: mean(samples.compactMap(\.rttMs)),
                    kbps: speeds[kind].flatMap { time - $0.time <= 95 ? $0.kbps : nil },
                    rssi: mean(samples.compactMap(\.rssi)),
                    network: kind == .cellular ? samples.last { $0.rating != nil }?.rating : nil,
                    provider: samples.last { $0.provider != nil }?.provider)
            }
            points.append(Point(
                time: time - first.time,
                position: Coordinate(lat: a.position.lat + (b.position.lat - a.position.lat) * f,
                                     lon: a.position.lon + (b.position.lon - a.position.lon) * f),
                readings: readings))
        }
        // Not a journey: sitting at a desk with the hotspot on.
        guard let start = points.first, points.contains(where: { $0.position.distance(to: start.position) > 3000 })
        else { return nil }
        self.points = points
        self.start = first.time
    }

    /// Positions every `spacing` metres, split where the recording has a hole.
    func evenly(_ spacing: Double) -> [[Coordinate]] {
        guard let first = points.first else { return [] }
        var parts = [[first.position]], left = spacing
        for (a, b) in zip(points, points.dropFirst()) {
            if b.time - a.time > 900 {
                parts.append([b.position])
                left = spacing
                continue
            }
            let length = a.position.distance(to: b.position)
            var at = left
            while at <= length {
                let f = at / length
                parts[parts.count - 1].append(Coordinate(lat: a.position.lat + (b.position.lat - a.position.lat) * f,
                                                         lon: a.position.lon + (b.position.lon - a.position.lon) * f))
                at += spacing
            }
            left = at - length
        }
        return parts
    }

    /// Metres.
    public var length: Double {
        zip(points, points.dropFirst()).reduce(0) { $0 + $1.0.position.distance(to: $1.1.position) }
    }

    /// The same journey in the other direction, so an outbound trip predicts the way home.
    public var reversed: Track {
        let end = points.last?.time ?? 0
        return Track(points: points.reversed().map {
            Point(time: end - $0.time, position: $0.position, readings: $0.readings)
        }, start: start)
    }
}

public struct Forecast: Sendable, Equatable {
    public enum Level: String, Sendable {
        case good, weak, dead, unknown
        var rank: Int {
            switch self {
            case .unknown: 0
            case .dead: 1
            case .weak: 2
            case .good: 3
            }
        }
    }
    public struct Segment: Sendable, Equatable {
        public var start: Double
        public var end: Double
        public var level: Level
        public init(start: Double, end: Double, level: Level) {
            self.start = start
            self.end = end
            self.level = level
        }
    }
    public struct Drop: Sendable, Equatable {
        /// Seconds from now; 0 when it is happening already.
        public var startsIn: Double
        /// nil when the known route ends before the connection returns.
        public var endsIn: Double?
        public var position: Coordinate
        public init(startsIn: Double, endsIn: Double?, position: Coordinate) {
            self.startsIn = startsIn
            self.endsIn = endsIn
            self.position = position
        }
    }

    /// The best link at each moment.
    public var segments: [Segment]
    /// Every link on its own.
    public var links: [LinkKind: [Segment]]
    /// The stretch ahead, for the map.
    public var path: [Step]
    public var nextDrop: Drop?
    /// Links that are likely gone within the next 25 seconds.
    public var dropsSoon: Set<LinkKind>
    public var tripCount: Int

    public struct Step: Sendable, Equatable {
        public var time: Double
        public var position: Coordinate
        public var level: Level
    }

    /// The next times a link gets better or worse, soonest first.
    public struct Change: Sendable, Equatable, Identifiable {
        public var kind: LinkKind
        public var startsIn: Double
        public var level: Level
        public var lasts: Double
        public var id: String { "\(kind.rawValue)\(Int(startsIn))" }
    }

    public var changes: [Change] {
        links.flatMap { kind, segments in
            segments.enumerated().compactMap { i, s in
                guard i > 0, s.start > 0, s.level != .unknown, segments[i - 1].level != .unknown,
                      s.end - s.start >= 15 else { return nil }
                return Change(kind: kind, startsIn: s.start, level: s.level, lasts: s.end - s.start)
            }
        }
        .sorted { ($0.startsIn, $0.kind.rawValue) < ($1.startsIn, $1.kind.rawValue) }
    }

    public init(segments: [Segment], links: [LinkKind: [Segment]] = [:], path: [Step] = [],
                nextDrop: Drop?, dropsSoon: Set<LinkKind>, tripCount: Int) {
        self.segments = segments
        self.links = links
        self.path = path
        self.nextDrop = nextDrop
        self.dropsSoon = dropsSoon
        self.tripCount = tripCount
    }
}

public struct RouteModel: Sendable {
    private var tracks: [Track]
    private var cells: [Cell: [(track: Int, point: Track.Point)]] = [:]

    private struct Cell: Hashable, Sendable {
        var x: Int, y: Int
        init(_ c: Coordinate) { x = Int((c.lat / 0.005).rounded(.down)); y = Int((c.lon / 0.007).rounded(.down)) }
        init(x: Int, y: Int) { self.x = x; self.y = y }
    }

    /// Newest journey last.
    public init(tracks: [Track]) {
        self.tracks = tracks
        for (index, track) in tracks.enumerated() {
            for point in track.points { cells[Cell(point.position), default: []].append((index, point)) }
        }
    }

    public var journeyCount: Int { tracks.count }

    /// Each journey counts this much of the next newer one.
    static let fade = 0.65
    /// On top, a journey loses half its weight in 60 days, because the networks change.
    static let halfLife = 60 * 86_400.0

    /// Blends all journeys that passed here. The newest is most likely still right, but a single
    /// one can be off: a busy cell, a full carriage. So it counts most and the older ones even it out.
    public func place(at position: Coordinate) -> Place {
        let cell = Cell(position)
        var found: [LinkKind: [Int: [(reading: Reading, weight: Double)]]] = [:]
        for x in cell.x - 1...cell.x + 1 {
            for y in cell.y - 1...cell.y + 1 {
                for entry in cells[Cell(x: x, y: y)] ?? [] {
                    let d = position.distance(to: entry.point.position)
                    guard d < 250 else { continue }
                    for (kind, reading) in entry.point.readings {
                        found[kind, default: [:]][entry.track, default: []].append((reading, 1 / (50 + d)))
                    }
                }
            }
        }
        return Place(position: position, links: found.mapValues { journeys in
            let newestFirst = journeys.keys.sorted(by: >)
            let newest = tracks[newestFirst[0]].start
            // One vote per journey, even if the train stood here for ten minutes.
            let votes = newestFirst.enumerated().map { rank, track in
                (reading: Reading.average(journeys[track] ?? []),
                 weight: pow(Self.fade, Double(rank)) * pow(0.5, max(0, newest - tracks[track].start) / Self.halfLife))
            }
            return .init(reading: .average(votes), journeys: votes.count, newest: newest)
        })
    }

    /// All journeys as one line per railway line. The newest journey sets the course,
    /// older ones only add stretches it didn't take.
    public func lines(spacing: Double = 100) -> [[Place]] {
        var marks: [Cell: [(position: Coordinate, track: Int, along: Double)]] = [:]
        var lines: [[Coordinate]] = []
        for (index, track) in tracks.enumerated().reversed() {
            var along = 0.0
            for part in track.evenly(spacing) {
                var run: [Coordinate] = [], isNew = 0
                func finish() {
                    if Double(isNew) * spacing >= 500 { lines.append(run) }
                    (run, isNew) = ([], 0)
                }
                for position in part {
                    along += spacing
                    let cell = Cell(position)
                    // Trains also turn around in stations and leave the way they came.
                    let known = (cell.x - 1...cell.x + 1).contains { x in
                        (cell.y - 1...cell.y + 1).contains { y in
                            marks[Cell(x: x, y: y)]?.contains {
                                ($0.track != index || along - $0.along > 1000) && $0.position.distance(to: position) < 150
                            } ?? false
                        }
                    }
                    if known {
                        // Reach into the known line on both sides, so there's no hole at the junction.
                        if isNew > 0 { run.append(position) }
                        finish()
                        run = [position]
                    } else {
                        run.append(position)
                        isNew += 1
                        marks[cell, default: []].append((position, index, along))
                    }
                }
                finish()
            }
        }
        return lines.map { $0.map(place(at:)) }
    }

    /// - Parameters:
    ///   - recent: this journey's positions so far, oldest first, a few hundred metres apart.
    ///   - age: seconds since the last of them, so the forecast keeps moving inside tunnels.
    public func forecast(recent: [Coordinate], age: Double, kinds: Set<LinkKind>, horizon: Double = 900) -> Forecast? {
        guard let here = recent.last, recent.count >= 2, !kinds.isEmpty else { return nil }
        guard let from = recent.dropLast().last(where: { $0.distance(to: here) > 300 }) else { return nil }
        let heading = from.bearing(to: here)

        // Follow the journey that matches the way we came, so junctions resolve themselves.
        var best: (track: Track, index: Int, matches: Int)?
        for track in tracks.flatMap({ [$0, $0.reversed] }) {
            guard let index = Self.locate(here, heading, in: track) else { continue }
            let past = track.points[...index]
            let matches = recent.suffix(20).filter { r in past.contains { $0.position.distance(to: r) < 400 } }.count
            if matches >= (best?.matches ?? 0) { best = (track, index, matches) }
        }
        guard let best else { return nil }

        var levels: [(time: Double, level: Forecast.Level, position: Coordinate)] = []
        var perLink: [LinkKind: [(time: Double, level: Forecast.Level)]] = [:]
        var deadSteps: [LinkKind: Int] = [:], journeys = 0
        var time = -age, stopped = 0.0
        for i in best.index..<best.track.points.count {
            let point = best.track.points[i]
            if i > best.index {
                let previous = best.track.points[i - 1]
                let dt = point.time - previous.time
                // A long stop last time does not mean a long stop today.
                stopped = previous.position.distance(to: point.position) < 5 ? stopped + dt : 0
                if stopped <= 120 { time += dt }
            }
            if time < 0 { continue }
            if time > horizon { break }
            var top = Forecast.Level.unknown
            let place = place(at: point.position)
            for kind in kinds {
                let level = place.links[kind]?.reading.level ?? .unknown
                perLink[kind, default: []].append((time, level))
                if level.rank > top.rank { top = level }
                journeys = max(journeys, place.links[kind]?.journeys ?? 0)
                if time <= 25, level == .dead { deadSteps[kind, default: 0] += 1 }
            }
            levels.append((time, top, point.position))
        }
        guard let lastLevel = levels.last else { return nil }

        let segments = Self.segments(levels.map { ($0.time, $0.level) })
        var drop: Forecast.Drop?
        if let i = segments.firstIndex(where: { $0.level == .dead && $0.end - $0.start >= 10 }) {
            let open = segments[i].end > lastLevel.time
            drop = .init(startsIn: i == 0 ? 0 : segments[i].start, endsIn: open ? nil : segments[i].end, position: levels.first { $0.time >= segments[i].start }?.position ?? here)
        }
        return Forecast(
            segments: segments, links: perLink.mapValues { Self.calm(Self.segments($0)) },
            path: levels.map { .init(time: $0.time, position: $0.position, level: $0.level) }, nextDrop: drop,
            dropsSoon: Set(deadSteps.filter { $0.value >= 2 }.keys), tripCount: journeys)
    }

    private static func segments(_ steps: [(time: Double, level: Forecast.Level)]) -> [Forecast.Segment] {
        var steps = steps
        // A good second or two inside a tunnel is not a usable connection.
        for i in steps.indices where steps[i].level != .dead {
            let before = steps[..<i].last { $0.level == .dead }, after = steps[i...].first { $0.level == .dead }
            if let before, let after, after.time - before.time <= 15 { steps[i].level = .dead }
        }
        var result: [Forecast.Segment] = []
        for step in steps {
            if result.last?.level == step.level {
                result[result.count - 1].end = step.time + Track.step
            } else {
                result.append(.init(start: step.time, end: step.time + Track.step, level: step.level))
            }
        }
        return result
    }

    /// Folds blips under 15 seconds into what came before, nobody can act on those.
    private static func calm(_ segments: [Forecast.Segment]) -> [Forecast.Segment] {
        segments.reduce(into: []) { result, segment in
            if let last = result.last, last.level == segment.level || segment.end - segment.start < 15 {
                result[result.count - 1].end = segment.end
            } else { result.append(segment) }
        }
    }

    private static func locate(_ here: Coordinate, _ heading: Double, in track: Track) -> Int? {
        var best: (index: Int, distance: Double)?
        for (i, point) in track.points.enumerated() {
            let d = point.position.distance(to: here)
            guard d < 500, d <= (best?.distance ?? .infinity) else { continue }
            guard let behind = track.points[..<i].last(where: { $0.position.distance(to: point.position) > 300 })
                ?? track.points[i...].first(where: { $0.position.distance(to: point.position) > 300 }) else { continue }
            let isBehind = behind.time < point.time
            let direction = isBehind ? behind.position.bearing(to: point.position) : point.position.bearing(to: behind.position)
            let turn = abs((direction - heading + 540).truncatingRemainder(dividingBy: 360) - 180)
            if turn < 60 { best = (i, d) }
        }
        return best?.index
    }
}
