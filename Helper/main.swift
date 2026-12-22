import Foundation
import PhonePort

/// Runs as root, because macOS lets nobody else change these two switches without a password.
/// It can do nothing else, and only Railroam can talk to it. macOS starts it when it's needed.
final class Service: NSObject, NSXPCListenerDelegate, PhonePortHelper {
    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: PhonePortHelper.self)
        connection.exportedObject = self
        connection.resume()
        return true
    }

    func set(savesData: Bool, isOnlyOnWhenNeeded: Bool, reply: @escaping @Sendable (String?) -> Void) {
        do {
            try PhonePort(savesData: savesData, isOnlyOnWhenNeeded: isOnlyOnWhenNeeded).write()
            reply(nil)
        } catch { reply("\(error)") }
    }
}

guard let own = Identity.own else {
    NSLog("RailroamHelper isn't signed, so it can't tell who is calling.")
    exit(1)
}
let service = Service()
let listener = NSXPCListener(machServiceName: own.helper)
listener.setConnectionCodeSigningRequirement(own.requirement(for: own.app))
listener.delegate = service
listener.resume()
RunLoop.main.run()
