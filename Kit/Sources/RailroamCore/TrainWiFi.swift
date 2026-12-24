import Foundation

/// Only contact a train's portal on its own network. Some hosts also serve public websites.
public enum TrainWiFi {
    public static let networks: [String: TrainPortal] = [
        "WIFIonICE": .ice, "WIFI@DB": .regional, "WiFi@DB": .regional,
        "metronom free WLAN": .metronom, "OEBB": .railnet,
        "_SNCF_WIFI_INOUI": .inoui, "_SNCF_WIFI_INTERCITES": .intercites,
        "NormandieTrainConnecte": .normandie, "_WIFI_LYRIA": .lyria, "OUIFI": .ouigo,
        "CDWiFi": .cd, "MAVSTART-WIFI": .mav,
        "EurostarTrainsWiFi": .eurostar, "THALYSNET": .icomera, "SJ": .icomera,
        "WiFi Frecciarossa.": .icomera, "wififrecceplus2": .icomera, "PORTALEFRECCE": .icomera,
        "FlixTrain": .flix, "FlixTrain Wi-Fi": .flix, "SBB-Free": .sbb, "SBB-FREE": .sbb,
    ]
    public static let names = Set(networks.keys)
}

public enum TrainPortal: Sendable {
    case ice, regional, metronom, railnet, inoui, intercites, normandie, lyria, ouigo, cd, mav, eurostar, icomera, flix, sbb

    var base: String {
        switch self {
        case .ice: "https://iceportal.de/api1/rs"
        case .metronom: "http://wifi.metronom.de"
        case .regional: "https://zugportal.de/@prd/zupo-travel-information/api/public/ri"
        case .railnet: "https://railnet.oebb.at"
        case .inoui: "https://wifi.sncf/router/api"
        case .intercites: "https://wifi.intercites.sncf/router/api"
        case .normandie: "https://wifi.normandie.fr/router/api"
        case .lyria: "https://wifi.tgv-lyria.com"
        case .ouigo: "https://ouifi.ouigo.com:8084"
        case .cd: "http://cdwifi.cz/portal/api"
        case .mav: "http://portal.mav.hu/portal/api"
        case .eurostar, .icomera: "https://www.ombord.info"
        case .flix: "https://media.flixtrain.com/services/pis/v1"
        case .sbb: "https://onboard.sbb.ch/services/pis/v1"
        }
    }

    public var positions: [String] {
        switch self {
        case .ice: [base + "/status"]
        case .regional, .metronom: []
        case .railnet: [base + "/assets/media/fis/combined.json", base + "/assets/modules/fis/combined.json", base + "/api/gps"]
        case .inoui, .intercites, .normandie: [base + "/train/gps"]
        case .lyria: [base + "/api/train/gps/position/"] + TrainPortal.inoui.positions
        case .ouigo: [base + "/api/gps"]
        case .cd, .mav: [base + "/vehicle/realtime"]
        case .eurostar, .icomera: [base + "/api/jsonp/position/"]
        case .flix: [base + "/position", "https://media.flixbus.com/services/pis/v1/position"]
        case .sbb: [base + "/position"]
        }
    }

    public var journey: String? {
        switch self {
        case .ice: base + "/trip"
        case .regional: base + "/journey"
        case .inoui, .intercites, .normandie: base + "/train/details"
        case .lyria: TrainPortal.inoui.journey
        case .cd, .mav: base + "/timetable/connexion/current?locale=en_GB"
        case .sbb: base + "/journey"
        default: nil // Railnet includes the stop with the position.
        }
    }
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
