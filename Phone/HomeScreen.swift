import SwiftUI
import RailroamUI

struct HomeScreen: View {
    @Bindable var sharer: Sharer

    var body: some View {
        Page(state: state, kmh: kmh, accuracy: sharer.location?.horizontalAccuracy, network: sharer.network,
             asksForAlways: sharer.access == .authorizedWhenInUse, isOn: $sharer.isOn) {
            if state == .denied || state == .vague {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            } else { sharer.askForAccess() }
        }
    }

    private var kmh: Double? { sharer.location.flatMap { $0.speed >= 0 ? $0.speed * 3.6 : nil } }

    private var state: Page.Status {
        if sharer.access == .notDetermined { return .new }
        if sharer.access == .denied || sharer.access == .restricted { return .denied }
        if !sharer.isOn { return .off }
        if !sharer.isPrecise { return .vague }
        if sharer.isConnected { return sharer.location?.isGood == true ? .connected : .noSignal }
        return sharer.isHotspotUsed ? .noMac : .waiting
    }
}

struct Page: View {
    enum Status { case new, denied, vague, off, waiting, noMac, noSignal, connected }

    let state: Status
    let kmh: Double?
    let accuracy: Double?
    let network: String?
    let asksForAlways: Bool
    @Binding var isOn: Bool
    let allow: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                header
                cards
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .background(Color.mountain)
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(.largeTitle, design: .rounded, weight: .bold))
            Text(detail).font(.body).opacity(0.85)
        }
        .foregroundStyle(.white)
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
        .frame(maxWidth: 560, alignment: .leading)
        .padding(.horizontal, 20).padding(.top, 72).padding(.bottom, 124)
        .frame(maxWidth: .infinity)
        // Reaches under the camera and the status bar next to the screen on iPhone Duo.
        .background(alignment: .bottom) {
            JourneyScene(segments: [], kmh: state == .connected ? kmh ?? 0 : 0)
                .frame(height: 170).ignoresSafeArea(edges: .horizontal)
        }
        // Sky and ground go on far enough to fill the screen, even when pulled.
        .background(alignment: .bottom) { Color.rail.frame(height: 3000).ignoresSafeArea(edges: .horizontal) }
    }

    private var cards: some View {
        GlassEffectContainer {
            VStack(alignment: .leading, spacing: 16) {
                if state == .new || state == .denied || state == .vague {
                    Button { allow() } label: {
                        Text(state == .new ? "Allow Location Access" : "Open Settings").fontWeight(.semibold).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent).controlSize(.extraLarge).tint(.white).foregroundStyle(Color.rail)
                } else {
                    HStack(spacing: 10) {
                        Tile(kmh.map { "\(Int($0))" } ?? "–", "km/h", isGlass: true)
                        Tile(accuracy.map { "\(Int($0)) m" } ?? "–", "accuracy", isGlass: true)
                        Tile(network ?? "–", "network", isGlass: true)
                    }
                    Toggle("Share position with my Mac", isOn: $isOn)
                        .padding(14).glassEffect(in: card)
                    if asksForAlways {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Start by itself").font(.headline)
                            Text("Choose “Always” for location, and you won't have to open the app before each journey.")
                                .foregroundStyle(.white.opacity(0.75))
                            Button("Allow Always", action: allow).buttonStyle(.bordered).buttonBorderShape(.capsule).tint(.white)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(14).glassEffect(in: card)
                    }
                }
                Text("Only devices on your hotspot get your position. GPS is off while nobody uses it.")
                    .font(.footnote).foregroundStyle(.white.opacity(0.75))
            }
        }
        .frame(maxWidth: 560)
        .padding(.horizontal, 20).padding(.vertical, 12)
        .frame(maxWidth: .infinity)
        .background(alignment: .top) { Color.mountain.frame(height: 3000).ignoresSafeArea(edges: .horizontal) }
    }

    private var card: some Shape { .rect(cornerRadius: 22, style: .continuous) }

    private var title: String {
        switch state {
        case .new: "Know when it drops"
        case .denied: "Location is off"
        case .vague: "Location is too vague"
        case .off: "Sharing is off"
        case .waiting: "Waiting for your Mac"
        case .noMac: "Open Railroam on your Mac"
        case .noSignal: "Weak GPS signal"
        case .connected: "Your Mac is on board"
        }
    }

    private var detail: String {
        switch state {
        case .new: "Your Mac can't tell where the train is. Your iPhone can."
        case .denied: "Allow it in Settings, so your Mac knows where the train is."
        case .vague: "Turn on Precise Location in Settings. Otherwise it can be off by kilometres."
        case .off: "Your Mac only knows the position on trains with a portal."
        case .waiting: "Connect it to your hotspot, by cable or Wi-Fi."
        case .noMac: "It's on your hotspot, but hasn't asked for your position yet."
        case .noSignal:
            if let accuracy, accuracy >= 1000 {
                "Your position is only known to about \((accuracy / 1000).formatted(.number.precision(.fractionLength(1)))) km. It gets better near a window."
            } else { "Your position isn't exact enough yet. It gets better near a window." }
        case .connected: "It gets your position every two seconds."
        }
    }
}

#Preview("Connected") { Page(state: .connected, kmh: 212, accuracy: 9, network: "5G", asksForAlways: false, isOn: .constant(true)) {} }
#Preview("Weak GPS") { Page(state: .noSignal, kmh: nil, accuracy: 1414, network: "5G", asksForAlways: true, isOn: .constant(true)) {} }
#Preview("Waiting") { Page(state: .waiting, kmh: nil, accuracy: nil, network: "LTE", asksForAlways: true, isOn: .constant(true)) {} }
#Preview("New") { Page(state: .new, kmh: nil, accuracy: nil, network: nil, asksForAlways: false, isOn: .constant(true)) {} }
