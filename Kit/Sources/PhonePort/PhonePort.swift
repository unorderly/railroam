import Foundation
import SystemConfiguration

/// The two switches under System Settings > Network > iPhone USB that slow the iPhone down or keep it off.
public struct PhonePort: Equatable, Sendable {
    /// "Low Data Mode"
    public var savesData: Bool
    /// "Disable unless needed"
    public var isOnlyOnWhenNeeded: Bool

    public init(savesData: Bool, isOnlyOnWhenNeeded: Bool) {
        self.savesData = savesData
        self.isOnlyOnWhenNeeded = isOnlyOnWhenNeeded
    }

    private static let savesDataKey = "EnableLowDataMode", whenNeededKey = "DisableUntilNeeded"

    public struct Failure: Error, CustomStringConvertible { public let description: String }

    /// nil when no iPhone was ever plugged in. Everyone may read this.
    public static func read() -> PhonePort? {
        SCPreferencesCreate(nil, "Railroam" as CFString, nil).flatMap(PhonePort.init(in:))
    }

    /// Only root may do this.
    public func write() throws {
        guard let prefs = SCPreferencesCreate(nil, "Railroam" as CFString, nil) else { throw Failure(description: "open") }
        try Self.check(SCPreferencesLock(prefs, true), "lock")
        defer { SCPreferencesUnlock(prefs) }
        try put(in: prefs)
        try Self.check(SCPreferencesCommitChanges(prefs), "save")
        try Self.check(SCPreferencesApplyChanges(prefs), "apply")
    }

    init?(in prefs: SCPreferences) {
        guard let path = Self.path(prefs) else { return nil }
        let entry = SCPreferencesPathGetValue(prefs, path as CFString) as? [String: Any] ?? [:]
        func isOn(_ key: String) -> Bool { (entry[key] as? NSNumber)?.boolValue ?? false }
        self.init(savesData: isOn(Self.savesDataKey), isOnlyOnWhenNeeded: isOn(Self.whenNeededKey))
    }

    /// Touches nothing but these two values.
    func put(in prefs: SCPreferences) throws {
        guard let path = Self.path(prefs) else { throw Failure(description: "no iPhone port") }
        var entry = SCPreferencesPathGetValue(prefs, path as CFString) as? [String: Any] ?? [:]
        entry[Self.savesDataKey] = savesData ? 1 : 0
        entry[Self.whenNeededKey] = isOnlyOnWhenNeeded ? 1 : 0
        try Self.check(SCPreferencesPathSetValue(prefs, path as CFString, entry as CFDictionary), "set")
    }

    private static func check(_ ok: Bool, _ step: String) throws {
        if !ok { throw Failure(description: "\(step): \(String(cString: SCErrorString(SCError())))") }
    }

    private static func path(_ prefs: SCPreferences) -> String? {
        guard let set = SCNetworkSetCopyCurrent(prefs), let id = SCNetworkSetGetSetID(set) as String?,
              let services = SCNetworkSetCopyServices(set) as? [SCNetworkService] else { return nil }
        for service in services where (SCNetworkServiceGetName(service) as String?)?.hasPrefix("iPhone") == true {
            if let port = SCNetworkServiceGetInterface(service), let device = SCNetworkInterfaceGetBSDName(port) as String? {
                return "/Sets/\(id)/Network/Interface/\(device)"
            }
        }
        return nil
    }
}

/// What the app asks its helper, which runs as root.
@objc public protocol PhonePortHelper {
    /// Answers with nil, or with what went wrong.
    func set(savesData: Bool, isOnlyOnWhenNeeded: Bool, reply: @escaping @Sendable (String?) -> Void)
}

/// How the app and its helper recognise each other: by their code signatures, never by names in files.
public struct Identity: Sendable {
    /// The app's. The helper adds ".helper" to it.
    public let app: String
    private let team: String
    public var helper: String { app + Self.suffix }
    private static let suffix = ".helper"

    /// Of the running program. nil when it isn't signed by a developer Apple knows.
    public static let own: Identity? = {
        var code: SecCode?, file: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file,
              SecCodeCopySigningInformation(file, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let info = info as? [String: Any], let team = info[kSecCodeInfoTeamIdentifier as String] as? String,
              let name = info[kSecCodeInfoIdentifier as String] as? String else { return nil }
        return Identity(signedAs: name, team: team)
    }()

    init(signedAs name: String, team: String) {
        app = name.hasSuffix(Self.suffix) ? String(name.dropLast(Self.suffix.count)) : name
        self.team = team
    }

    /// Only code from the same developer, and only with this identifier.
    public func requirement(for identifier: String) -> String {
        "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(team)\""
    }
}
