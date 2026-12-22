import AppKit
import RailroamCore

@main
struct Main {
    /// The application only keeps a weak reference to its delegate.
    @MainActor private static let shell = Shell()

    @MainActor static func main() {
        setvbuf(stdout, nil, _IONBF, 0)
        let arguments = CommandLine.arguments
        if arguments.contains("--watch") {
            // Prints what the app would do, without the menu bar or any switching.
            let engine = Engine(verbose: true)
            engine.autoSwitch = arguments.contains("--switch")
            engine.start()
            Task {
                while true {
                    try? await Task.sleep(for: .seconds(5))
                    for link in engine.links {
                        let h = link.health
                        print("  \(link.service.device == engine.activeDevice ? "*" : " ") \(link.title): \(h.state) score \(Int(h.score)) rtt \(Int(h.medianRtt ?? -1)) ms kbps \(Int(h.kbps ?? -1)) ok \(h.successRatio)\(link.needsLogin ? " LOGIN" : "")")
                    }
                    if let problem = engine.problem { print("  problem:", problem) }
                }
            }
            RunLoop.main.run()
        }
        #if DEBUG
        if let i = arguments.firstIndex(of: "--picture"), arguments.count > i + 2 {
            Preview.take(arguments[i + 1], to: arguments[i + 2], arguments)
            NSApplication.shared.run()
        }
        #endif
        let app = NSApplication.shared
        app.delegate = shell
        app.setActivationPolicy(.accessory)
        app.run()
    }
}
