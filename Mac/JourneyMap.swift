import MapKit
import SwiftUI
import RailroamCore
import RailroamUI

/// Everything recorded so far as one line per railway line, plus what is expected ahead.
struct JourneyMap: View {
    let engine: Engine
    @State private var metric = Rehearsal.metric ?? .connection
    @State private var showsModes = false
    @State private var link: LinkKind?
    /// nil shows all journeys blended into one.
    @State private var selected: Journey.ID?
    @State private var camera = MapCameraPosition.automatic
    @State private var places: [[Place]] = []
    @State private var lines: [Line] = []
    @State private var hover = Hover()
    @State private var rails = Rails()
    @State private var stations: [Rails.Station] = []
    /// What the map shows from top to bottom, in degrees.
    @State private var height = 9.0
    @State private var mapHeading = 0.0
    @Namespace private var scope
    private static let sidebarWidth = 316.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Only for pictures of the map.
    @MainActor enum Rehearsal {
        /// Where the pointer pretends to be.
        static var pointer: CGPoint?
        static var metric: Metric?
        static var showsModes = false
        /// Degrees of latitude around the train.
        static var span: Double?
        /// Degrees of longitude the picture's centre is away from it.
        static var shift = 0.0
    }

    enum Metric: String, CaseIterable, Identifiable {
        case connection = "Connection", speed = "Speed", delay = "Delay", network = "Mobile Network", signal = "Wi-Fi Signal"
        var id: Self { self }

        var symbol: String {
            switch self {
            case .connection: "checkmark.icloud.fill"
            case .speed: "gauge.with.dots.needle.67percent"
            case .delay: "stopwatch.fill"
            case .network: "antenna.radiowaves.left.and.right"
            case .signal: "wifi"
            }
        }

        var note: String {
            switch self {
            case .connection: "Where you had internet and where you didn't."
            case .speed: "How fast something loads."
            case .delay: "How long it takes until something starts to load."
            case .network: "What your iPhone was connected to."
            case .signal: "How well your Mac hears the Wi-Fi in the carriage."
            }
        }

        /// The others belong to one of the two anyway.
        var hasLinks: Bool { self != .network && self != .signal }

        /// Best first.
        var legend: [(color: Color, text: String)] {
            switch self {
            case .connection: [(.green, "Good"), (.orange, "Weak"), (.red, "No internet")]
            case .speed: [(.green, "Over 8 Mbit/s"), (.yellow, "2–8"), (.orange, "0.5–2"), (.red, "Under 0.5")]
            case .delay: [(.green, "Under 150 ms"), (.yellow, "150–400"), (.orange, "400–900"), (.red, "Over 900")]
            case .network: [(.green, "5G"), (.yellow, "LTE"), (.orange, "3G"), (.red, "2G")]
            case .signal: [(.green, "Over −60 dBm"), (.yellow, "−60 to −70"), (.orange, "−70 to −78"), (.red, "Under −78")]
            }
        }

        func color(_ r: Reading) -> Color? {
            func pick(_ value: Double?, _ limits: [Double]) -> Color? {
                value.map { v in legend[limits.firstIndex { v >= $0 } ?? limits.count].color }
            }
            switch self {
            case .connection: return r.level.color
            case .speed: return pick(r.kbps, [8000, 2000, 500])
            case .delay: return pick(r.rtt.map { -$0 }, [-150, -400, -900])
            case .network: return r.network.map { name in (legend.first { $0.text == name } ?? legend[3]).color }
            case .signal: return pick(r.rssi, [-60, -70, -78])
            }
        }
    }

    struct Line: Identifiable {
        var id: Int
        var color: Color
        var points: [CLLocationCoordinate2D]
    }

    /// What the lines are made of. They're only rebuilt when this changes, not every second.
    private struct Source: Equatable {
        var journeys: [String]
        var selected: Journey.ID?
    }

    var body: some View {
        MapReader { proxy in
            Map(position: $camera, scope: scope) {
                RailLines(lines: rails.lines)
                Stations(stations: stations.filter { s in
                    // The train covers the station it stands in.
                    engine.position.map { $0.distance(to: Coordinate(lat: s.position.latitude, lon: s.position.longitude)) > height * 2500 } ?? true
                })
                ForEach(lines) { line in
                    MapPolyline(coordinates: line.points)
                        .stroke(line.color, style: StrokeStyle(lineWidth: 6, lineCap: .round, lineJoin: .round))
                }
                ForEach(ahead) { line in
                    MapPolyline(coordinates: line.points)
                        .stroke(line.color, style: StrokeStyle(lineWidth: 4, lineCap: .butt, dash: [6, 5]))
                }
                if let drop = engine.forecast?.nextDrop, drop.startsIn > 0 {
                    Marker("Drops \(clock(drop.startsIn))", systemImage: "wifi.slash", coordinate: drop.position.map).tint(.red)
                }
                if let position = engine.position {
                    Annotation("", coordinate: position.map) { TrainMarker(heading: (engine.heading ?? 0) - mapHeading) }
                }
            }
            .mapStyle(.standard(elevation: .flat, emphasis: .muted, pointsOfInterest: .excludingAll))
            .mapControls {}
            .safeAreaPadding(.trailing, Self.sidebarWidth + 12)
            .onContinuousHover { phase in
                if case .active(let point) = phase { hover.move(to: point, proxy, places) } else { hover.spot = nil }
            }
            .onMapCameraChange(frequency: .continuous) {
                mapHeading = $0.camera.heading
                hover.spot = nil
                if let pointer = Rehearsal.pointer { hover.move(to: pointer, proxy, places) }
            }
            .onMapCameraChange(frequency: .onEnd) {
                stations = rails.stations(in: $0.region)
                height = $0.region.span.latitudeDelta
            }
            .onChange(of: lines.count) { if let pointer = Rehearsal.pointer { hover.move(to: pointer, proxy, places) } }
            .overlay { HoverCard(hover: hover, path: engine.forecast?.path ?? []).allowsHitTesting(false) }
        }
        .overlay(alignment: .bottomLeading) { footer }
        .overlay(alignment: .trailing) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .trailing) {
                    controls
                    Spacer()
                    MapCompass(scope: scope)
                    MapZoomStepper(scope: scope)
                }
                sidebar.frame(width: Self.sidebarWidth)
            }
            .padding(12)
        }
        .mapScope(scope)
        .ignoresSafeArea()
        .task {
            rails = await Rails.all.value
            if let span = Rehearsal.span, let position = engine.position ?? engine.journeys.last?.track.points.last?.position {
                camera = .region(.init(center: .init(latitude: position.lat, longitude: position.lon + Rehearsal.shift), span: .init(latitudeDelta: span, longitudeDelta: span)))
            } else { stations = rails.stations(in: .init(center: .init(latitude: 50.5, longitude: 10.5), span: .init(latitudeDelta: 9, longitudeDelta: 12))) }
            if Rehearsal.showsModes { showsModes = true }
        }
        .task {
            while !Task.isCancelled {
                await engine.loadJourneys()
                await engine.loadStats()
                try? await Task.sleep(for: .seconds(15))
            }
        }
        .task(id: Source(journeys: engine.journeys.map { "\($0.id) \($0.track.points.count)" }, selected: selected)) {
            let tracks = engine.journeys.filter { selected == nil || $0.id == selected }.map(\.track)
            let result = await Task.detached { RouteModel(tracks: tracks).lines() }.value
            guard !Task.isCancelled else { return }
            places = result
            draw()
        }
        .onChange(of: metric) { draw() }
        .onChange(of: link) { draw() }
        .frame(minWidth: 760, maxWidth: .infinity, minHeight: 480, maxHeight: .infinity)
    }

    // MARK: Lines

    private func draw() {
        var result: [Line] = []
        for line in places {
            var last: (index: Int, color: Color)?
            for (index, place) in line.enumerated() {
                guard let color = reading(place).flatMap(metric.color) else { continue }
                if let l = last, l.color == color, index - l.index <= 10 {
                    result[result.count - 1].points.append(place.position.map)
                } else {
                    // Start where the previous colour ended, so the line has no holes.
                    let start = last.flatMap { index - $0.index <= 10 ? [line[$0.index].position.map] : nil } ?? []
                    result.append(Line(id: result.count, color: color, points: start + [place.position.map]))
                }
                last = (index, color)
            }
        }
        lines = result
    }

    private var ahead: [Line] {
        var lines: [Line] = []
        for step in engine.forecast?.path ?? [] {
            let color = step.level == .unknown ? Color.gray : step.level.color
            if let last = lines.last, last.color == color {
                lines[lines.count - 1].points.append(step.position.map)
            } else {
                lines.append(Line(id: lines.count, color: color, points: ((lines.last?.points.last).map { [$0] } ?? []) + [step.position.map]))
            }
        }
        return lines
    }

    private func reading(_ place: Place) -> Reading? {
        let readings = place.links.mapValues(\.reading)
        if metric == .signal { return readings.values.first { $0.rssi != nil } }
        if metric == .network { return readings[.cellular] }
        if let link { return readings[link] }
        // The better link is what you would have had.
        return readings.values.max { ($0.ok, $0.kbps ?? 0, -($0.rtt ?? 0)) < ($1.ok, $1.kbps ?? 0, -($1.rtt ?? 0)) }
    }

    // MARK: Text

    private var controls: some View {
        HStack(spacing: 0) {
            Button { showsModes.toggle() } label: { Image(systemName: metric.symbol).frame(width: 40, height: 36).contentShape(.rect) }
                .help("Map Modes").accessibilityLabel("Map Modes, \(metric.rawValue)")
                .popover(isPresented: $showsModes, arrowEdge: .bottom) { MapModes(metric: $metric, link: $link) }
            Divider().frame(height: 18)
            Button { showTrain() } label: { Image(systemName: "location.fill").frame(width: 40, height: 36).contentShape(.rect) }
                .help("Show My Train").accessibilityLabel("Show My Train").disabled(engine.position == nil)
        }
        .buttonStyle(.plain).font(.system(size: 14, weight: .medium))
        .padding(.horizontal, 4)
        .glassEffect(.regular.interactive(), in: .capsule)
    }

    private func showTrain() {
        guard let position = engine.position else { return }
        withAnimation(reduceMotion ? nil : .default) { camera = .camera(MapCamera(centerCoordinate: position.map, distance: 60_000)) }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                legend
                MapScaleView(scope: scope)
            }
            // Their licence asks for it. Next to Apple's own legal link.
            SwiftUI.Link("Rail lines © OpenStreetMap contributors", destination: URL(string: "https://www.openstreetmap.org/copyright")!)
                .font(.system(size: 9)).foregroundStyle(.secondary).buttonStyle(.plain)
                .padding(.horizontal, 6).padding(.vertical, 1.5).background(.thinMaterial, in: .capsule)
                .padding(.leading, 90)
        }
        .padding(.leading, 12).padding(.bottom, 8)
    }

    private var legend: some View {
        HStack(spacing: 12) {
            if let link, metric.hasLinks { Text("\(link.title) only").fontWeight(.semibold) }
            ForEach(metric.legend, id: \.text) { entry in
                HStack(spacing: 5) {
                    Capsule().fill(entry.color).frame(width: 14, height: 5)
                    Text(entry.text)
                }
            }
        }
        .font(.caption)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .glassEffect(.regular, in: .capsule)
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                section("Coming Up", footer: engine.forecast.map { "Based on \($0.tripCount) \($0.tripCount == 1 ? "journey" : "journeys")" }) {
                    VStack(spacing: 0) {
                        if let changes = engine.forecast?.changes.prefix(6), !changes.isEmpty {
                            ForEach(changes) { change in
                                if change.id != changes.first?.id { Divider() }
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Text(clock(change.startsIn)).monospacedDigit().foregroundStyle(.secondary)
                                    Text(text(change))
                                    Spacer(minLength: 0)
                                    Circle().fill(change.level.color).frame(width: 8, height: 8).accessibilityHidden(true)
                                }
                                .padding(.vertical, 7)
                            }
                        } else {
                            Text(engine.forecast == nil ? engine.historyHint : "No changes expected in the next 15 minutes.")
                                .foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8)
                        }
                    }
                    .padding(.horizontal, 10).padding(.vertical, 2).card()
                }
                if let stats = selected.flatMap({ id in engine.journeys.first { $0.id == id }?.stats }) ?? engine.stats {
                    section(selected == nil || selected == engine.currentTrip ? "This Journey" : stats.start.formatted(date: .abbreviated, time: .shortened)) {
                        HStack(spacing: 8) {
                            if let metres = stats.metres { Tile("\(Int(metres / 1000)) km", "in \(stats.duration)") } else { Tile(stats.duration, "recorded") }
                            if let average = stats.averageKmh { Tile("\(Int(average)) km/h", stats.topKmh.map { "average, top \(Int($0))" } ?? "average") }
                        }
                    }
                    section("Connection", footer: (stats.switches > 0 ? "Switched \(stats.switches) \(stats.switches == 1 ? "time" : "times"). " : "") + "iPhone and Wi-Fi show each one alone.") {
                        Comparison(stats: stats).card()
                    }
                }
                section("Journeys") {
                    if engine.journeys.isEmpty {
                        Text("Journeys appear here after about 3 km.").foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(10).card()
                    } else {
                        VStack(spacing: 0) {
                            JourneyRow(title: "All journeys", detail: "\(engine.journeys.count)", isOn: selected == nil) { select(nil) }
                                .help("Blended into one line. The newest journey counts most.")
                            ForEach(engine.journeys.reversed().prefix(12)) { journey in
                                JourneyRow(title: journey.stats.start.formatted(date: .abbreviated, time: .shortened),
                                           detail: "\(Int(journey.track.length / 1000)) km", isOn: selected == journey.id) { select(journey) }
                            }
                        }
                        .padding(4).card()
                    }
                }
            }
            .font(.callout)
            .padding(14)
        }
        .scrollBounceBehavior(.basedOnSize)
        .glassEffect(.regular, in: .rect(cornerRadius: 24, style: .continuous))
        .clipShape(.rect(cornerRadius: 24, style: .continuous))
    }

    private func section(_ title: String, footer: String? = nil, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(.system(.title3, design: .rounded, weight: .bold)).padding(.horizontal, 10).accessibilityAddTraits(.isHeader)
            content()
            if let footer { Text(footer).footer() }
        }
    }

    private func select(_ journey: Journey?) {
        selected = journey?.id
        withAnimation(reduceMotion ? nil : .default) {
            guard let journey else { return camera = .automatic }
            let rect = MKPolyline(coordinates: journey.track.points.map(\.position.map), count: journey.track.points.count).boundingMapRect
            camera = .rect(rect.insetBy(dx: -rect.width * 0.15 - 2000, dy: -rect.height * 0.15 - 2000))
        }
    }

    private func text(_ change: Forecast.Change) -> String {
        switch change.level {
        case .good: "\(change.kind.title) is good again"
        case .weak: "\(change.kind.title) gets weak for \(Engine.span(change.lasts))"
        case .dead, .unknown: "\(change.kind.title) drops for \(Engine.span(change.lasts))"
        }
    }
}

private struct JourneyRow: View {
    let title: String
    let detail: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                Text(detail).foregroundStyle(isOn ? .primary : .secondary).monospacedDigit()
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(.primary.opacity(isOn ? 0.1 : 0), in: .rect(cornerRadius: 8, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain).font(.callout)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// What the Mac had, next to what one link alone would have given.
private struct Comparison: View {
    private let columns: [(name: String, line: JourneyStats.Line)]

    init(stats: JourneyStats) {
        columns = [stats.used.map { ("Railroam", $0) }, stats.links[.cellular].map { ("iPhone", $0) }, stats.links[.train].map { ("Wi-Fi", $0) }].compactMap { $0 }
    }

    var body: some View {
        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
            GridRow {
                Text("").gridColumnAlignment(.leading)
                ForEach(columns, id: \.name) { cell($0.name, $0.name).foregroundStyle(.secondary) }
            }
            .font(.caption)
            row("Online") { $0.online.shareText }
            row("Mbit/s") { $0.kbps.map { ($0 / 1000).formatted(.number.precision(.fractionLength(1))) } ?? "–" }
            row("Delay") { $0.rtt.map { "\(Int($0)) ms" } ?? "–" }
            row("Gaps") { "\($0.gaps)" }
            row("Longest gap") { $0.gaps == 0 ? "–" : $0.longestGapText }
        }
        .monospacedDigit().lineLimit(1)
        .padding(.horizontal, 10).padding(.vertical, 9)
    }

    @ViewBuilder private func row(_ name: String, _ value: @escaping (JourneyStats.Line) -> String) -> some View {
        Divider()
        GridRow {
            Text(name).foregroundStyle(.secondary).fixedSize()
            ForEach(columns, id: \.name) { cell(value($0.line), $0.name).accessibilityLabel("\($0.name), \(name) \(value($0.line))") }
        }
    }

    private func cell(_ text: String, _ column: String) -> some View {
        Text(text).fontWeight(column == "Railroam" ? .semibold : nil).frame(maxWidth: .infinity, alignment: .trailing)
    }
}

// MARK: Hover

/// Kept out of the map's own state, so moving the pointer doesn't rebuild the map.
@MainActor @Observable
final class Hover {
    struct Spot: Equatable {
        var place: Place
        /// On the line, in the map's coordinates.
        var point: CGPoint
    }

    var spot: Spot?

    func move(to point: CGPoint, _ proxy: MapProxy, _ lines: [[Place]]) {
        guard let c = proxy.convert(point, from: .local) else { return spot = nil }
        let shrink = cos(c.latitude * .pi / 180)
        var best: (line: Int, index: Int, distance: Double)?
        for (l, line) in lines.enumerated() {
            for (i, place) in line.enumerated() where !place.links.isEmpty {
                let dLat = place.position.lat - c.latitude, dLon = (place.position.lon - c.longitude) * shrink
                let distance = dLat * dLat + dLon * dLon
                if distance < best?.distance ?? .infinity { best = (l, i, distance) }
            }
        }
        guard let best, let here = proxy.convert(lines[best.line][best.index].position.map, to: .local) else { return spot = nil }
        // Zoomed in, two places are far apart on screen and the pointer may be on the line between them.
        var nearest = here
        for i in [best.index - 1, best.index + 1] where lines[best.line].indices.contains(i) {
            guard let there = proxy.convert(lines[best.line][i].position.map, to: .local) else { continue }
            let dx = there.x - here.x, dy = there.y - here.y, length = dx * dx + dy * dy
            guard length > 0 else { continue }
            let f = min(1, max(0, ((point.x - here.x) * dx + (point.y - here.y) * dy) / length))
            let p = CGPoint(x: here.x + dx * f, y: here.y + dy * f)
            if hypot(p.x - point.x, p.y - point.y) < hypot(nearest.x - point.x, nearest.y - point.y) { nearest = p }
        }
        let isOnLine = hypot(nearest.x - point.x, nearest.y - point.y) < 16
        spot = isOnLine ? Spot(place: lines[best.line][best.index], point: nearest) : nil
    }
}

private struct HoverCard: View {
    let hover: Hover
    let path: [Forecast.Step]
    @State private var size = CGSize(width: 240, height: 130)

    var body: some View {
        GeometryReader { proxy in
            if let spot = hover.spot {
                Circle().fill(.white).stroke(Color.rail, lineWidth: 3).frame(width: 12, height: 12).position(spot.point)
                card(spot.place)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
                    .position(x: min(max(spot.point.x, size.width / 2 + 8), proxy.size.width - size.width / 2 - 8),
                              y: spot.point.y - size.height - 28 > 0 ? spot.point.y - size.height / 2 - 18 : spot.point.y + size.height / 2 + 18)
            }
        }
    }

    private func card(_ place: Place) -> some View {
        let kinds = LinkKind.allCases.filter { place.links[$0] != nil }
        return VStack(alignment: .leading, spacing: 8) {
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 4) {
                GridRow {
                    Text("")
                    ForEach(kinds, id: \.self) { kind in
                        HStack(spacing: 5) {
                            Circle().fill(place.links[kind]?.reading.level.color ?? .gray).frame(width: 8, height: 8)
                            Text(kind.title).fontWeight(.semibold)
                        }
                    }
                }
                row("Online", kinds) { place.links[$0]?.reading.ok.shareText }
                row("Speed", kinds) { place.links[$0]?.reading.kbps?.speedText }
                row("Delay", kinds) { place.links[$0]?.reading.rtt.map { "\(Int($0)) ms" } }
                if kinds.contains(where: { place.links[$0]?.reading.network != nil }) {
                    row("Network", kinds) { place.links[$0].flatMap { [$0.reading.network, $0.reading.provider?.withoutLegalForm].compactMap { $0 }.joined(separator: ", ") } }
                }
                if kinds.contains(where: { place.links[$0]?.reading.rssi != nil }) {
                    row("Signal", kinds) { place.links[$0]?.reading.rssi.map { "\(Int($0)) dBm" } }
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                if let time = passing(place) { Text("You'll be here around \(clock(time))").foregroundStyle(.primary) }
                if let newest = place.links.values.max(by: { $0.newest < $1.newest }) {
                    let journeys = place.links.values.map(\.journeys).max() ?? 1
                    Text("\(journeys) \(journeys == 1 ? "journey" : "journeys"), last on \(Date(timeIntervalSince1970: newest.newest).formatted(date: .abbreviated, time: .omitted))")
                }
            }
            .foregroundStyle(.secondary)
        }
        .font(.caption).monospacedDigit()
        .padding(12)
        .fixedSize()
        .glassEffect(.regular, in: .rect(cornerRadius: 14, style: .continuous))
    }

    private func row(_ name: String, _ kinds: [LinkKind], _ value: @escaping (LinkKind) -> String?) -> some View {
        GridRow {
            Text(name).foregroundStyle(.secondary)
            ForEach(kinds, id: \.self) { Text(value($0) ?? "–") }
        }
    }

    /// Seconds until the train gets there, if it's on the way.
    private func passing(_ place: Place) -> Double? {
        path.map { ($0.time, $0.position.distance(to: place.position)) }.filter { $0.1 < 300 }.min { $0.1 < $1.1 }?.0
    }
}

private func clock(_ seconds: Double) -> String { (Date.now + seconds).formatted(date: .omitted, time: .shortened) }

private extension String {
    /// "Vodafone GmbH" -> "Vodafone"
    var withoutLegalForm: String { replacing(/,? (GmbH|AG|SE|Ltd\.?|Inc\.?|S\.?A\.?|B\.?V\.?)( &.*)?$/, with: "") }
}

private extension Coordinate {
    var map: CLLocationCoordinate2D { .init(latitude: lat, longitude: lon) }
}
