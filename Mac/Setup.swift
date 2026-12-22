import ServiceManagement
import SwiftUI
import RailroamUI

/// Everything the app needs to know or be allowed.
struct SetupView: View {
    @Bindable var engine: Engine
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Get ready for the train").font(.system(.title, design: .rounded, weight: .bold))
                Text("How Railroam connects, and what it may do.").opacity(0.85)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24).padding(.top, 44)
            .frame(height: 180, alignment: .top)
            .background { JourneyScene(segments: [], kmh: 200, series: "412") }
            .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)

            Form {
                Section {
                    DataPlanPicker(engine: engine)
                    Toggle(isOn: $engine.phoneOnlyOnTrains) {
                        Text("Use iPhone only on trains")
                        Text("Elsewhere, it steps in when nothing else works.")
                    }
                    Toggle(isOn: $engine.autoLogin) {
                        Text("Log in to train Wi-Fi automatically")
                        Text("Accepts the terms on Deutsche Bahn's login page for you.")
                    }
                    LoginToggle()
                }
                Section {
                    TripAccess(engine: engine)
                    Step("Location", "To know where the connection drops.", isDone: engine.locationAccess == .authorizedAlways) {
                        if engine.locationAccess == .notDetermined {
                            Button("Allow…") { engine.askForLocation() }
                        } else { Button("Open Settings…") { Self.openPrivacy("Privacy_LocationServices") } }
                    }
                    Step("Notifications", "A warning before the connection drops.", isDone: engine.warningAccess == .authorized) {
                        if engine.warningAccess == .notDetermined {
                            Button("Allow…") { Task { await engine.askForWarnings() } }
                        } else { Button("Open Settings…") { Self.openPrivacy("Notifications-Settings.extension") } }
                    }
                    PhoneAppStatus(engine: engine)
                }
            }
            .formStyle(.grouped).scrollDisabled(true)
            .fixedSize(horizontal: false, vertical: true)

            Button {
                engine.isSetUp = true
                close()
            } label: { Text("Done").frame(width: 120) }
                .buttonStyle(.glassProminent).tint(.rail).controlSize(.large).keyboardShortcut(.defaultAction)
                .disabled(engine.hasUnlimitedData == nil)
                .help(engine.hasUnlimitedData == nil ? "Choose your mobile data plan first." : "")
                .frame(maxWidth: .infinity)
                .overlay(alignment: .leading) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Version \(Updates.current)").foregroundStyle(.secondary)
                        if engine.updates.isOn { Button("Check for Updates…") { engine.updates.check() }.buttonStyle(.link) }
                    }
                    .font(.caption)
                }
                .padding(.horizontal, 24).padding(.bottom, 20)
        }
        .frame(width: 480)
        .fixedSize()
        .task {
            // Permissions are given in System Settings, which doesn't tell.
            while !Task.isCancelled {
                engine.port.refresh()
                await engine.readWarningAccess()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private static func openPrivacy(_ pane: String) {
        let url = pane.hasPrefix("Privacy") ? "x-apple.systempreferences:com.apple.preference.security?\(pane)" : "x-apple.systempreferences:com.apple.\(pane)"
        if let url = URL(string: url) { NSWorkspace.shared.open(url) }
    }
}

private struct Step<Action: View>: View {
    let title: String
    let detail: String
    let isDone: Bool
    let action: Action

    init(_ title: String, _ detail: String, isDone: Bool, @ViewBuilder action: () -> Action) {
        self.title = title
        self.detail = detail
        self.isDone = isDone
        self.action = action()
    }

    var body: some View {
        LabeledContent {
            if isDone {
                Label("Allowed", systemImage: "checkmark.circle.fill").labelStyle(.iconOnly).font(.title3).foregroundStyle(.green)
            } else { action }
        } label: {
            Text(title)
            Text(detail)
        }
    }
}

private struct DataPlanPicker: View {
    @Bindable var engine: Engine

    var body: some View {
        Picker(selection: $engine.hasUnlimitedData) {
            Text("Unlimited").tag(Bool?.some(true))
            Text("Limited").tag(Bool?.some(false))
        } label: {
            Text("Mobile data on your iPhone")
            Text(detail)
        }
        .pickerStyle(.segmented)
    }

    private var detail: String {
        switch engine.hasUnlimitedData {
        case true?: "The iPhone is used whenever it's the better connection."
        case false?: "The iPhone only steps in while the train Wi-Fi isn't good."
        case nil: "Decides how often the iPhone is used."
        }
    }
}

private struct TripAccess: View {
    let engine: Engine

    var body: some View {
        Step("Adjust iPhone settings on journeys", detail, isDone: engine.port.access == .allowed) {
            Button(engine.port.access == .waiting ? "Open Settings…" : "Allow…") { engine.port.allow() }
        }
    }

    private var detail: String {
        if let problem = engine.port.problem { return problem }
        if engine.port.access == .waiting { return "Turn on Railroam in the list of background apps." }
        return engine.hasUnlimitedData == false
            ? "Turns off “Disable unless needed”, and back on afterwards."
            : "Turns off “Low data mode” and “Disable unless needed”, and resets them afterwards."
    }
}

private struct PhoneAppStatus: View {
    let engine: Engine

    var body: some View {
        LabeledContent {
            if engine.phone == nil { Text("Not connected") } else {
                Label("Connected", systemImage: "checkmark.circle.fill").labelStyle(.iconOnly).font(.title3).foregroundStyle(.green)
            }
        } label: {
            Text("Railroam on your iPhone")
            Text("Tells your Mac where the train is, for trains without a portal. Open it once.")
        }
    }
}

private struct LoginToggle: View {
    @State private var isOn = SMAppService.mainApp.status == .enabled

    var body: some View {
        Toggle("Open when I start my Mac", isOn: $isOn)
            .onChange(of: isOn) { _, on in
                if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
            }
    }
}
