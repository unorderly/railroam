import SwiftUI
import RailroamCore
import RailroamUI

/// Separate pieces of glass, like Control Center. One large pane would be too thick to see through.
struct Panel: View {
    @Bindable var engine: Engine
    let open: (Shell.Page) -> Void
    var close: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let width = 344.0
    /// Around the glass, for its shadow.
    static let margin = EdgeInsets(top: 5, leading: 24, bottom: 32, trailing: 24)

    var body: some View {
        // Counted from the top.
        let firstLink = engine.offer == nil ? 1 : 2, notes = firstLink + max(engine.links.count, 1)
        let recording = notes + (engine.phoneResting || engine.problem != nil ? 1 : 0), last = recording + 1
        VStack(spacing: 8) {
            header.clipShape(Pane.shape).background { PaneShadow() }.unfolds(0, of: last)
            if let offer = engine.offer { OfferPane(engine: engine, offer: offer).unfolds(1, of: last) }
            if engine.links.isEmpty { note("Join a Wi-Fi network or plug in your iPhone with Personal Hotspot on.").unfolds(firstLink, of: last) }
            ForEach(Array(engine.links.enumerated()), id: \.element.id) { index, link in
                LinkRow(link: link, isLoggingIn: engine.isLoggingIn, active: link.service.device == engine.activeDevice, ahead: engine.forecast?.links[link.kind] ?? []) {
                    engine.autoSwitch = false
                    engine.use(link)
                } login: { Task { if await !engine.logIn() { open(.login) } } }
                    .unfolds(firstLink + index, of: last)
            }
            .animation(reduceMotion ? nil : .smooth, value: engine.activeDevice)
            if engine.phoneResting { note("iPhone is off until you're on a train or lose Wi-Fi.").unfolds(notes, of: last) }
            if let problem = engine.problem { note(problem, .red).unfolds(notes, of: last) }
            RecordingCard(engine: engine).unfolds(recording, of: last)
            VStack(spacing: 0) {
                Toggle(isOn: $engine.autoSwitch) {
                    Label("Switch automatically", systemImage: "arrow.left.arrow.right").labelStyle(MenuLabel())
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch).controlSize(.mini).padding(.horizontal, 8).frame(height: 28)
                if let version = engine.updates.version {
                    MenuRow(title: "Update to \(version)…", symbol: "arrow.down.circle") {
                        close()
                        engine.updates.check()
                    }
                }
                MenuRow(title: "Map", symbol: "map") { open(.map) }
                MenuRow(title: engine.isSetUp ? "Setup…" : "Finish Setup…", symbol: "gearshape", hint: "⌘,") { open(.setup) }.keyboardShortcut(",")
                MenuRow(title: "Quit Railroam", symbol: "power", hint: "⌘Q") { NSApplication.shared.terminate(nil) }
                    .keyboardShortcut("q")
            }
            .padding(6).pane().unfolds(last, of: last)
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: Self.width)
        .padding(Self.margin)
        // A click between the pieces is a click outside.
        .background { Button(action: close) { Color.clear.contentShape(.rect) }.buttonStyle(.plain).focusable(false).accessibilityHidden(true) }
        .task {
            while !Task.isCancelled {
                await engine.loadStats()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    private func note(_ text: String, _ style: some ShapeStyle = .secondary) -> some View {
        Text(text).font(.callout).foregroundStyle(style).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).padding(12).pane()
    }

    private var header: some View {
        JourneyScene(segments: engine.forecast?.segments ?? [], stop: engine.stopAhead, kmh: engine.kmh ?? 0, series: engine.train?.series)
            .frame(height: 168)
            .overlay(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(engine.headline).font(.system(.title2, design: .rounded, weight: .bold)).lineLimit(2)
                    if let status = engine.status { Text(status).font(.callout).opacity(0.85).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8) }
                }
                .foregroundStyle(.white).padding(14)
                .accessibilityElement(children: .combine).accessibilityAddTraits(.isHeader)
            }
    }
}

/// One piece of glass of the panel.
private struct Pane: ViewModifier {
    static let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        // Takes some contrast from text behind the glass, so the text on it stays readable.
        content.background((scheme == .dark ? Color.black : .white).opacity(scheme == .dark ? 0.35 : 0.3), in: Self.shape)
            .glassEffect(.regular, in: Self.shape)
            .background { PaneShadow() }
    }
}

/// Only around the glass. Below it, it would be seen through it.
private struct PaneShadow: View {
    var body: some View {
        ZStack {
            Pane.shape.fill(.black.opacity(0.28)).blur(radius: 9).offset(y: 4)
            Pane.shape.fill(.black).blendMode(.destinationOut)
        }
        .compositingGroup().allowsHitTesting(false).accessibilityHidden(true)
    }
}

/// Whether the glass below the menu bar item is there, or on its way out.
@MainActor @Observable
final class Presence {
    var isShown = false
    /// Until the last piece is gone.
    static let farewell = 0.35
}

/// The pieces come out of the menu bar one after the other, and go back the other way round.
private struct Unfolding: ViewModifier {
    let place: Int
    let last: Int
    @Environment(Presence.self) private var presence: Presence?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let isShown = presence?.isShown ?? true, moves = !isShown && !reduceMotion
        let animation: Animation = isShown ? .smooth(duration: 0.32) : .easeIn(duration: 0.14)
        let delay = reduceMotion ? 0 : isShown ? Double(place) * 0.045 : Double(last - place) * 0.025
        content.scaleEffect(moves ? 0.94 : 1, anchor: .top).offset(y: moves ? -12 : 0).opacity(isShown ? 1 : 0)
            .animation(animation.delay(delay), value: isShown)
    }
}

extension View {
    func pane() -> some View { modifier(Pane()) }
    func unfolds(_ place: Int = 0, of last: Int = 0) -> some View { modifier(Unfolding(place: place, last: last)) }
}

extension Engine {
    var headline: String {
        let drop = forecast?.nextDrop
        if isOffline { return drop?.endsIn.map { "Back in about \(Self.span($0))" } ?? "No internet" }
        if let drop, drop.startsIn > 0 { return "Drops in about \(Self.span(drop.startsIn))" }
        guard let active = activeLink else { return "No connection" }
        return forecast == nil ? "Using \(active.title)" : "Clear for the next 15 minutes"
    }

    var status: String? {
        var parts: [String] = []
        if let drop = forecast?.nextDrop, drop.startsIn > 0, let end = drop.endsIn { parts.append("for \(Self.span(end - drop.startsIn))") }
        if let model = train?.model { parts.append(model) }
        if let kmh, hasPosition { parts.append("\(Int(kmh)) km/h") }
        if let nextStop { parts.append(nextStop.name + (nextStop.arrival.map { " " + $0.formatted(date: .omitted, time: .shortened) } ?? "")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    var stopAhead: JourneyScene.Stop? {
        nextStop.flatMap { stop in stop.arrival.map { .init(name: stop.name, time: $0.timeIntervalSinceNow) } }
    }
}

struct MenuLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon.foregroundStyle(.secondary).frame(width: 18)
            configuration.title
        }
    }
}

struct MenuRow: View {
    let title: String
    let symbol: String
    var hint = ""
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack {
                Label(title, systemImage: symbol).labelStyle(MenuLabel())
                Spacer()
                Text(hint).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
            .padding(.horizontal, 8).frame(height: 28)
            .background(.primary.opacity(hovered ? 0.08 : 0), in: .rect(cornerRadius: 14, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

struct LinkRow: View {
    let link: Link
    let isLoggingIn: Bool
    let active: Bool
    /// What to expect in the next 15 minutes.
    let ahead: [Forecast.Segment]
    let use: () -> Void
    let login: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: link.kind.symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(active ? Color.rail : .gray, in: .rect(cornerRadius: 8, style: .continuous))
                    .overlay(alignment: .bottomTrailing) {
                        Circle().fill(color).stroke(Color(nsColor: .windowBackgroundColor), lineWidth: 2).frame(width: 10, height: 10).offset(x: 3, y: 3)
                    }
                    // On glass, system colours would take on what's behind them.
                    .environment(\.backgroundMaterial, nil)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(link.title).fontWeight(.semibold)
                    Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
                Spacer()
                if link.needsLogin {
                    if isLoggingIn { ProgressView().controlSize(.small) }
                    Button("Log In", action: login).buttonStyle(.borderedProminent).tint(.rail).disabled(isLoggingIn)
                } else if active {
                    Text("In use").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                } else {
                    Button("Use", action: use).buttonStyle(.bordered)
                }
            }
            if ahead.contains(where: { $0.level != .unknown }) { Strip(segments: ahead) }
        }
        .buttonBorderShape(.capsule).controlSize(.small)
        .padding(12).pane()
    }

    private var color: Color {
        switch link.health.state {
        case .good: .green
        case .weak: .orange
        case .down: .red
        case .unknown: .gray
        }
    }

    private var detail: String {
        if link.needsLogin { return "Login page not accepted yet" }
        switch link.health.state {
        case .unknown: return "Checking…"
        case .down: return "No internet"
        case .good, .weak:
            return [link.health.kbps?.speedText, link.health.medianRtt.map { "\(Int($0)) ms" }].compactMap { $0 }.joined(separator: " · ")
        }
    }
}

/// One link over the next 15 minutes.
struct Strip: View {
    let segments: [Forecast.Segment]
    private let horizon = 900.0

    var body: some View {
        Canvas { context, size in
            for s in segments where s.start < horizon {
                let x = s.start / horizon * size.width, w = (min(s.end, horizon) - s.start) / horizon * size.width
                context.fill(Path(CGRect(x: x, y: 0, width: w + 0.5, height: size.height)), with: .color(s.level.color))
            }
        }
        .frame(height: 5)
        .background(.quaternary)
        .clipShape(.capsule)
        .help("The next 15 minutes")
        .accessibilityHidden(true)
    }
}

/// Whether this journey is recorded, and what it was like so far.
struct RecordingCard: View {
    @Bindable var engine: Engine

    var body: some View {
        VStack(spacing: 9) {
            HStack(spacing: 10) {
                Image(systemName: "point.topleft.down.to.point.bottomright.curvepath.fill")
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(engine.isRecording ? Color.rail : .gray, in: .rect(cornerRadius: 8, style: .continuous))
                    .environment(\.backgroundMaterial, nil)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(engine.recordingTitle).fontWeight(.semibold)
                    Text(engine.recordingDetail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 4)
                Toggle("Record journeys", isOn: $engine.recordsJourneys).toggleStyle(.switch).controlSize(.mini).labelsHidden()
            }
            if engine.isRecording, let stats = engine.stats {
                Divider()
                HStack(spacing: 8) {
                    if let metres = stats.metres { Figure("\(Int(metres / 1000)) km", "in \(stats.duration)") } else { Figure(stats.duration, "recorded") }
                    if let used = stats.used { Figure(used.online.shareText, "online") }
                    if let top = stats.topKmh { Figure("\(Int(top))", "km/h top") }
                }
                if let used = stats.used {
                    Text(used.gapText + (stats.switches > 0 ? " · switched \(stats.switches) \(stats.switches == 1 ? "time" : "times")" : ""))
                        .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(12).pane()
    }
}

extension JourneyStats {
    var duration: String { Duration.seconds(max(60, seconds)).formatted(.units(allowed: [.hours, .minutes], width: .narrow)) }
}

extension JourneyStats.Line {
    var gapText: String {
        gaps == 0 ? "No gaps" : gaps == 1 ? "1 gap of \(longestGapText)" : "\(gaps) gaps, the longest \(longestGapText)"
    }

    var longestGapText: String { longestGap < 90 ? "\(Int(longestGap.rounded())) s" : "\(Int((longestGap / 60).rounded())) min" }
}

extension Engine {
    var recordingTitle: String {
        if !recordsJourneys { return "Recording is off" }
        return isRecording ? "Recording this journey" : "Record journeys"
    }

    var recordingDetail: String {
        if !recordsJourneys { return "You only get warnings on routes you've recorded." }
        if !isRecording { return "Starts when you use your iPhone or the train Wi-Fi." }
        if let forecast { return "Warnings are based on \(forecast.tripCount) \(forecast.tripCount == 1 ? "journey" : "journeys")." }
        if !hasPosition { return needsLocationAccess ? "Warnings need location access. Allow it in Setup." : "Warnings need a position, and there's none yet." }
        return journeyCount == 0 ? "Warnings start the next time you take this route." : "This stretch is new. Warnings start next time."
    }

    /// Why there's no forecast, where the title isn't next to it.
    var historyHint: String {
        recordsJourneys && !isRecording ? "Journeys are recorded when you use your iPhone or the train Wi-Fi." : "\(recordingTitle). \(recordingDetail)"
    }
}
