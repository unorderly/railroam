import SwiftUI
import RailroamCore

public extension Color {
    /// White text stays readable on it in both appearances.
    static let rail = Color(red: 0.08, green: 0.24, blue: 0.52)
    static let railShape = Color(red: 0.12, green: 0.31, blue: 0.62)
    static let mountain = Color(red: 0.05, green: 0.15, blue: 0.36)
}

public extension Forecast.Level {
    /// On normal backgrounds.
    var color: Color {
        switch self {
        case .good: .green
        case .weak: .orange
        case .dead: .red
        case .unknown: .clear
        }
    }

    /// On the blue of the scene.
    var glow: Color {
        switch self {
        case .good: Color(red: 0.49, green: 0.93, blue: 0.68)
        case .weak: Color(red: 1, green: 0.75, blue: 0.33)
        case .dead: Color(red: 1, green: 0.47, blue: 0.45)
        case .unknown: .white.opacity(0.45)
        }
    }
}

public extension LinkKind {
    var title: String {
        switch self {
        case .cellular: "iPhone"
        case .train: "Train Wi-Fi"
        case .wifi: "Wi-Fi"
        }
    }

    var symbol: String {
        switch self {
        case .cellular: "iphone"
        case .train: "tram.fill"
        case .wifi: "wifi"
        }
    }
}

/// One number with its name.
public struct Figure: View {
    let value: String
    let name: String
    var isGlass = false

    public init(_ value: String, _ name: String) {
        self.value = value
        self.name = name
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.system(.title3, design: .rounded, weight: .bold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.7).contentTransition(.numericText())
            Text(name).font(.caption).foregroundStyle(isGlass ? AnyShapeStyle(.white.opacity(0.75)) : AnyShapeStyle(.secondary)).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// A figure on a card of its own.
public struct Tile: View {
    let figure: Figure
    let isGlass: Bool

    /// - Parameter isGlass: for tiles that lie on an illustration.
    public init(_ value: String, _ name: String, isGlass: Bool = false) {
        var figure = Figure(value, name)
        figure.isGlass = isGlass
        self.figure = figure
        self.isGlass = isGlass
    }

    public var body: some View {
        figure.padding(.horizontal, 10).padding(.vertical, 8).modifier(Card(isGlass: isGlass))
    }
}

/// Lies on glass, and lets its colours through.
private struct Card: ViewModifier {
    var isGlass = false
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: isGlass ? 18 : 14, style: .continuous)
        if isGlass { content.glassEffect(.regular, in: shape) } else {
            content.background(.white.opacity(scheme == .dark ? 0.09 : 0.55), in: shape)
        }
    }
}

public extension View {
    func card() -> some View { modifier(Card()) }

    /// Small print below a card, in line with what's in it.
    func footer(_ style: some ShapeStyle = .secondary) -> some View {
        font(.caption).foregroundStyle(style).fixedSize(horizontal: false, vertical: true).padding(.horizontal, 10)
    }
}

public extension Double {
    /// A speed in kbit/s.
    var speedText: String {
        let mbit = self / 1000
        return mbit.formatted(.number.precision(.fractionLength(mbit < 10 ? 1 : 0))) + " Mbit/s"
    }

    /// A share. 99.97 % must not read as 100 %.
    var shareText: String {
        let percent = self * 100
        return percent >= 100 ? "100 %" : min(99.9, percent).formatted(.number.precision(.fractionLength(percent < 90 ? 0 : 1))) + " %"
    }
}
