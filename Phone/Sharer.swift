import CoreLocation
import CoreTelephony
import Network
import Observation
import os
import RailroamCore

/// Tells the Mac on this phone's hotspot where the train is.
///
/// GPS only runs while the hotspot is in use. In between, iOS wakes the app every few
/// kilometres, just long enough to check whether a Mac has shown up.
@MainActor @Observable
final class Sharer: NSObject {
    private(set) var access = CLAuthorizationStatus.notDetermined
    /// False if only the approximate location is allowed.
    private(set) var isPrecise = true
    private(set) var location: CLLocation?
    private(set) var network: String?
    private(set) var isConnected = false
    private(set) var isHotspotUsed = false

    var isOn = UserDefaults.standard.object(forKey: "isOn") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(isOn, forKey: "isOn")
            update()
        }
    }

    @ObservationIgnored private let manager = CLLocationManager()
    @ObservationIgnored private let telephony = CTTelephonyNetworkInfo()
    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private var macs: [NWConnection] = []
    @ObservationIgnored private var isTracking = false
    @ObservationIgnored private var lastNeeded = Date.distantPast
    @ObservationIgnored private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Railroam", category: "share")

    func start() {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBest
        manager.activityType = .otherNavigation
        manager.pausesLocationUpdatesAutomatically = false
        manager.allowsBackgroundLocationUpdates = true
        Task {
            while true {
                update()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func askForAccess() {
        if access == .notDetermined { manager.requestWhenInUseAuthorization() } else { manager.requestAlwaysAuthorization() }
    }

    private var isAllowed: Bool { access == .authorizedAlways || access == .authorizedWhenInUse }

    private func update() {
        isHotspotUsed = Self.hasAddress(PhoneReport.phone)
        network = telephony.dataServiceIdentifier.flatMap { telephony.serviceCurrentRadioAccessTechnology?[$0] }.map(Self.name)
        guard isOn, isAllowed else { return stop() }
        if isHotspotUsed { lastNeeded = .now }
        // Short breaks are normal, for example while the Mac switches or sleeps.
        guard Date.now.timeIntervalSince(lastNeeded) < 300 else { return stop() }
        if !isTracking {
            isTracking = true
            manager.startUpdatingLocation()
            log.notice("GPS on")
        }
        if listener == nil { listen() }
        send()
    }

    private func stop() {
        macs.forEach { $0.cancel() }
        macs = []
        isConnected = false
        listener?.cancel()
        listener = nil
        guard isTracking else { return }
        isTracking = false
        manager.stopUpdatingLocation()
        location = nil
        log.notice("GPS off")
    }

    // MARK: Mac

    private func listen() {
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 5
        tcp.keepaliveInterval = 2
        tcp.keepaliveCount = 3
        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.allowLocalEndpointReuse = true
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        guard let listener = try? NWListener(using: parameters, on: .init(integerLiteral: PhoneReport.port)) else { return }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            MainActor.assumeIsolated {
                guard case .failed(let error) = state, let self else { return }
                self.log.error("Listener failed: \(error)")
                if self.listener === listener { self.listener = nil }
            }
        }
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated { self?.accept(connection) }
        }
        listener.start(queue: .main)
        self.listener = listener
    }

    private func accept(_ connection: NWConnection) {
        // The position is for devices on this hotspot, not for others in the same Wi-Fi.
        guard case .hostPort(.ipv4(let address), _) = connection.endpoint, "\(address)".hasPrefix(PhoneReport.network) else {
            log.notice("Turned away a device that isn't on the hotspot")
            return connection.cancel()
        }
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            MainActor.assumeIsolated {
                guard let self, let connection else { return }
                switch state {
                case .ready:
                    self.log.notice("Mac connected")
                    self.send()
                case .failed, .cancelled:
                    self.macs.removeAll { $0 === connection }
                    self.isConnected = !self.macs.isEmpty
                default: break
                }
            }
        }
        macs.append(connection)
        isConnected = true
        connection.start(queue: .main)
    }

    private func send() {
        guard !macs.isEmpty else { return }
        let position = location.map {
            PhoneReport.Position(lat: $0.coordinate.latitude, lon: $0.coordinate.longitude, accuracy: $0.horizontalAccuracy,
                                 kmh: $0.speed >= 0 ? $0.speed * 3.6 : nil, age: max(0, -$0.timestamp.timeIntervalSinceNow))
        }
        let line = PhoneReport(position: position, network: network).line
        for mac in macs where mac.state == .ready {
            mac.send(content: line, completion: .contentProcessed { error in if error != nil { mac.cancel() } })
        }
    }

    // MARK: Phone

    private static func hasAddress(_ wanted: String) -> Bool {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { return false }
        defer { freeifaddrs(list) }
        return sequence(first: list, next: { $0?.pointee.ifa_next }).prefix { $0 != nil }.contains { entry in
            guard let address = entry?.pointee.ifa_addr, address.pointee.sa_family == sa_family_t(AF_INET) else { return false }
            var name = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            getnameinfo(address, socklen_t(address.pointee.sa_len), &name, socklen_t(name.count), nil, 0, NI_NUMERICHOST)
            return String(cString: name) == wanted
        }
    }

    private static func name(_ technology: String) -> String {
        switch technology {
        case CTRadioAccessTechnologyNR, CTRadioAccessTechnologyNRNSA: "5G"
        case CTRadioAccessTechnologyLTE: "LTE"
        case CTRadioAccessTechnologyEdge: "EDGE"
        case CTRadioAccessTechnologyGPRS: "GPRS"
        default: "3G"
        }
    }
}

extension Sharer: CLLocationManagerDelegate {
    nonisolated func locationManager(_: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        MainActor.assumeIsolated {
            if isTracking {
                if let new = locations.last, new.isGood != location?.isGood { log.notice("Accuracy \(Int(new.horizontalAccuracy)) m") }
                location = locations.last
            }
            update()
        }
    }

    nonisolated func locationManager(_: CLLocationManager, didFailWithError error: Error) {
        MainActor.assumeIsolated { log.error("Location: \(error.localizedDescription)") }
    }

    nonisolated func locationManagerDidChangeAuthorization(_: CLLocationManager) {
        MainActor.assumeIsolated {
            access = manager.authorizationStatus
            isPrecise = manager.accuracyAuthorization == .fullAccuracy
            log.notice("Access \(self.access.rawValue), precise \(self.isPrecise)")
            // Wakes the app now and then, so it notices a Mac without being opened first.
            if access == .authorizedAlways { manager.startMonitoringSignificantLocationChanges() }
            update()
        }
    }
}

extension CLLocation {
    /// Good enough to say where on the line the train is. The Mac ignores anything worse.
    var isGood: Bool { PhoneReport.Position(lat: 0, lon: 0, accuracy: horizontalAccuracy, kmh: nil, age: 0).isUsable }
}
