import Observation
import Sparkle

/// Looks for a new version once a day. The panel then offers it, because a window
/// could pop up in the middle of something.
@MainActor @Observable
final class Updates: NSObject {
    /// The new version, while there is one.
    private(set) var version: String?
    /// While the old version makes way for the new one.
    private(set) var isInstalling = false
    @ObservationIgnored private var controller: SPUStandardUpdaterController?

    static let current = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""

    func start() {
        // A version from Xcode shouldn't be replaced by the released one.
        #if !DEBUG
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
        #endif
    }

    var isOn: Bool { controller != nil }

    /// Shows what's new, or that there's nothing new.
    func check() { controller?.checkForUpdates(nil) }
}

extension Updates: @MainActor SPUUpdaterDelegate {
    func updaterWillRelaunchApplication(_ updater: SPUUpdater) { isInstalling = true }
}

extension Updates: @MainActor SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool { false }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        if !handleShowingUpdate { version = update.displayVersionString }
    }

    func standardUserDriverWillFinishUpdateSession() { version = nil }
}
