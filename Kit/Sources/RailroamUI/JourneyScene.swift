import ImageIO
import SwiftUI
import RailroamCore

/// Your train and the line ahead of it. Stretches without internet are tunnels.
public struct JourneyScene: View {
    public struct Stop: Equatable {
        public var name: String
        /// Seconds from now.
        public var time: Double
        public init(name: String, time: Double) {
            self.name = name
            self.time = time
        }
    }

    let segments: [Forecast.Segment]
    let stop: Stop?
    let kmh: Double
    let series: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var phase
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var motion = Motion()
    /// Counts how often the train has driven in.
    @State private var arrivals = 0
    @State private var isArriving = true

    public init(segments: [Forecast.Segment], stop: Stop? = nil, kmh: Double, series: String? = nil) {
        self.segments = segments
        self.stop = stop
        self.kmh = kmh
        self.series = series
    }

    private static let horizon = 900.0
    private static let nose: CGFloat = 104

    public var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 60, paused: reduceMotion || (kmh < 5 && !isArriving) || isHidden)) { context in
            let distance = motion.advance(to: context.date, kmh: kmh)
            let time = reduceMotion || !isArriving ? .infinity : motion.arrival.map { context.date.timeIntervalSince($0) } ?? 0
            Canvas { canvas, size in draw(canvas, size, context.date.timeIntervalSinceReferenceDate, distance, time) }
        }
        .task(id: arrivals) {
            motion.arrival = .now
            isArriving = true
            try? await Task.sleep(for: .seconds(Self.arrivalTime))
            if !Task.isCancelled { isArriving = false }
        }
        #if !os(macOS)
        .onChange(of: phase) { _, phase in
            if phase == .background {
                motion.arrival = nil
                isArriving = true
            } else if phase == .active, motion.arrival == nil { arrivals += 1 }
        }
        #endif
        .background(Color.rail)
        .accessibilityElement()
        .accessibilityLabel(summary)
    }

    private var isHidden: Bool {
        #if os(macOS)
        false // The phase isn't reliable in a menu bar panel, and hidden windows don't draw anyway.
        #else
        phase == .background
        #endif
    }

    private var summary: String {
        guard segments.contains(where: { $0.level != .unknown }) else { return "The line ahead isn't recorded yet" }
        let gaps = segments.filter { $0.level == .dead && $0.start < Self.horizon }
        guard let first = gaps.first else { return "No gaps expected in the next 15 minutes" }
        return "\(gaps.count) \(gaps.count == 1 ? "gap" : "gaps") in the next 15 minutes, the first in \(Int(first.start / 60)) minutes"
    }

    private static let arrivalTime = 2.4

    /// - Parameters:
    ///   - distance: how far the train has come, in seconds at 200 km/h.
    ///   - time: seconds since the train started to drive in.
    private func draw(_ canvas: GraphicsContext, _ size: CGSize, _ now: Double, _ distance: Double, _ time: Double) {
        func ease(_ x: Double) -> Double { 1 - pow(1 - min(1, max(0, x)), 3) }
        // First the train rolls in, then the line ahead of it is drawn and everything on it comes up.
        let trainShift = -(1 - ease(time / 1.7)) * (Self.nose + 12)
        let front = Self.nose + ease((time - 0.6) / 1.7) * (size.width - Self.nose + 80)
        func revealed(_ x: CGFloat) -> Double { ease((front - x) / 80) }
        let ground = size.height - 30
        func x(_ time: Double) -> CGFloat { Self.nose + time / Self.horizon * (size.width - Self.nose) }
        /// Things further away pass by more slowly.
        func shift(_ speed: Double, _ width: CGFloat) -> CGFloat {
            reduceMotion ? 0 : -CGFloat((distance * speed).truncatingRemainder(dividingBy: width))
        }

        let hills = shift(9, 260)
        for i in 0..<Int(size.width / 260) + 3 {
            let left = hills + CGFloat(i) * 260 - 120
            canvas.fill(Path(ellipseIn: CGRect(x: left, y: ground - 46, width: 230, height: 130)), with: .color(.railShape))
            canvas.fill(Path(ellipseIn: CGRect(x: left + 150, y: ground - 26, width: 170, height: 90)), with: .color(.railShape.opacity(0.7)))
        }
        let masts = shift(70, 64)
        for i in 0..<Int(size.width / 64) + 3 {
            let left = masts + CGFloat(i) * 64
            var mast = Path()
            mast.move(to: CGPoint(x: left, y: ground))
            mast.addLine(to: CGPoint(x: left, y: ground - 40))
            mast.addLine(to: CGPoint(x: left + 10, y: ground - 40))
            canvas.stroke(mast, with: .color(.white.opacity(0.16)), lineWidth: 1.5)
        }
        canvas.fill(Path(CGRect(x: 0, y: ground, width: size.width, height: size.height - ground)), with: .color(.mountain))

        // Mountains stand behind the line, their tunnels swallow it.
        for s in segments where s.level == .dead && s.start < Self.horizon {
            let left = s.start == 0 ? -30 : x(s.start), right = x(min(s.end, Self.horizon + 60)), top = min(52, 26 + (right - left) * 0.3) * revealed(max(left, Self.nose))
            guard top > 1 else { continue }
            var mountain = Path()
            mountain.move(to: CGPoint(x: left - 9, y: ground))
            mountain.addCurve(to: CGPoint(x: (left + right) / 2, y: ground - top), control1: CGPoint(x: left - 2, y: ground - top * 0.7),
                              control2: CGPoint(x: left + (right - left) * 0.2, y: ground - top))
            mountain.addCurve(to: CGPoint(x: right + 9, y: ground), control1: CGPoint(x: right - (right - left) * 0.2, y: ground - top),
                              control2: CGPoint(x: right + 2, y: ground - top * 0.7))
            mountain.closeSubpath()
            canvas.fill(mountain, with: .color(.mountain))
        }

        for (left, right, opacity) in [(0, Self.nose, 0.45), (max(front, Self.nose), size.width, 0.2)] where right > left {
            canvas.fill(Path(CGRect(x: left, y: ground - 2.5, width: right - left, height: 5)), with: .color(.white.opacity(opacity)))
        }
        var ahead = canvas
        ahead.clip(to: Path(CGRect(x: 0, y: 0, width: front, height: size.height)))
        let line = segments.isEmpty ? [.init(start: 0, end: Self.horizon, level: .unknown)] : segments
        for s in line where s.start < Self.horizon {
            var path = Path()
            path.move(to: CGPoint(x: x(s.start), y: ground))
            path.addLine(to: CGPoint(x: x(min(s.end, Self.horizon)) + 0.5, y: ground))
            // Not only the colour tells them apart.
            let dash: [CGFloat] = s.level == .dead ? [4, 4] : s.level == .weak ? [12, 3] : []
            ahead.stroke(path, with: .color(s.level.glow), style: StrokeStyle(lineWidth: 5, dash: dash))
        }

        let bob = reduceMotion || kmh < 5 ? 0 : sin(now * 9) * 0.35
        if let drawing = TrainDrawing.of(series) {
            // Drawn with a body of 103 pixels, whatever is on the roof.
            let scale = 33.0 / 103, size = CGSize(width: Double(drawing.width) * scale, height: Double(drawing.height) * scale)
            canvas.draw(Image(decorative: drawing, scale: 1), in: CGRect(origin: CGPoint(x: Self.nose + trainShift - size.width, y: ground - 2.5 - size.height + bob), size: size))
        } else {
            var moved = canvas
            moved.translateBy(x: trainShift, y: 0)
            train(moved, ground, bob: bob)
        }

        let faint = Color.white.opacity(contrast == .increased ? 1 : 0.7)
        let stopX = stop.flatMap { $0.time > 0 && $0.time < Self.horizon ? x($0.time) : nil }
        if let stop, let stopX {
            let radius = 6 * revealed(stopX), dot = CGRect(x: stopX - radius, y: ground - radius, width: radius * 2, height: radius * 2)
            var canvas = canvas
            canvas.opacity = revealed(stopX)
            canvas.fill(Path(ellipseIn: dot), with: .color(.white))
            canvas.fill(Path(ellipseIn: dot.insetBy(dx: radius * 0.58, dy: radius * 0.58)), with: .color(.rail))
            let name = canvas.resolve(Text(stop.name).font(.caption2.weight(.semibold)).foregroundStyle(.white))
            let half = name.measure(in: size).width / 2
            canvas.draw(name, at: CGPoint(x: min(max(stopX, half + 8), size.width - half - 8), y: ground + 16))
        }
        for minutes in segments.isEmpty ? [] : [5, 10] {
            let at = x(Double(minutes) * 60)
            // The name of the stop is more useful than a tick underneath it.
            if let stopX, abs(stopX - at) < 60 { continue }
            var canvas = canvas
            canvas.opacity = revealed(at)
            canvas.draw(Text("+\(minutes) min").font(.caption2).foregroundStyle(faint), at: CGPoint(x: at, y: ground + 16))
        }
    }

    private func train(_ canvas: GraphicsContext, _ ground: CGFloat, bob: Double) {
        let nose = Self.nose, top = ground - 31 + bob, bottom = ground - 4 + bob
        var body = Path()
        body.move(to: CGPoint(x: -10, y: top))
        body.addLine(to: CGPoint(x: nose - 34, y: top))
        body.addCurve(to: CGPoint(x: nose, y: bottom - 5), control1: CGPoint(x: nose - 15, y: top + 1), control2: CGPoint(x: nose - 1, y: bottom - 14))
        body.addQuadCurve(to: CGPoint(x: nose - 6, y: bottom), control: CGPoint(x: nose, y: bottom))
        body.addLine(to: CGPoint(x: -10, y: bottom))
        body.closeSubpath()
        canvas.fill(body, with: .color(.white))
        var inside = canvas
        inside.clip(to: body)
        inside.fill(Path(CGRect(x: -10, y: bottom - 8, width: nose, height: 3)), with: .color(Color(red: 0.93, green: 0.25, blue: 0.27)))
        for i in 0..<2 {
            inside.fill(Path(roundedRect: CGRect(x: CGFloat(i) * 21 - 6, y: top + 7, width: 15, height: 8), cornerRadius: 2.5), with: .color(.mountain))
        }
        var glass = Path()
        glass.move(to: CGPoint(x: nose - 36, y: top + 7))
        glass.addLine(to: CGPoint(x: nose - 21, y: top + 5))
        glass.addQuadCurve(to: CGPoint(x: nose - 9, y: top + 15), control: CGPoint(x: nose - 14, y: top + 8))
        glass.addLine(to: CGPoint(x: nose - 36, y: top + 15))
        glass.closeSubpath()
        inside.fill(glass, with: .color(.mountain))
        for wheel in [6.0, 20, nose - 30, nose - 17] {
            canvas.fill(Path(ellipseIn: CGRect(x: wheel, y: ground - 8, width: 7, height: 7)), with: .color(.mountain))
        }
    }
}

/// Adds up the way the train has come. Just multiplying time and speed would make the scenery jump whenever the speed changes.
@MainActor
private final class Motion {
    var arrival: Date?
    private var last: Date?
    private var speed = 0.0
    private var distance = 0.0

    func advance(to now: Date, kmh: Double) -> Double {
        let step = min(0.1, max(0, last.map { now.timeIntervalSince($0) } ?? 0))
        last = now
        speed += (kmh - speed) * min(1, step * 2)
        distance += step * speed / 200
        return distance
    }
}

/// The side views from Train Buddy, facing right.
enum TrainDrawing {
    private static let folder = Bundle.module.resourceURL?.appending(path: "Trains")

    private static let all: [String: CGImage] = {
        guard let folder, let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [:] }
        return files.reduce(into: [:]) { result, file in
            guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return }
            result[String(file.deletingPathExtension().lastPathComponent.dropFirst(2))] = image
        }
    }()

    static func of(_ series: String?) -> CGImage? { series.flatMap { all[$0] } }
}
