import Foundation
import Observation
import PhonePort
import ServiceManagement

/// Talks to the helper that may change the two iPhone switches in macOS' network settings.
@MainActor @Observable
final class PortControl {
    enum Access { case notAsked, waiting, allowed }
    private(set) var access = Access.notAsked
    private(set) var problem: String?

    private var service: SMAppService? { Identity.own.map { .daemon(plistName: $0.helper + ".plist") } }

    func refresh() {
        access = switch service?.status {
        case .enabled: .allowed
        case .requiresApproval: .waiting
        default: .notAsked
        }
        if access == .allowed { problem = nil }
    }

    /// macOS wants the person to switch the helper on in System Settings.
    func allow() {
        problem = nil
        guard let service else { return problem = "Only works in a signed app." }
        do { try service.register() } catch {
            // Also thrown while the approval is still missing.
            if service.status != .requiresApproval, service.status != .enabled { problem = error.localizedDescription }
        }
        refresh()
        if access == .waiting { SMAppService.openSystemSettingsLoginItems() }
    }

    func set(_ port: PhonePort) async throws {
        guard let own = Identity.own else { throw NetError("The app isn't signed.") }
        let connection = NSXPCConnection(machServiceName: own.helper, options: .privileged)
        connection.setCodeSigningRequirement(own.requirement(for: own.helper))
        connection.remoteObjectInterface = NSXPCInterface(with: PhonePortHelper.self)
        connection.resume()
        defer { connection.invalidate() }
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
            let proxy = connection.remoteObjectProxyWithErrorHandler { done.resume(throwing: $0) } as? PhonePortHelper
            guard let proxy else { return done.resume(throwing: NetError("No helper")) }
            proxy.set(savesData: port.savesData, isOnlyOnWhenNeeded: port.isOnlyOnWhenNeeded) { problem in
                if let problem { done.resume(throwing: NetError(problem)) } else { done.resume() }
            }
        }
    }
}
