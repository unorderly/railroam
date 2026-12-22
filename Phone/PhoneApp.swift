import SwiftUI

@main
struct PhoneApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup { HomeScreen(sharer: delegate.sharer) }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    let sharer = Sharer()

    /// Also runs when iOS starts the app in the background because the phone has moved.
    func application(_: UIApplication, didFinishLaunchingWithOptions _: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        sharer.start()
        return true
    }
}
