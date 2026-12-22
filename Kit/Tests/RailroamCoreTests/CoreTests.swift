import Foundation
import Testing
import SystemConfiguration
@testable import PhonePort
@testable import RailroamCore

private func health(_ rtts: [Double?], kbps: Double? = nil) -> LinkHealth {
    var h = LinkHealth()
    for r in rtts { h.add(ProbeResult(time: .now, rttMs: r)) }
    h.kbps = kbps
    return h
}

@Suite struct HealthTests {
    @Test func aFailedProbeIsAnOutage() {
        #expect(health([50, 50, nil]).state == .down)
        #expect(health([50, 50, nil, 50, 50, 50, 50]).state == .good)
        #expect(health([50, nil, 50, nil, 50]).state == .weak)
        #expect(health([]).state == .unknown)
    }

    @Test func fasterLinkScoresHigher() {
        #expect(health([60, 60, 60], kbps: 20_000).score > health([60, 60, 60], kbps: 500).score)
        #expect(health([60, nil, 60, nil, 60]).score < health([60, 60, 60, 60, 60]).score)
    }
}

@Suite struct PolicyTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test func leavesADeadLinkImmediately() {
        var p = SwitchPolicy()
        #expect(p.decide(now: t0, active: "wifi", links: ["wifi": health([50, nil, nil]), "usb": health([80, 80])]) == "usb")
    }

    @Test func neverMovesToALinkThatIsNotWorking() {
        var p = SwitchPolicy()
        #expect(p.decide(now: t0, active: "wifi", links: ["wifi": health([nil, nil]), "usb": health([nil, nil])]) == nil)
        #expect(p.decide(now: t0, active: "wifi", links: ["wifi": health([nil, nil]), "usb": health([80, 80, nil])]) == nil)
    }

    @Test func waitsBeforeMovingToAMerelyBetterLink() {
        var p = SwitchPolicy()
        let links = ["wifi": health([400, 400, 400], kbps: 500), "usb": health([50, 50, 50], kbps: 20_000)]
        #expect(p.decide(now: t0, active: "wifi", links: links) == nil)
        #expect(p.decide(now: t0 + 10, active: "wifi", links: links) == nil)
        #expect(p.decide(now: t0 + 16, active: "wifi", links: links) == "usb")
    }

    @Test func barsFollowTheWorseOfSpeedAndDelay() {
        #expect(health([50, 50], kbps: 20_000).bars == 4)
        #expect(health([200, 200], kbps: 20_000).bars == 3)
        #expect(health([50, 50], kbps: 900).bars == 2)
        #expect(health([50, 50], kbps: 100).bars == 1)
        #expect(LinkHealth().bars == 0)
    }

    @Test func leavesAStalledLinkBeforeItsProbeFails() {
        var p = SwitchPolicy(), wifi = health([50, 50]), usb = health([80, 80])
        wifi.waitingSince = t0
        // Two seconds without an answer are normal on a train.
        #expect(p.decide(now: t0 + 2.5, active: "wifi", links: ["wifi": wifi, "usb": usb]) == nil)
        #expect(p.decide(now: t0 + 4, active: "wifi", links: ["wifi": wifi, "usb": usb]) == "usb")
        // Right after a switch it waits for more than a slow answer.
        usb.waitingSince = t0 + 5
        #expect(p.decide(now: t0 + 10, active: "usb", links: ["wifi": health([50, 50]), "usb": usb]) == nil)
        #expect(p.decide(now: t0 + 10, active: "usb", links: ["wifi": health([50, 50]), "usb": health([80, nil])]) == "wifi")
        // A tunnel stalls both. Switching wouldn't help.
        var q = SwitchPolicy()
        usb.waitingSince = t0
        #expect(q.decide(now: t0 + 9, active: "wifi", links: ["wifi": wifi, "usb": usb]) == nil)
    }

    @Test func staysOnAStalledLinkWhenTheOtherIsJustAsSlow() {
        var p = SwitchPolicy(), usb = health([60, 1400, 2400])
        usb.waitingSince = t0
        #expect(p.decide(now: t0 + 5, active: "usb", links: ["usb": usb, "wifi": health([1100, 1900, 1200])]) == nil)
    }

    @Test func limitedDataIsOnlyUsedWhileNothingElseIsGood() {
        var p = SwitchPolicy()
        let fast = health([50, 50], kbps: 40_000), fine = health([200, 200], kbps: 1500), poor = health([700, 800], kbps: 300)
        for s in stride(from: 0.0, to: 120, by: 2) {
            #expect(p.decide(now: t0 + s, active: "wifi", links: ["wifi": fine, "usb": fast], limited: ["usb"]) == nil)
        }
        #expect(p.decide(now: t0 + 120, active: "wifi", links: ["wifi": poor, "usb": fast], limited: ["usb"]) == nil)
        #expect(p.decide(now: t0 + 151, active: "wifi", links: ["wifi": poor, "usb": fast], limited: ["usb"]) == "usb")
        // Back as soon as the Wi-Fi has been good for a while, although the phone is much faster.
        #expect(p.decide(now: t0 + 155, active: "usb", links: ["wifi": fine, "usb": fast], limited: ["usb"]) == nil)
        #expect(p.decide(now: t0 + 180, active: "usb", links: ["wifi": fine, "usb": fast], limited: ["usb"]) == nil)
        #expect(p.decide(now: t0 + 186, active: "usb", links: ["wifi": fine, "usb": fast], limited: ["usb"]) == "wifi")
    }

    @Test func limitedDataStepsInRightAwayWhenTheWiFiFails() {
        var p = SwitchPolicy()
        #expect(p.decide(now: t0, active: "wifi", links: ["wifi": health([50, nil]), "usb": health([80, 80])], limited: ["usb"]) == "usb")
    }

    @Test func similarLinksDoNotFlap() {
        var p = SwitchPolicy()
        let links = ["wifi": health([60, 60], kbps: 9000), "usb": health([50, 50], kbps: 11_000)]
        for s in stride(from: 0.0, to: 300, by: 2) {
            #expect(p.decide(now: t0 + s, active: "wifi", links: links) == nil)
        }
    }

    @Test func leavesEarlyWhenHistorySaysItWillDrop() {
        var p = SwitchPolicy()
        let links = ["wifi": health([60, 60], kbps: 9000), "usb": health([60, 60], kbps: 9000)]
        #expect(p.decide(now: t0, active: "wifi", links: links, dropsSoon: ["wifi"]) == nil)
        #expect(p.decide(now: t0 + 15, active: "wifi", links: links, dropsSoon: ["wifi"]) == "usb")
    }
}

/// A straight line north at 50 m/s (180 km/h). `dead` is in metres from the start.
/// GPS freezes in the dead zone, as it does in a tunnel.
private func journey(trip: Int64 = 1, km: Double = 60, dead: ClosedRange<Double>, kind: LinkKind = .cellular,
                     lonDrift: Double = 0) -> [Sample] {
    var frozen: Coordinate?
    return stride(from: 0.0, to: km * 1000 / 50, by: 2).map { t in
        let m = t * 50, inside = dead.contains(m)
        let c = Coordinate(lat: 50 + m / 111_195, lon: 8 + lonDrift * m / 111_195)
        if !inside { frozen = nil } else if frozen == nil { frozen = c }
        return Sample(trip: trip, time: 1000 + t, kind: kind, rttMs: inside ? nil : 60, position: frozen ?? c)
    }
}

private func approach(_ metres: Double, northbound: Bool = true, lonDrift: Double = 0) -> [Coordinate] {
    (0...10).map { i in
        let m = metres + Double(10 - i) * (northbound ? -400 : 400)
        return Coordinate(lat: 50 + m / 111_195, lon: 8 + lonDrift * m / 111_195)
    }
}

@Suite struct RouteTests {
    let tunnel = 30_000.0...36_000.0 // two minutes at 50 m/s

    @Test func warnsBeforeAKnownTunnel() throws {
        let model = RouteModel(tracks: [try #require(Track(samples: journey(dead: tunnel)))])
        let f = try #require(model.forecast(recent: approach(24_000), age: 0, kinds: [.cellular]))
        let drop = try #require(f.nextDrop)
        #expect(abs(drop.startsIn - 120) < 15)
        #expect(abs(try #require(drop.endsIn) - 240) < 15)
        #expect(f.dropsSoon.isEmpty)
    }

    @Test func countsDownInsideTheTunnelWithoutGPS() throws {
        let model = RouteModel(tracks: [try #require(Track(samples: journey(dead: tunnel)))])
        let f = try #require(model.forecast(recent: approach(30_000), age: 60, kinds: [.cellular]))
        let drop = try #require(f.nextDrop)
        #expect(drop.startsIn == 0)
        #expect(abs(try #require(drop.endsIn) - 60) < 15)
        #expect(f.dropsSoon == [.cellular])
    }

    @Test func outboundJourneyPredictsTheWayHome() throws {
        let model = RouteModel(tracks: [try #require(Track(samples: journey(dead: tunnel)))])
        let f = try #require(model.forecast(recent: approach(42_000, northbound: false), age: 0, kinds: [.cellular]))
        #expect(abs(try #require(f.nextDrop).startsIn - 120) < 15)
    }

    @Test func noWarningWhenTheOtherLinkWorksThere() throws {
        let both = journey(dead: tunnel) + journey(dead: 0...0, kind: .train)
        let model = RouteModel(tracks: [try #require(Track(samples: both.sorted { $0.time < $1.time }))])
        let f = try #require(model.forecast(recent: approach(29_500), age: 0, kinds: [.cellular, .train]))
        #expect(f.nextDrop == nil)
        #expect(f.dropsSoon == [.cellular])
    }

    @Test func followsTheBranchThatMatchesTheWayWeCame() throws {
        let a = try #require(Track(samples: journey(dead: tunnel)))
        let b = try #require(Track(samples: journey(trip: 2, dead: 0...0, lonDrift: 0.5)))
        let model = RouteModel(tracks: [a, b])
        #expect(try #require(model.forecast(recent: approach(24_000), age: 0, kinds: [.cellular])).nextDrop != nil)
        #expect(try #require(model.forecast(recent: approach(24_000, lonDrift: 0.5), age: 0, kinds: [.cellular])).nextDrop == nil)
    }

    @Test func listsUpcomingChangesPerLink() throws {
        let both = journey(dead: tunnel) + journey(dead: 0...0, kind: .train)
        let model = RouteModel(tracks: [try #require(Track(samples: both.sorted { $0.time < $1.time }))])
        let f = try #require(model.forecast(recent: approach(24_000), age: 0, kinds: [.cellular, .train]))
        #expect(f.changes.map(\.kind) == [.cellular, .cellular])
        #expect(f.changes.map(\.level) == [.dead, .good])
        #expect(abs(f.changes[0].startsIn - 120) < 15 && abs(f.changes[0].lasts - 120) < 15)
        #expect(f.path.count > 50)
    }

    @Test func shortBlipsAreNotListedAsChanges() throws {
        // Four seconds without internet. Two of these close together would count as one real gap.
        let model = RouteModel(tracks: [try #require(Track(samples: journey(dead: 27_000...27_200)))])
        let f = try #require(model.forecast(recent: approach(24_000), age: 0, kinds: [.cellular]))
        #expect(f.changes.isEmpty)
    }

    @Test func slowCountsAsWeak() {
        #expect(Reading(ok: 1, rtt: 60, kbps: 5000).level == .good)
        #expect(Reading(ok: 1, rtt: 60, kbps: 200).level == .weak)
        #expect(Reading(ok: 1, rtt: 1200).level == .weak)
        #expect(Reading(ok: 0.2, rtt: 60).level == .dead)
    }

    @Test func staysQuietOffTheKnownRoute() throws {
        let model = RouteModel(tracks: [try #require(Track(samples: journey(dead: tunnel)))])
        let elsewhere = approach(24_000).map { Coordinate(lat: $0.lat, lon: $0.lon + 1) }
        #expect(model.forecast(recent: elsewhere, age: 0, kinds: [.cellular]) == nil)
    }

    @Test func aStationStopIsNotATunnel() throws {
        // 10 km, a four minute stop, then 20 km more with a dead zone 5 km after the station.
        let samples = stride(from: 0.0, to: 840, by: 2).map { t -> Sample in
            let m = t < 200 ? t * 50 : t < 440 ? 10_000 : 10_000 + (t - 440) * 50
            return Sample(trip: 1, time: t, kind: .cellular, rttMs: (15_000...18_000).contains(m) ? nil : 60,
                          position: Coordinate(lat: 50 + m / 111_195, lon: 8))
        }
        let model = RouteModel(tracks: [try #require(Track(samples: samples))])
        // Leaving the station: 100 s to the dead zone, not 100 s plus last time's stop.
        let f = try #require(model.forecast(recent: approach(10_400), age: 0, kinds: [.cellular]))
        #expect(abs(try #require(f.nextDrop).startsIn - 92) < 15)
    }

    @Test func sittingAtADeskIsNotAJourney() {
        let c = Coordinate(lat: 50, lon: 8)
        #expect(Track(samples: (0..<500).map { Sample(trip: 1, time: Double($0), kind: .cellular, rttMs: 50, position: c) }) == nil)
    }
}

@Suite struct StoreTests {
    @Test func roundTripsAJourney() throws {
        let path = NSTemporaryDirectory() + UUID().uuidString + ".sqlite"
        defer { try? FileManager.default.removeItem(atPath: path) }
        let store = try Store(path: path)
        #expect(try store.currentTrip(now: 0) == 1)
        for s in journey(dead: 30_000...36_000) { try store.insert(s, source: "portal") }
        #expect(try store.tracks(excluding: nil).count == 1)
        try store.insert(Sample(trip: 1, time: 1001, kind: .train, rttMs: 5, kbps: 900, rssi: -61, rating: "HIGH",
                                position: Coordinate(lat: 50, lon: 8), kmh: 201, active: true), source: nil)
        #expect(try store.journeys()[0].track.points[0].readings[.train] == Reading(ok: 1, rtt: 5, kbps: 900, rssi: -61))
        #expect(try store.journeys()[0].stats.topKmh == 201)
        let first = try #require(try store.samples(trip: 1).first { $0.kind == .train })
        #expect(first.active && first.rating == "HIGH")
        try store.insert(Sample(trip: 1, time: 1001, kind: .cellular, rttMs: 60, rating: "5G", provider: "Vodafone GmbH",
                                position: Coordinate(lat: 50, lon: 8)), source: nil)
        let phone = try #require(try store.journeys()[0].track.points[0].readings[.cellular])
        #expect(phone.network == "5G" && phone.provider == "Vodafone GmbH")
        #expect(try store.tracks(excluding: 1).isEmpty)
        #expect(try store.currentTrip(now: 1000 + 1200 + 60) == 1)
        #expect(try store.currentTrip(now: 1000 + 1200 + 3600) == 2)
    }
}

@Suite struct TrainStatusTests {
    @Test func readsThePortalFeed() throws {
        // Field names and values from a recorded 2023 response.
        let json = """
        {"connection":true,"serviceLevel":"AVAILABLE_SERVICE","gpsStatus":"VALID","internet":"HIGH","latitude":51.962427,
        "longitude":8.474433166666667,"series":"412","serverTime":1699645080972,"speed":192,"trainType":"ICE","tzn":"ICE9223",
        "connectivity":{"currentState":"WEAK","nextState":"UNSTABLE","remainingTimeSeconds":600},"bapInstalled":true}
        """
        let status = try #require(TrainStatus(json: Data(json.utf8)))
        #expect(status.position == Coordinate(lat: 51.962427, lon: 8.474433166666667))
        #expect(status.kmh == 192 && status.series == "412" && status.model == "ICE 4")
        #expect(status.now == "WEAK" && status.next == "UNSTABLE" && status.nextIn == 600)
    }

    @Test func readsTheNextStop() throws {
        let json = """
        {"displayValue":"ICE 1","actualNextStop":1,"stops":[{"stationName":"A","actualTime":"2026-12-22T06:11:22Z"},
        {"eventType":"ARRIVAL","stationName":"B","scheduledTime":"2026-12-22T07:16:00Z","actualTime":"2026-12-22T07:18:00Z"}]}
        """
        let stop = try #require(NextStop(json: Data(json.utf8)))
        #expect(stop.name == "B")
        #expect(stop.arrival == (try Date("2026-12-22T07:18:00Z", strategy: .iso8601)))
    }

    @Test func ignoresLoginPages() { #expect(TrainStatus(json: Data("<html>Login</html>".utf8)) == nil) }
}

@Suite struct HotspotRuleTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    private func ask(_ rule: inout HotspotRule, _ now: Date, train: Bool, other: Bool) -> Bool {
        rule.allowsPhone(now: now, onTrain: train, otherWorks: other)
    }

    @Test func restsAtADeskAndWakesWhenWiFiFails() {
        var rule = HotspotRule()
        #expect(ask(&rule, t0, train: false, other: true) == true)
        #expect(ask(&rule, t0 + 61, train: false, other: true) == false)
        #expect(ask(&rule, t0 + 62, train: false, other: false) == true)
    }

    @Test func staysOnDuringATrainRide() {
        var rule = HotspotRule()
        for s in stride(from: 0.0, to: 600, by: 5) { #expect(ask(&rule, t0 + s, train: s < 550, other: true) == true) }
        #expect(ask(&rule, t0 + 620, train: false, other: true) == false)
    }

    @Test func canBeSwitchedOff() {
        var rule = HotspotRule()
        rule.onlyOnTrains = false
        #expect(ask(&rule, t0, train: false, other: true) == true)
        #expect(ask(&rule, t0 + 500, train: false, other: true) == true)
    }
}

@Suite struct TripRuleTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)

    @Test func lastsThroughStopsAndEndsAfterwards() {
        var rule = TripRule()
        let steps: [(time: Double, onTrain: Bool, kmh: Double?, isOnTrip: Bool)] = [
            (0, false, nil, false), (0, false, 5, false), (10, true, 0, true),
            // Trains without a portal only show by their speed.
            (500, false, 140, true), (1000, false, 0, true), (1101, false, nil, false),
        ]
        for step in steps {
            let result = rule.isOnTrip(now: t0 + step.time, onTrain: step.onTrain, kmh: step.kmh)
            #expect(result == step.isOnTrip, "\(step)")
        }
    }
}

@Suite struct BlendTests {
    private func track(_ trip: Int64, daysAgo: Double, dead: ClosedRange<Double>, lonDrift: Double = 0) throws -> Track {
        var track = try #require(Track(samples: journey(trip: trip, dead: dead, lonDrift: lonDrift)))
        track.start = 1_800_000_000 - daysAgo * 86_400
        return track
    }

    private let spot = Coordinate(lat: 50 + 33_000 / 111_195, lon: 8)
    private let tunnel = 30_000.0...36_000.0, clear = 0.0...0.0

    private func ok(_ tracks: [Track]) throws -> Double {
        try #require(RouteModel(tracks: tracks).place(at: spot).links[.cellular]).reading.ok
    }

    @Test func theNewestJourneyCountsMost() throws {
        #expect(abs(try ok([track(1, daysAgo: 1, dead: clear), track(2, daysAgo: 0, dead: tunnel)]) - 0.39) < 0.02)
        #expect(abs(try ok([track(1, daysAgo: 1, dead: tunnel), track(2, daysAgo: 0, dead: clear)]) - 0.61) < 0.02)
    }

    @Test func olderJourneysEvenOutOneBadDay() throws {
        let good = try (1...4).map { try track(Int64($0), daysAgo: Double(6 - $0), dead: clear) }
        let value = try ok(good + [track(5, daysAgo: 0, dead: tunnel)])
        // Not dead because of one journey, but not fine either.
        #expect(value > 0.4 && value < 0.8)
        // Twice in a row is no accident any more.
        #expect(try ok(good + [track(5, daysAgo: 1, dead: tunnel), track(6, daysAgo: 0, dead: tunnel)]) < 0.4)
    }

    @Test func oldJourneysFade() throws {
        #expect(try ok([track(1, daysAgo: 360, dead: clear), track(2, daysAgo: 0, dead: tunnel)]) < 0.02)
    }

    @Test func aLongStopCountsOnce() throws {
        // Ten minutes without internet at the platform, a week before a journey that was fine.
        let stop = stride(from: 0.0, to: 1200, by: 2).map { t -> Sample in
            let m = t < 200 ? t * 50 : t < 800 ? 10_000 : 10_000 + (t - 800) * 50
            return Sample(trip: 1, time: t, kind: .cellular, rttMs: m == 10_000 ? nil : 60, position: Coordinate(lat: 50 + m / 111_195, lon: 8))
        }
        let platform = Coordinate(lat: 50 + 10_000 / 111_195, lon: 8)
        let model = RouteModel(tracks: [try #require(Track(samples: stop)), try track(2, daysAgo: 0, dead: clear)])
        #expect(try #require(model.place(at: platform).links[.cellular]).reading.ok > 0.55)
    }

    @Test func oneFastTestDoesNotHideSlowOnes() {
        let blend = Reading.average([(Reading(ok: 1, kbps: 100_000), 1), (Reading(ok: 1, kbps: 1000), 1), (Reading(ok: 1, kbps: 1000), 1)])
        #expect(try! #require(blend.kbps) < 5000)
    }

    @Test func journeysOnTheSameTracksBecomeOneLine() throws {
        let model = RouteModel(tracks: [try track(1, daysAgo: 2, dead: tunnel), try track(2, daysAgo: 1, dead: tunnel).reversed, try track(3, daysAgo: 0, dead: tunnel)])
        let lines = model.lines()
        #expect(lines.count == 1)
        #expect(abs(lines[0].count - 600) < 5)
        #expect(lines[0][300].links[.cellular]?.journeys == 3)
    }

    @Test func aBranchAddsOnlyItsOwnStretch() throws {
        // Both start in the same place and drift apart.
        let lines = RouteModel(tracks: [try track(1, daysAgo: 1, dead: clear, lonDrift: 0.5), try track(2, daysAgo: 0, dead: clear)]).lines()
        #expect(lines.count == 2)
        #expect(lines[0].allSatisfy { $0.position.lon == 8 })
        #expect(lines[1].count < lines[0].count * 6 / 5)
    }
}

@Suite struct StatsTests {
    @Test func countsGapsAndWhatSwitchingSaved() throws {
        // The iPhone is gone for 120 s. The Mac switches 4 s into it and stays on the train's Wi-Fi.
        let phone = journey(dead: 30_000...36_000).map { s in
            var s = s
            s.active = s.time < 1604
            s.kmh = 180
            return s
        }
        let train = journey(dead: 0...0, kind: .train).map { s in
            var s = s
            s.active = s.time >= 1604
            return s
        }
        let samples = (phone + train).sorted { $0.time < $1.time }
        let stats = try #require(JourneyStats(samples: samples, track: Track(samples: samples)))
        #expect(stats.switches == 1 && stats.topKmh == 180)
        #expect(abs(try #require(stats.metres) - 60_000) < 500)
        #expect(abs(try #require(stats.averageKmh) - 180) < 3)
        let alone = try #require(stats.links[.cellular]), used = try #require(stats.used)
        #expect(alone.gaps == 1 && abs(alone.longestGap - 120) < 5 && abs(alone.online - 0.9) < 0.01)
        #expect(used.gaps == 1 && used.longestGap <= 6 && used.online > 0.99)
        #expect(stats.links[.train]?.online == 1)
    }
}

@Suite struct PhoneReportTests {
    @Test func survivesBeingCutIntoPieces() throws {
        let a = PhoneReport(position: .init(lat: 50.1, lon: 8.6, accuracy: 12, kmh: 211, age: 1), network: "5G")
        let b = PhoneReport(position: nil, network: nil)
        var buffer = LineBuffer(), lines: [Data] = []
        for byte in a.line + b.line { lines += buffer.add(Data([byte])) }
        #expect(try lines.map { try JSONDecoder().decode(PhoneReport.self, from: $0) } == [a, b])
    }

    @Test func oldOrVaguePositionsAreNotUsed() {
        func usable(_ accuracy: Double, _ age: Double) -> Bool {
            PhoneReport.Position(lat: 50, lon: 8, accuracy: accuracy, kmh: nil, age: age).isUsable
        }
        #expect(usable(10, 1) && !usable(10, 60) && !usable(1500, 1) && !usable(-1, 1))
    }
}

@Suite struct PhonePortTests {
    @Test func changesOnlyTheTwoSwitches() throws {
        let file = NSTemporaryDirectory() + UUID().uuidString + ".plist"
        defer { try? FileManager.default.removeItem(atPath: file) }
        func service(_ name: String, _ device: String) -> [String: Any] {
            ["UserDefinedName": name, "Interface": ["DeviceName": device, "Hardware": "Ethernet", "Type": "Ethernet", "UserDefinedName": name]]
        }
        let before: NSDictionary = [
            "CurrentSet": "/Sets/HOME", "NetworkServices": ["A": service("LAN", "en5"), "B": service("iPhone USB", "en7")],
            "Sets": ["HOME": ["UserDefinedName": "Automatic", "Network": [
                "Service": ["A": ["__LINK__": "/NetworkServices/A"], "B": ["__LINK__": "/NetworkServices/B"]],
                "Interface": ["en5": ["EnableLowDataMode": 1], "en7": ["EnableLowDataMode": 1, "DisableUntilNeeded": 1, "Other": 5]],
            ]]],
        ]
        try before.write(to: URL(fileURLWithPath: file))
        // Saving needs root, so this only looks at what would be saved.
        let prefs = try #require(SCPreferencesCreate(nil, "Test" as CFString, file as CFString))
        #expect(PhonePort(in: prefs) == PhonePort(savesData: true, isOnlyOnWhenNeeded: true))
        try PhonePort(savesData: false, isOnlyOnWhenNeeded: false).put(in: prefs)
        #expect(PhonePort(in: prefs) == PhonePort(savesData: false, isOnlyOnWhenNeeded: false))
        try PhonePort(savesData: true, isOnlyOnWhenNeeded: true).put(in: prefs)
        for key in ["NetworkServices", "Sets"] {
            #expect(SCPreferencesGetValue(prefs, key as CFString) as? NSDictionary == before[key] as? NSDictionary)
        }
    }
}

@Suite struct JoinTests {
    let start = Date(timeIntervalSince1970: 0)

    @Test func asksForTrainsThatStay() {
        var rule = JoinRule()
        #expect(rule.offer(now: start, nearby: ["WIFI@DB": -60, "Home": -40]) == nil)
        #expect(rule.offer(now: start + 30, nearby: ["WIFI@DB": -60]) == nil)
        #expect(rule.offer(now: start + 70, nearby: ["WIFI@DB": -60]) == "WIFI@DB")
    }

    @Test func keepsAskingWhileTheSignalWavers() {
        var rule = JoinRule()
        _ = rule.offer(now: start, nearby: ["WIFI@DB": -70])
        #expect(rule.offer(now: start + 70, nearby: ["WIFI@DB": -70]) == "WIFI@DB")
        #expect(rule.offer(now: start + 80, nearby: ["WIFI@DB": -80]) == "WIFI@DB")
        #expect(rule.offer(now: start + 90, nearby: ["WIFI@DB": -90]) == nil)
        #expect(rule.offer(now: start + 200, nearby: ["WIFI@DB": -80]) == nil)
    }

    @Test func ignoresPassingAndDistantTrains() {
        var rule = JoinRule()
        _ = rule.offer(now: start, nearby: ["WIFIonICE": -60])
        _ = rule.offer(now: start + 10, nearby: [:])
        #expect(rule.offer(now: start + 75, nearby: ["WIFIonICE": -60]) == nil)
        #expect(rule.offer(now: start + 100, nearby: ["WIFIonICE": -85]) == nil)
        #expect(rule.offer(now: start + 200, nearby: ["WIFIonICE": -85]) == nil)
    }

    @Test func leavesPeopleAloneAfterNotNow() {
        var rule = JoinRule()
        _ = rule.offer(now: start, nearby: ["WIFI@DB": -60])
        rule.decline("WIFI@DB", now: start + 70)
        #expect(rule.offer(now: start + 90, nearby: ["WIFI@DB": -60]) == nil)
        #expect(rule.offer(now: start + 90 + 3 * 3600, nearby: ["WIFI@DB": -60]) == "WIFI@DB")
    }
}
