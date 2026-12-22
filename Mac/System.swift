import Foundation
import Network
import SystemConfiguration

struct Service: Sendable, Equatable {
    var name: String
    var device: String
    var address: String
    var router: String
    var isWiFi: Bool
}

enum System {
    /// Asks networksetup rather than SystemConfiguration, which also lists hidden ports
    /// that networksetup then refuses to take back.
    static func networkOrder() async throws -> [String] {
        try await networksetup(["-listnetworkserviceorder"]).split(separator: "\n").compactMap {
            // "(3) Wi-Fi", or "(*) iPhone USB" when turned off
            guard let match = $0.wholeMatch(of: /\((\d+|\*)\) (.+)/) else { return nil }
            return String(match.2)
        }
    }

    /// Wi-Fi, iPhone USB and other real adapters that have an address right now.
    static func activeServices() -> [Service] {
        guard let store = SCDynamicStoreCreate(nil, "Railroam" as CFString, nil, nil),
              let prefs = SCPreferencesCreate(nil, "Railroam" as CFString, nil),
              let services = SCNetworkServiceCopyAll(prefs) as? [SCNetworkService] else { return [] }
        return services.compactMap { service in
            guard let id = SCNetworkServiceGetServiceID(service) as String?,
                  let name = SCNetworkServiceGetName(service) as String?,
                  let port = SCNetworkServiceGetInterface(service),
                  let ip = SCDynamicStoreCopyValue(store, "State:/Network/Service/\(id)/IPv4" as CFString) as? [String: Any],
                  let device = ip["InterfaceName"] as? String, device.hasPrefix("en"),
                  let router = ip["Router"] as? String,
                  let address = (ip["Addresses"] as? [String])?.first else { return nil }
            return Service(name: name, device: device, address: address, router: router,
                           isWiFi: SCNetworkInterfaceGetInterfaceType(port) == kSCNetworkInterfaceTypeIEEE80211)
        }
    }

    static func primaryDevice() -> String? {
        guard let store = SCDynamicStoreCreate(nil, "Railroam" as CFString, nil, nil),
              let ip = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
        else { return nil }
        return ip["PrimaryInterface"] as? String
    }

    static func setNetworkOrder(_ names: [String]) async throws {
        _ = try await networksetup(["-ordernetworkservices"] + names)
    }

    static func setEnabled(_ name: String, _ on: Bool) async throws {
        _ = try await networksetup(["-setnetworkserviceenabled", name, on ? "on" : "off"])
    }

    private static func networksetup(_ arguments: [String]) async throws -> String {
        try await Task.detached {
            let process = Process(), output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/sbin/networksetup")
            process.arguments = arguments
            process.standardOutput = output
            process.standardError = output
            try process.run()
            let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            process.waitUntilExit()
            // networksetup reports some errors with exit code 0.
            guard process.terminationStatus == 0, !text.contains("Error") else {
                throw NetError(text.trimmingCharacters(in: .whitespacesAndNewlines))
            }
            return text
        }.value
    }
}

/// NWConnection can only be pinned with an NWInterface, and only a path monitor hands those out.
final class Interfaces: @unchecked Sendable {
    private let lock = NSLock()
    private var known: [String: NWInterface] = [:]
    private let monitors: [NWPathMonitor] = [
        NWPathMonitor(), NWPathMonitor(requiredInterfaceType: .wifi), NWPathMonitor(requiredInterfaceType: .wiredEthernet),
        NWPathMonitor(requiredInterfaceType: .cellular), NWPathMonitor(requiredInterfaceType: .other),
    ]

    init() {
        for monitor in monitors {
            monitor.pathUpdateHandler = { [weak self] path in
                guard let self else { return }
                lock.withLock { for i in path.availableInterfaces { self.known[i.name] = i } }
            }
            monitor.start(queue: .global(qos: .utility))
        }
    }

    subscript(name: String) -> NWInterface? { lock.withLock { known[name] } }
}
