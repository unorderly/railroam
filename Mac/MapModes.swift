import SwiftUI
import RailroamCore
import RailroamUI

/// Chooses what the lines on the map show, with a small picture of each.
struct MapModes: View {
    @Binding var metric: JourneyMap.Metric
    @Binding var link: LinkKind?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Map Modes").font(.headline).accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(104), spacing: 12), count: 3), spacing: 12) {
                ForEach(JourneyMap.Metric.allCases) { mode in
                    Button { metric = mode } label: {
                        VStack(spacing: 6) {
                            Thumbnail(mode: mode)
                                .frame(width: 104, height: 68)
                                .clipShape(.rect(cornerRadius: 12, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous).inset(by: -3)
                                        .stroke(Color.accentColor, lineWidth: 2.5).opacity(mode == metric ? 1 : 0)
                                }
                            Text(mode.rawValue).font(.callout.weight(mode == metric ? .semibold : .regular)).lineLimit(1)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(mode == metric ? .isSelected : [])
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 2) {
                Text(metric.rawValue).fontWeight(.semibold)
                Text(metric.note).font(.callout).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Picker("Connection", selection: $link) {
                Text("Best of Both").tag(LinkKind?.none)
                Text("iPhone").tag(LinkKind?.some(.cellular))
                Text("Train Wi-Fi").tag(LinkKind?.some(.train))
            }
            .pickerStyle(.segmented).buttonSizing(.flexible).labelsHidden().disabled(!metric.hasLinks)
        }
        .padding(16)
    }
}

/// A made-up piece of map with a line in the colours of the mode.
private struct Thumbnail: View {
    let mode: JourneyMap.Metric
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { canvas, size in
            let isDark = scheme == .dark
            let land = isDark ? Color(red: 0.17, green: 0.2, blue: 0.24) : Color(red: 0.93, green: 0.94, blue: 0.9)
            let water = isDark ? Color(red: 0.12, green: 0.24, blue: 0.38) : Color(red: 0.66, green: 0.83, blue: 0.95)
            let wood = isDark ? Color(red: 0.16, green: 0.27, blue: 0.22) : Color(red: 0.79, green: 0.89, blue: 0.74)
            let road = isDark ? Color.white.opacity(0.13) : .white
            func at(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: x * size.width, y: y * size.height) }
            canvas.fill(Path(CGRect(origin: .zero, size: size)), with: .color(land))

            // The same place each time, seen a little further along.
            let shift = Double(JourneyMap.Metric.allCases.firstIndex(of: mode) ?? 0) * 0.17
            var river = Path()
            river.move(to: at(0.62 - shift, -0.1))
            river.addCurve(to: at(1.1 - shift, 1.1), control1: at(0.5 - shift, 0.5), control2: at(1.15 - shift, 0.5))
            canvas.stroke(river, with: .color(water), lineWidth: 13)
            canvas.fill(Path(ellipseIn: CGRect(origin: at(-0.15 + shift, 0.55), size: CGSize(width: size.width * 0.5, height: size.height * 0.7))), with: .color(wood))
            for (a, b) in [(at(0.1, -0.1), at(0.45 + shift / 2, 1.1)), (at(-0.1, 0.3 + shift / 2), at(1.1, 0.12)), (at(0.3, 1.1), at(1.1, 0.62))] {
                var path = Path()
                path.move(to: a)
                path.addLine(to: b)
                canvas.stroke(path, with: .color(road), lineWidth: 2.5)
            }

            var line = Path()
            line.move(to: at(-0.05, 0.82 - shift / 2))
            line.addCurve(to: at(1.05, 0.24 + shift / 3), control1: at(0.4, 0.95 - shift), control2: at(0.52, 0.02 + shift))
            var start = 0.0
            for (share, index) in pattern {
                canvas.stroke(line.trimmedPath(from: start, to: start + share), with: .color(mode.legend[index].color), style: StrokeStyle(lineWidth: 5.5, lineCap: .butt))
                start += share
            }
        }
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: mode.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 24, height: 24).background(Color.rail, in: .circle).padding(5)
        }
        .accessibilityHidden(true)
    }

    /// Shares of the line and which colour of the legend they get.
    private var pattern: [(Double, Int)] {
        switch mode {
        case .connection: [(0.42, 0), (0.2, 2), (0.38, 0)]
        case .speed: [(0.25, 0), (0.25, 1), (0.2, 2), (0.3, 0)]
        case .delay: [(0.3, 1), (0.3, 0), (0.15, 3), (0.25, 1)]
        case .network: [(0.35, 0), (0.4, 1), (0.25, 0)]
        case .signal: [(0.2, 2), (0.45, 0), (0.35, 1)]
        }
    }
}
