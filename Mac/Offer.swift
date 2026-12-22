import SwiftUI
import RailroamUI

/// Something to do for a better connection, asked below the menu bar icon.
enum Offer: Equatable, Sendable {
    /// Join this train's Wi-Fi.
    case join(String)
    /// On the train's Wi-Fi, but without the iPhone.
    case plugIn
}

struct OfferPane: View {
    let engine: Engine
    let offer: Offer

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 30, height: 30).background(Color.rail, in: .rect(cornerRadius: 8, style: .continuous))
                    .environment(\.backgroundMaterial, nil)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).fontWeight(.semibold)
                    Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                Spacer()
                if engine.isJoining { ProgressView().controlSize(.small) }
                switch offer {
                case .join:
                    Button("Not Now") { engine.decline() }.buttonStyle(.bordered)
                    Button("Connect") { engine.join() }.buttonStyle(.borderedProminent).tint(.rail).disabled(engine.isJoining)
                case .plugIn:
                    Button("OK") { engine.decline() }.buttonStyle(.bordered)
                }
            }
            .buttonBorderShape(.capsule)
            // The keyboard stays elsewhere, which would turn the button grey.
            .environment(\.appearsActive, true)
        }
        .padding(12).pane()
    }

    private var symbol: String {
        switch offer {
        case .join: "tram.fill"
        case .plugIn: "cable.connector"
        }
    }

    private var title: String {
        switch offer {
        case .join: "Connect to the train Wi-Fi?"
        case .plugIn: "Plug in your iPhone"
        }
    }

    private var detail: String {
        switch offer {
        case .join(let name):
            if engine.joinFailed { return "Couldn't connect to “\(name)”." }
            guard let iPhone = engine.links.first(where: { $0.kind == .cellular }) else {
                return "“\(name)” is available. Plug in your iPhone as well to use both connections."
            }
            return iPhone.service.isWiFi
                ? "“\(name)” is available. It replaces the Wi-Fi connection to your iPhone, so plug it in to use both."
                : "“\(name)” is available. Your iPhone stays connected, so you can use both."
        case .plugIn: return "With Personal Hotspot on, Railroam uses it together with the train Wi-Fi."
        }
    }
}
