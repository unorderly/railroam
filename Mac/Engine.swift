import AppKit
import CoreLocation
import CoreWLAN
import Foundation
import Observation
import PhonePort
import RailroamCore
import UserNotifications

struct Link: Identifiable, Sendable {
    var service: Service
    var kind: LinkKind
    var health = LinkHealth()
    var needsLogin = false
    /// Whose mobile network this is, for example "Vodafone GmbH".
    var provider: String?
    /// A replugged or rejoined link starts from scratch.
    var id: String { service.device + "|" + service.address + "|" + service.router }
    var title: String {
        switch kind {
        case .cellular: service.isWiFi ? "iPhone (Wi-Fi)" : "iPhone (USB)"
        case .train: "Train Wi-Fi"
        case .wifi: service.isWiFi ? "Wi-Fi" : service.name
        }
    }
}

struct Journey: Identifiable, Sendable {
    var id: Int64
    var track: Track
    var stats: JourneyStats
}

@MainActor @Observable
final class Engine: NSObject {
    private(set) var links: [Link] = []
    private(set) var activeDevice: String?
    private(set) var forecast: Forecast?
    private(set) var train: TrainStatus?
    private(set) var nextStop: NextStop?
    private(set) var journeyCount = 0
    /// For the map, newest last. Only kept fresh while the map is open.
    private(set) var journeys: [Journey] = []
    /// This journey so far. Only kept fresh while something shows it.
    private(set) var stats: JourneyStats?
    /// From the app on the iPhone, nil while it isn't connected.
    private(set) var phone: PhoneReport?
    private(set) var kmh: Double?
    private(set) var hasPosition = false
    private(set) var locationAccess = CLAuthorizationStatus.notDetermined
    private(set) var warningAccess = UNAuthorizationStatus.notDetermined
    private(set) var problem: String?
    private(set) var lastSwitch: (to: String, at: Date)?

    var autoSwitch = UserDefaults.standard.object(forKey: "autoSwitch") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoSwitch, forKey: "autoSwitch") }
    }

    var autoLogin = UserDefaults.standard.object(forKey: "autoLogin") as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoLogin, forKey: "autoLogin") }
    }

    /// Without it nothing about journeys is stored, but warnings still use the earlier ones.
    var recordsJourneys = UserDefaults.standard.object(forKey: "recordsJourneys") as? Bool ?? true {
        didSet {
            guard recordsJourneys != oldValue else { return }
            UserDefaults.standard.set(recordsJourneys, forKey: "recordsJourneys")
            note("recording", recordsJourneys ? "on" : "off")
            // After a long pause it's a new journey.
            if recordsJourneys { lastSampleAt = .distantPast }
        }
    }

    /// Off the train the iPhone stays unused while another connection works.
    var phoneOnlyOnTrains = UserDefaults.standard.object(forKey: "phoneOnlyOnTrains") as? Bool ?? true {
        didSet { UserDefaults.standard.set(phoneOnlyOnTrains, forKey: "phoneOnlyOnTrains") }
    }
    /// nil until the person has said so. Limited data is only used while the Wi-Fi isn't good.
    var hasUnlimitedData = UserDefaults.standard.object(forKey: "hasUnlimitedData") as? Bool {
        didSet { UserDefaults.standard.set(hasUnlimitedData, forKey: "hasUnlimitedData") }
    }

    var isSetUp = UserDefaults.standard.bool(forKey: "isSetUp") {
        didSet { UserDefaults.standard.set(isSetUp, forKey: "isSetUp") }
    }

    let port = PortControl()
    let updates = Updates()
    /// Deutsche Bahn also has a login page we can discover without the Wi-Fi name.
    private(set) var portal: String?
    /// How often in a row we were fast on this Wi-Fi. Only trains take their Wi-Fi along.
    @ObservationIgnored private var fastFixes = 0
    /// On a train's Wi-Fi, with or without a portal that says more.
    var isOnTrain: Bool { train != nil || portal != nil || fastFixes >= 5 || network != nil }
    /// Of the Wi-Fi in use, when macOS tells.
    private var wifiName: String?
    private var network: TrainPortal? { wifiName.flatMap { TrainWiFi.networks[$0] } }
    @ObservationIgnored private var wifiGeneration = 0
    @ObservationIgnored private var lastLoginAttempt = Date.distantPast
    private(set) var offer: Offer?
    private(set) var isJoining = false
    private(set) var joinFailed = false
    private(set) var isLoggingIn = false
    @ObservationIgnored private var joinRule = JoinRule()
    @ObservationIgnored private var lastScan = Date.distantPast
    /// macOS only names networks for apps with location access.
    @ObservationIgnored private var hidesNames: Bool?
    /// Since when the train's Wi-Fi is there without the iPhone.
    @ObservationIgnored private var aloneSince: Date?
    /// The connection for which somebody has read that the iPhone would help.
    @ObservationIgnored private var toldAbout: String?
    @ObservationIgnored private var isOnTrip = false
    @ObservationIgnored private var tripRule = TripRule()
    @ObservationIgnored private var isChangingPort = false
    /// What the switches were last set for, so they're left alone when somebody changes them on the way.
    @ObservationIgnored private var portIsSetFor: Bool??
    /// The last time the app quit, it couldn't put the switches back, perhaps because the helper didn't answer.
    @ObservationIgnored private var doubtsHelper = UserDefaults.standard.object(forKey: Engine.savedDataBefore) != nil
    @ObservationIgnored private let startedAt = Date.now

    /// True while this app keeps the iPhone off.
    private(set) var phoneResting = UserDefaults.standard.bool(forKey: "phoneResting") {
        didSet { UserDefaults.standard.set(phoneResting, forKey: "phoneResting") }
    }
    @ObservationIgnored private var hotspotRule = HotspotRule()
    @ObservationIgnored private var changingPhone = false

    @ObservationIgnored private let interfaces = Interfaces()
    @ObservationIgnored private var tasks: [String: [Task<Void, Never>]] = [:]
    @ObservationIgnored private var policy = SwitchPolicy()
    @ObservationIgnored private var switching = false
    @ObservationIgnored private var store: Store?
    @ObservationIgnored private var trip: Int64 = 1
    @ObservationIgnored private var lastSampleAt = Date.distantPast
    @ObservationIgnored private var model = RouteModel(tracks: [])
    private var fix: (position: Coordinate, at: Date, source: String)?
    @ObservationIgnored private var trail: [Coordinate] = []
    @ObservationIgnored private let location = CLLocationManager()
    @ObservationIgnored private var lastLocationError = 0
    @ObservationIgnored private var lastFixNote = Date.distantPast
    @ObservationIgnored private var warnedUntil = Date.distantPast
    @ObservationIgnored private var offlineSince: Date?
    @ObservationIgnored private var lastTick = Date.now
    @ObservationIgnored private let verbose: Bool

    #if DEBUG
    static var folder = URL.applicationSupportDirectory.appending(path: "Railroam Debug")
    #else
    static let folder = URL.applicationSupportDirectory.appending(path: "Railroam")
    #endif
    /// False with `--watch` and `--picture`, which must not ask for permissions or show anything.
    private static let isApp = !CommandLine.arguments.contains { ["--watch", "--picture"].contains($0) }

    init(verbose: Bool = false) {
        self.verbose = verbose
        super.init()
    }

    func start() {
        do {
            try FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
            let store = try Store(path: Self.folder.appending(path: "journeys.sqlite").path)
            trip = try store.currentTrip(now: Date().timeIntervalSince1970)
            self.store = store
        } catch { problem = "Can't record: \(error)" }
        reloadModel()
        if Self.isApp {
            location.delegate = self
            location.desiredAccuracy = kCLLocationAccuracyBest
            // The setup asks for it the first time.
            if location.authorizationStatus != .notDetermined { location.startUpdatingLocation() }
        }
        port.refresh()
        Task {
            try? await Task.sleep(for: .seconds(3))
            readLocationAccess()
        }
        Task {
            while true {
                tick()
                try? await Task.sleep(for: .seconds(1))
            }
        }
        Task {
            while true {
                await pollTrain()
                try? await Task.sleep(for: .seconds(train == nil ? 20 : 4))
            }
        }
        if Self.isApp {
            Task {
                while true {
                    await lookForTrain()
                    try? await Task.sleep(for: .seconds(10))
                }
            }
        }
        Task {
            var lastCheck = Date.distantPast, generation = -1
            while true {
                // Right away when the train Wi-Fi appears or stops answering, otherwise now and then.
                let wifi = links.first { $0.service.isWiFi && $0.kind != .cellular }
                let working = wifi?.health.results.last?.ok == true
                if wifi != nil, generation != wifiGeneration || Date.now.timeIntervalSince(lastCheck) > (working ? 20 : 3) {
                    generation = wifiGeneration
                    lastCheck = .now
                    await visitPortal()
                    if generation == wifiGeneration { await pollStop() }
                }
                if wifi == nil { nextStop = nil }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    func askForLocation() {
        location.requestWhenInUseAuthorization()
        location.startUpdatingLocation()
    }

    func askForWarnings() async {
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        await readWarningAccess()
    }

    func readWarningAccess() async {
        guard Self.isApp else { return }
        warningAccess = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    private func reloadModel() {
        let current = trip
        Task.detached { [folder = Self.folder] in
            guard let store = try? Store(path: folder.appending(path: "journeys.sqlite").path),
                  let tracks = try? store.tracks(excluding: current) else { return }
            let model = RouteModel(tracks: tracks)
            await MainActor.run {
                self.model = model
                self.journeyCount = model.journeyCount
            }
        }
    }

    var needsLocationAccess: Bool { locationAccess != .authorizedAlways }
    var currentTrip: Int64 { trip }
    var position: Coordinate? { fix?.position }

    /// Where the train points, in degrees from north. Known once it has moved.
    var heading: Double? {
        guard let here = position else { return nil }
        let recorded = journeys.first { $0.id == trip }?.track.points.suffix(20).map(\.position) ?? []
        return (recorded + trail).last { (100...5000).contains($0.distance(to: here)) }?.bearing(to: here)
    }

    func loadJourneys() async {
        journeys = await Task.detached { [folder = Self.folder] in
            guard let store = try? Store(path: folder.appending(path: "journeys.sqlite").path) else { return [] }
            return ((try? store.journeys()) ?? []).map { Journey(id: $0.trip, track: $0.track, stats: $0.stats) }
        }.value
    }

    func loadStats() async {
        stats = await Task.detached { [folder = Self.folder, trip] in
            guard let store = try? Store(path: folder.appending(path: "journeys.sqlite").path),
                  let samples = try? store.samples(trip: trip) else { return nil }
            return JourneyStats(samples: samples, track: Track(samples: samples))
        }.value
    }

    private func note(_ name: String, _ detail: String) {
        if verbose { print(Date().formatted(date: .omitted, time: .standard), name, detail) }
        guard recordsJourneys || name == "recording" else { return }
        try? store?.log(trip: trip, time: Date().timeIntervalSince1970, name, detail)
    }

    // MARK: Links

    var activeLink: Link? { links.first { $0.service.device == activeDevice } }

    private func kind(of service: Service) -> LinkKind {
        // Every iPhone hotspot hands out 172.20.10.x, over USB as well as over Wi-Fi.
        if service.router.hasPrefix("172.20.10.") || service.name.contains("iPhone") { return .cellular }
        return service.isWiFi && isOnTrain ? .train : .wifi
    }

    private func tick() {
        let services = System.activeServices()
        activeDevice = System.primaryDevice()
        let wifi = services.first { $0.isWiFi && kind(of: $0) != .cellular }
        let name = wifi.flatMap { CWWiFiClient.shared().interface(withName: $0.device)?.ssid() }
        if name != wifiName || wifi.map({ Link(service: $0, kind: .wifi).id }) != wifiLink?.id {
            wifiGeneration += 1
            (train, nextStop, portal, fastFixes, wifiName) = (nil, nil, nil, 0, name)
            lastLoginAttempt = .distantPast
            if fix?.source == "portal" { (fix, kmh, hasPosition) = (nil, nil, false) }
        }
        let wanted = services.map { Link(service: $0, kind: kind(of: $0)) }
        for gone in links where !wanted.contains(where: { $0.id == gone.id }) {
            tasks.removeValue(forKey: gone.id)?.forEach { $0.cancel() }
            note("link-gone", gone.title)
        }
        links = wanted.map { new in
            guard var old = links.first(where: { $0.id == new.id }) else { return new }
            old.kind = new.kind
            return old
        }
        for link in links where tasks[link.id] == nil {
            guard let interface = interfaces[link.service.device] else { continue }
            note("link-up", "\(link.title) \(link.service.device)")
            let client = BoundClient(interface: interface)
            tasks[link.id] = watch(link.id, client) + (link.kind == .cellular ? [listenToPhone(client), findProvider(link.id, client)] : [])
        }
        updateForecast()
        isOnTrip = tripRule.isOnTrip(now: .now, onTrain: isOnTrain, kmh: fix.flatMap { Date.now.timeIntervalSince($0.at) < 60 ? kmh : nil })
        considerSwitch()
        considerPhone()
        considerPort()
        announce()
    }

    private func watch(_ id: String, _ client: BoundClient) -> [Task<Void, Never>] {
        [
            Task { [weak self] in
                let prober = Prober(client)
                while !Task.isCancelled {
                    let start = ContinuousClock.now
                    self?.update(id) { $0.health.waitingSince = .now }
                    let rtt = await prober.probe()
                    guard !Task.isCancelled, let self else { break }
                    received(id, rtt)
                    if rtt == nil {
                        let reach = await client.reach()
                        guard !Task.isCancelled else { break }
                        update(id) { $0.needsLogin = reach == .login }
                    }
                    let pause = 2 - (ContinuousClock.now - start).seconds
                    if pause > 0 { try? await Task.sleep(for: .seconds(pause)) }
                }
                await prober.stop()
            },
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(5))
                while !Task.isCancelled {
                    guard let self, let link = links.first(where: { $0.id == id }) else { break }
                    // The train may cap data, so test it less often and with less.
                    let light = link.kind == .train, costs = link.kind == .cellular && hasUnlimitedData == false
                    if !costs, links.count > 1 || isOnJourney, link.health.state == .good || link.health.state == .weak {
                        let kbps = await client.measureKbps(bytes: light ? 150_000 : 250_000)
                        guard !Task.isCancelled else { break }
                        if let kbps {
                            // Smooth it a little, single small downloads vary a lot.
                            update(id) { $0.health.kbps = $0.health.kbps.map { $0 * 0.4 + kbps * 0.6 } ?? kbps }
                            record(id, rtt: links.first { $0.id == id }?.health.medianRtt, kbps: kbps)
                        }
                    }
                    try? await Task.sleep(for: .seconds(light ? 90 : 45))
                }
            },
        ]
    }

    private func listenToPhone(_ client: BoundClient) -> Task<Void, Never> {
        Task { [weak self] in
            while !Task.isCancelled {
                for await report in client.phoneReports() { self?.heard(report) }
                if self?.phone != nil {
                    self?.phone = nil
                    self?.note("phone-app", "gone")
                }
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    /// iOS doesn't tell apps the provider any more, but the internet sees whose network we come from.
    private func findProvider(_ id: String, _ client: BoundClient) -> Task<Void, Never> {
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(4))
            while !Task.isCancelled {
                let name = await client.provider()
                guard !Task.isCancelled, let self else { break }
                if let name {
                    if links.first(where: { $0.id == id })?.provider != name { note("provider", name) }
                    update(id) { $0.provider = name }
                }
                // A second SIM can take over at any time.
                try? await Task.sleep(for: .seconds(name == nil ? 30 : 300))
            }
        }
    }

    private func heard(_ report: PhoneReport) {
        if phone == nil || phone?.network != report.network { note("phone-app", report.network ?? "no network name") }
        phone = report
        guard let position = report.position, position.isUsable, !isFresh("portal", 15) else { return }
        arrived(Coordinate(lat: position.lat, lon: position.lon), source: "phone", kmh: position.kmh)
    }

    /// The train's own GPS comes first, then the iPhone's, then what the Mac guesses from nearby Wi-Fi.
    private func isFresh(_ source: String, _ seconds: Double) -> Bool {
        fix.map { $0.source == source && Date.now.timeIntervalSince($0.at) < seconds } ?? false
    }

    private func update(_ id: String, _ change: (inout Link) -> Void) {
        guard let i = links.firstIndex(where: { $0.id == id }) else { return }
        change(&links[i])
    }

    private func received(_ id: String, _ rtt: Double?) {
        update(id) {
            $0.health.add(ProbeResult(time: .now, rttMs: rtt))
            if rtt != nil { $0.needsLogin = false }
        }
        record(id, rtt: rtt, kbps: nil)
    }

    // MARK: Switching

    private func considerSwitch() {
        guard autoSwitch, !switching, links.count > 1 else { return }
        let soon = forecast?.dropsSoon ?? []
        let target = policy.decide(
            now: .now, active: activeLink?.id,
            links: Dictionary(uniqueKeysWithValues: links.map { ($0.id, $0.health) }),
            dropsSoon: Set(links.filter { soon.contains($0.kind) }.map(\.id)),
            limited: hasUnlimitedData == false ? Set(links.filter { $0.kind == .cellular }.map(\.id)) : [])
        if let target, let link = links.first(where: { $0.id == target }) { use(link) }
    }

    /// Moves the link ahead of the other live ones and leaves every other service where it was.
    func use(_ link: Link) {
        guard !switching else { return }
        switching = true
        let from = activeLink?.title ?? "nothing", live = Set(links.map(\.service.name))
        Task {
            defer { switching = false }
            do {
                let order = try await System.networkOrder()
                guard let first = order.firstIndex(where: live.contains), order.contains(link.service.name) else {
                    throw NetError("\(link.service.name) is not in the network list")
                }
                rememberOriginal(order)
                var new = order.filter { $0 != link.service.name }
                new.insert(link.service.name, at: first)
                try await System.setNetworkOrder(new)
                lastSwitch = (link.title, .now)
                problem = nil
                note("switch", "\(from) -> \(link.title)")
                try? await Task.sleep(for: .seconds(1))
            } catch {
                problem = "Couldn't switch: \(error)"
                note("switch-failed", "\(error)")
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private static let phoneService = "iPhone USB"

    private func considerPhone() {
        hotspotRule.onlyOnTrains = phoneOnlyOnTrains
        let otherWorks = links.contains { $0.kind != .cellular && $0.health.state != .down && $0.health.state != .unknown }
        let allowed = hotspotRule.allowsPhone(now: .now, onTrain: isOnTrip, otherWorks: otherWorks)
        guard !changingPhone, allowed == phoneResting else { return }
        // Nothing to rest when no iPhone is plugged in.
        if !allowed, !links.contains(where: { $0.service.name == Self.phoneService }) { return }
        changingPhone = true
        Task {
            await setPhone(allowed)
            try? await Task.sleep(for: .seconds(5))
            changingPhone = false
        }
    }

    private func setPhone(_ on: Bool) async {
        do {
            try await System.setEnabled(Self.phoneService, on)
            phoneResting = !on
            note("phone", on ? "on" : "resting")
        } catch { note("phone-failed", "\(error)") }
    }

    private static let savedDataBefore = "savedDataBefore"

    /// On a journey, or when it may always be used, the iPhone has to be ready at any time, and unlimited data needn't be saved.
    /// Afterwards both switches go back, also after a crash.
    private func considerPort() {
        guard !isChangingPort, port.access == .allowed else { return }
        let before = UserDefaults.standard.object(forKey: Self.savedDataBefore) as? Bool
        if isOnTrip || !phoneOnlyOnTrains {
            guard portIsSetFor != .some(hasUnlimitedData), let now = PhonePort.read() else { return }
            let wanted = PhonePort(savesData: hasUnlimitedData == true ? false : before ?? now.savesData, isOnlyOnWhenNeeded: false)
            // Asking again, even for the same, finds a broken helper while there's time to repair it. Quitting is too late.
            if wanted == now, !doubtsHelper { portIsSetFor = .some(hasUnlimitedData) } else { change(from: now, to: wanted, savedDataBefore: before ?? now.savesData) }
        } else if let before, Date.now.timeIntervalSince(startedAt) > 60 {
            isChangingPort = true
            Task {
                await resetPort(before)
                isChangingPort = false
            }
        }
    }

    private func change(from now: PhonePort, to wanted: PhonePort, savedDataBefore: Bool) {
        isChangingPort = true
        doubtsHelper = false
        let unlimited = hasUnlimitedData
        UserDefaults.standard.set(savedDataBefore, forKey: Self.savedDataBefore)
        Task {
            defer { isChangingPort = false }
            do {
                try await port.set(wanted)
                portIsSetFor = .some(unlimited)
                note("iphone-settings", "low data \(now.savesData) -> \(wanted.savesData), only when needed \(now.isOnlyOnWhenNeeded) -> false")
            } catch {
                note("iphone-settings-failed", "\(error)")
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    /// "Disable unless needed" is what macOS starts with and what keeps the hotspot unused at a desk.
    private func resetPort(_ savedData: Bool) async {
        do {
            try await port.set(PhonePort(savesData: savedData, isOnlyOnWhenNeeded: true))
            UserDefaults.standard.removeObject(forKey: Self.savedDataBefore)
            portIsSetFor = nil
            note("iphone-settings", "reset")
        } catch {
            note("iphone-settings-failed", "\(error)")
            try? await Task.sleep(for: .seconds(60))
        }
    }

    private func rememberOriginal(_ order: [String]) {
        if UserDefaults.standard.stringArray(forKey: "originalOrder") == nil {
            UserDefaults.standard.set(order, forKey: "originalOrder")
        }
    }

    /// Puts everything back the way it was before the journey.
    func restore() async {
        if phoneResting { await setPhone(true) }
        if let original = UserDefaults.standard.stringArray(forKey: "originalOrder"), let current = try? await System.networkOrder() {
            let restored = original.filter(current.contains) + current.filter { !original.contains($0) }
            if restored != current { try? await System.setNetworkOrder(restored) }
            UserDefaults.standard.removeObject(forKey: "originalOrder")
        }
        // Last, because the helper could take its time to answer.
        if let before = UserDefaults.standard.object(forKey: Self.savedDataBefore) as? Bool, port.access == .allowed, !isChangingPort {
            isChangingPort = true
            await resetPort(before)
        }
    }

    // MARK: Train login

    /// Any Wi-Fi but the iPhone's.
    private var wifiLink: Link? { links.first { $0.service.isWiFi && $0.kind != .cellular } }
    private var wifiClient: BoundClient? { wifiLink.flatMap { interfaces[$0.service.device] }.map(BoundClient.init) }

    private func visitPortal() async {
        guard !isLoggingIn, let client = wifiClient else { return }
        if let network, !network.usesDBLogin {
            guard autoLogin, network.loginPage != nil, wifiLink?.needsLogin == true,
                  Date.now.timeIntervalSince(lastLoginAttempt) > 60 else { return }
            _ = await logIn(automatically: true)
        } else if let found = await dbPortal(client), !found.isLoggedIn, autoLogin {
            _ = await logIn(automatically: true, db: found)
        }
    }

    private func dbPortal(_ client: BoundClient) async -> BoundClient.Portal? {
        let generation = wifiGeneration
        guard wifiName == nil || network?.usesDBLogin == true,
              let found = await client.portal(first: portal, knownNetwork: network != nil), generation == wifiGeneration else { return nil }
        if portal != found.host { note("portal", found.host) }
        portal = found.host
        return found
    }

    /// False when a person has to do it on the login page.
    func logIn(automatically: Bool = false, db: BoundClient.Portal? = nil) async -> Bool {
        guard let id = wifiLink?.id, let client = wifiClient, !isLoggingIn else { return false }
        let generation = wifiGeneration
        isLoggingIn = true
        defer { isLoggingIn = false }
        if let network, !network.usesDBLogin {
            guard network.loginPage != nil, await client.reach() == .login, generation == wifiGeneration,
                  !automatically || autoLogin else { return false }
            lastLoginAttempt = .now
            note("login", "needed")
            guard await client.acceptTerms(on: network, stillConnected: { @MainActor in
                generation == self.wifiGeneration && (!automatically || self.autoLogin)
            }) else { return false }
        } else {
            let login: BoundClient.Portal? = if let db { db } else { await dbPortal(client) }
            guard let found = login, generation == wifiGeneration else { return false }
            if found.isLoggedIn {
                update(id) { $0.needsLogin = false }
                return true
            }
            guard !automatically || autoLogin else { return false }
            note("login", found.isForm ? "needed, form" : "needed")
            guard await client.acceptTerms(of: found) else {
                note("login", "failed")
                return false
            }
        }
        // A successful submission doesn't mean the train has opened the connection yet.
        for _ in 0..<5 {
            guard generation == wifiGeneration else { return false }
            if await client.reach() == .online, generation == wifiGeneration {
                note("login", "done")
                update(id) { $0.needsLogin = false }
                return true
            }
            try? await Task.sleep(for: .seconds(1))
        }
        note("login", "accepted, but still closed")
        return false
    }

    /// What the login page needs: the Wi-Fi to load it over, and where it is.
    var loginPage: (client: BoundClient, url: URL)? {
        wifiClient.map { ($0, network?.loginPage ?? URL(string: portal.map { "https://\($0)/" } ?? "http://captive.apple.com/hotspot-detect.html")!) }
    }

    func loggedIn() {
        note("login", "done on the page")
        if let id = wifiLink?.id { update(id) { $0.needsLogin = false } }
    }

    // MARK: Offers

    private func lookForTrain() async {
        guard !isJoining else { return }
        if let wifi = wifiLink {
            // Any other Wi-Fi was somebody's choice.
            guard wifi.kind == .train, !links.contains(where: { $0.kind == .cellular }), !phoneResting else {
                (offer, aloneSince) = (nil, nil)
                return
            }
            // An iPhone that's already plugged in takes a moment to show up.
            if aloneSince == nil { aloneSince = .now }
            if let aloneSince, Date.now.timeIntervalSince(aloneSince) > 20, toldAbout != wifi.id { propose(.plugIn) }
            return
        }
        aloneSince = nil
        // macOS listens about once a minute by itself. Doing it more often would interrupt the iPhone's hotspot.
        let scans = links.isEmpty && Date.now.timeIntervalSince(lastScan) > 60
        if scans { lastScan = .now }
        let (nearby, hidesNames) = await Task.detached { () -> ([String: Int], Bool) in
            guard let interface = CWWiFiClient.shared().interface(), interface.powerOn() else { return ([:], false) }
            var networks = interface.cachedScanResults() ?? []
            if scans, let heard = try? interface.scanForNetworks(withName: nil) { networks = heard }
            let named = networks.reduce(into: [String: Int]()) { all, network in
                if let name = network.ssid { all[name] = max(all[name] ?? -100, network.rssiValue) }
            }
            return (named, named.isEmpty && !networks.isEmpty)
        }.value
        if hidesNames != self.hidesNames {
            self.hidesNames = hidesNames
            note("wifi-names", hidesNames ? "hidden" : "readable")
        }
        guard wifiLink == nil, !isJoining else { return }
        if let name = joinRule.offer(now: .now, nearby: nearby) { propose(.join(name)) } else { offer = nil }
    }

    private func propose(_ new: Offer) {
        guard offer != new else { return }
        joinFailed = false
        offer = new
        note("offer", "\(new)")
    }

    func decline() {
        switch offer {
        case .join(let name)?: joinRule.decline(name, now: .now)
        case .plugIn?: toldAbout = wifiLink?.id
        case nil: break
        }
        offer = nil
    }

    func join() {
        guard case .join(let name)? = offer, !isJoining else { return }
        (isJoining, joinFailed) = (true, false)
        Task {
            let problem = await Task.detached { () -> String? in
                do {
                    guard let interface = CWWiFiClient.shared().interface(),
                          let best = try interface.scanForNetworks(withName: name).max(by: { $0.rssiValue < $1.rssiValue }) else { return "not found" }
                    try interface.associate(to: best, password: nil)
                    return nil
                } catch { return "\(error)" }
            }.value
            note("join", problem ?? name)
            (isJoining, joinFailed) = (false, problem != nil)
            if problem == nil { offer = nil }
        }
    }

    // MARK: Position and recording

    /// A journey needs the phone or the train's Wi-Fi. At a desk nothing is stored.
    var isOnJourney: Bool { links.contains { $0.kind != .wifi } }
    var isRecording: Bool { store != nil && recordsJourneys && isOnJourney }

    private func pollStop() async {
        let generation = wifiGeneration
        guard let client = wifiClient, let source = network ?? (train != nil ? .ice : nil),
              let address = source.journey else { return }
        let data = await client.feed(address)
        guard generation == wifiGeneration else { return }
        nextStop = data.flatMap { source.nextStop($0) }
    }

    private func pollTrain() async {
        guard let client = wifiClient else {
            train = nil
            return
        }
        // With the name hidden, retain ICE discovery but don't probe every operator.
        guard let source = network ?? (wifiName == nil || portal != nil ? .ice : nil) else { return }
        let generation = wifiGeneration
        var status: TrainStatus?, railnetStop: NextStop?
        for address in source.positions {
            let data = await client.feed(address)
            guard generation == wifiGeneration else { return }
            guard let data else { continue }
            if source == .railnet, railnetStop == nil { railnetStop = source.nextStop(data) }
            status = source.status(data)
            if status != nil { break }
        }
        if source == .railnet { nextStop = railnetStop }
        guard let status else {
            // Keep the last status through a short hiccup of the portal.
            if let fix, fix.source == "portal", Date.now.timeIntervalSince(fix.at) < 60 { return }
            train = nil
            return
        }
        if status.now != train?.now || status.next != train?.next {
            note("train-uplink", "\(status.now ?? "?") then \(status.next ?? "?") in \(status.nextIn ?? -1)")
        }
        train = status
        if let position = status.position {
            // A moving train with an unchanged position means GPS is stuck, not fresh.
            if position != fix?.position || (status.kmh ?? 0) < 5 {
                arrived(position, source: "portal", kmh: status.kmh)
            }
        }
    }

    private func arrived(_ position: Coordinate, source: String, kmh: Double?) {
        fix = (position, .now, source)
        hasPosition = true
        self.kmh = kmh
        fastFixes = isOnTrain || wifiLink == nil ? fastFixes : (kmh ?? 0) > 60 ? fastFixes + 1 : 0
        if let last = trail.last {
            if last.distance(to: position) > 150 { trail.append(position) }
        } else { trail.append(position) }
        if trail.count > 200 { trail.removeFirst(100) }
    }

    private func record(_ id: String, rtt: Double?, kbps: Double?) {
        guard let link = links.first(where: { $0.id == id }), link.kind != .wifi, let store else { return }
        // The Mac slept or the break was long: this is a new journey. Also while nothing is recorded,
        // because the last journey is only used for warnings once it's over.
        let wasLong = Date.now.timeIntervalSince(lastSampleAt) > 1800
        if recordsJourneys || wasLong { lastSampleAt = .now }
        if wasLong,
           let next = try? store.currentTrip(now: Date().timeIntervalSince1970), next != trip {
            trip = next
            trail = []
            reloadModel()
        }
        guard recordsJourneys else { return }
        let position = fix.flatMap { Date.now.timeIntervalSince($0.at) < 900 ? $0 : nil }
        do {
            try store.insert(
                Sample(trip: trip, time: Date().timeIntervalSince1970, kind: link.kind, rttMs: rtt, kbps: kbps,
                       rssi: link.service.isWiFi ? wifiSignal() : nil,
                       rating: link.kind == .train ? train?.now : phone?.network, provider: link.provider, position: position?.position,
                       kmh: kmh, active: link.service.device == activeDevice),
                source: position?.source)
        } catch { problem = "Recording failed: \(error)" }
    }

    /// dBm. macOS has no way to ask an iPhone for its cellular signal.
    private func wifiSignal() -> Double? {
        CWWiFiClient.shared().interface().map { Double($0.rssiValue()) }.flatMap { $0 < 0 ? $0 : nil }
    }

    // MARK: Forecast

    private func updateForecast() {
        guard let fix, Date.now.timeIntervalSince(fix.at) < 900 else {
            forecast = nil
            return
        }
        var recent = trail
        if recent.last != fix.position { recent.append(fix.position) }
        forecast = model.forecast(recent: recent, age: Date.now.timeIntervalSince(fix.at), kinds: Set(links.map(\.kind)))
    }

    private func announce() {
        // The Mac slept. That's no gap anybody waited through.
        if Date.now.timeIntervalSince(lastTick) > 60 { offlineSince = nil }
        lastTick = .now
        let offline = !links.isEmpty && links.allSatisfy { $0.health.state == .down }
        if offline, offlineSince == nil {
            offlineSince = .now
            note("offline", forecast?.nextDrop.map { "back in \($0.endsIn ?? -1)" } ?? "not predicted")
        } else if !offline, let since = offlineSince, links.contains(where: { $0.health.results.last?.ok == true }) {
            let seconds = Date.now.timeIntervalSince(since)
            offlineSince = nil
            note("online", "after \(Int(seconds)) s")
            if seconds > 45 { notify("You're back online", "The connection was gone for \(Self.span(seconds)).") }
        }
        // Tell people early enough to send or load something, and only about gaps that matter.
        guard let drop = forecast?.nextDrop, drop.startsIn > 5, drop.startsIn <= 150, Date.now > warnedUntil else { return }
        let length = drop.endsIn.map { $0 - drop.startsIn }
        guard length ?? 60 >= 20 else { return }
        warnedUntil = Date.now + (drop.endsIn ?? drop.startsIn + 120) + 20
        note("warning", "in \(Int(drop.startsIn)) s for \(Int(length ?? -1)) s")
        notify("Connection drops in about \(Self.span(drop.startsIn))",
               length.map { "It should be back about \(Self.span($0)) later." } ?? "It's not clear yet when it will be back.")
    }

    private func notify(_ title: String, _ body: String) {
        guard Self.isApp else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "drop", content: content, trigger: nil))
    }

    static func span(_ seconds: Double) -> String {
        seconds < 90 ? "\(max(5, Int((seconds / 5).rounded()) * 5)) seconds" : "\(Int((seconds / 60).rounded())) minutes"
    }

    var isOffline: Bool { offlineSince != nil }

    #if DEBUG
    func use(_ link: Link, pretending: Bool) { activeDevice = link.service.device }
    func propose(_ new: Offer, pretending: Bool) { offer = new }
    func preview(only devices: [String]) { links.removeAll { !devices.contains($0.service.device) } }

    /// Pretends to be on the last recorded journey once more.
    func rehearse(at share: Double) async {
        await loadJourneys()
        trip = journeys.last?.id ?? trip
        guard let track = journeys.last?.track else { return }
        model = RouteModel(tracks: journeys.map(\.track))
        journeyCount = journeys.count
        let index = Int(Double(track.points.count - 1) * share)
        for point in track.points[...index] { arrived(point.position, source: "portal", kmh: 200) }
        forecast = model.forecast(recent: trail, age: 0, kinds: Set(track.points.flatMap(\.readings.keys)))
    }

    func preview(links: [Link], active: String, forecast: Forecast?, train: TrainStatus?, nextStop: NextStop?, journeys: Int) {
        self.links = links
        activeDevice = active
        self.forecast = forecast
        self.train = train
        kmh = train?.kmh
        self.nextStop = nextStop
        // Never the real recordings.
        store = try? Store(path: FileManager.default.temporaryDirectory.appending(path: "rehearsal-\(getpid()).sqlite").path)
        journeyCount = journeys
        hasPosition = true
    }

    /// Goes through the real recording with the switch off, on, off and on again, 40 minutes after the last journey.
    func rehearseRecording() throws {
        guard let store, let link = links.first else { return }
        try store.insert(Sample(trip: trip, time: Date().timeIntervalSince1970 - 2400, kind: .train, rttMs: 50, position: nil), source: nil)
        print("before:", try store.sampleCount(), "sample, journey \(trip)")
        for on in [false, true, false, true] {
            recordsJourneys = on
            for _ in 0..<5 { record(link.id, rtt: 50, kbps: nil) }
            note("rehearsal", on ? "on" : "off")
            print(on ? "on: " : "off:", try store.sampleCount(), "samples, journey \(trip), recording: \(isRecording)")
        }
    }
    #endif
}

extension Engine: CLLocationManagerDelegate {
    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        if let l = locations.last {
            let detail = "accuracy \(Int(l.horizontalAccuracy)) m, age \(Int(-l.timestamp.timeIntervalSinceNow)) s, speed \(Int(l.speed))"
            Task { @MainActor in
                guard Date.now.timeIntervalSince(lastFixNote) > 60 else { return }
                lastFixNote = .now
                note("mac-position", detail)
            }
        }
        guard let l = locations.last, l.horizontalAccuracy > 0, l.horizontalAccuracy < 500, l.timestamp.timeIntervalSinceNow > -10 else { return }
        let position = Coordinate(lat: l.coordinate.latitude, lon: l.coordinate.longitude), speed = l.speed
        Task { @MainActor in
            // The train's own GPS is better than guessing from nearby Wi-Fi.
            if train != nil && fix?.source == "portal" || isFresh("phone", 60) { return }
            if let fix, position.distance(to: fix.position) > 500 + 100 * Date.now.timeIntervalSince(fix.at) { return }
            arrived(position, source: "mac", kmh: speed >= 0 ? speed * 3.6 : nil)
        }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        let code = (error as? CLError)?.code.rawValue ?? -1
        Task { @MainActor in
            guard code != lastLocationError else { return }
            lastLocationError = code
            note("location-error", "\(code)")
        }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in readLocationAccess() }
    }

    private func readLocationAccess() {
        locationAccess = location.authorizationStatus
        note("location-access", "\(locationAccess.rawValue)")
        if locationAccess == .authorizedAlways { location.startUpdatingLocation() }
    }
}
