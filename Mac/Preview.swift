#if DEBUG
import CoreLocation
import SwiftUI
import RailroamCore
import RailroamUI

/// Takes pictures of the real views without showing anything on screen.
/// `Railroam --picture <menu|map|offer|setup|icons> <file.png> [--dark] [--after s] [--examples] [--pointer x y] [--mode Speed]`
/// For pictures others will see, use `--examples` with the map. It never shows real journeys.
@MainActor
enum Preview {
    static func take(_ what: String, to path: String, _ arguments: [String]) {
        func value(_ name: String, _ offset: Int = 1) -> String? {
            arguments.firstIndex(of: name).flatMap { arguments.indices.contains($0 + offset) ? arguments[$0 + offset] : nil }
        }
        let after = value("--after").flatMap(Double.init)
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApplication.shared.appearance = NSAppearance(named: arguments.contains("--dark") ? .darkAqua : .aqua)
        Task {
            switch what {
            case "icons": icons(to: path)
            case "replay": replay()
            case "marker": marker(to: path)
            case "item":
                // The only one that shows something, for two seconds: an icon in the menu bar.
                NSApplication.shared.setActivationPolicy(.accessory)
                let shell = Shell()
                shell.addItem()
                for _ in 0..<4 {
                    try? await Task.sleep(for: .seconds(0.5))
                    print(shell.item?.button?.window?.frame as Any, shell.item?.isVisible as Any, shell.item?.button?.image?.size as Any)
                }
            case "shell": await rehearseShell()
            case "record": try? example().rehearseRecording()
            case "menu":
                // The panel as it really opens, on something to see through the glass.
                let engine = example(isNew: arguments.contains("--new"))
                engine.recordsJourneys = !arguments.contains("--off")
                let shell = Shell(engine: engine), backdrop = Stage(size: CGSize(width: 480, height: 760))
                backdrop.contentView = NSHostingView(rootView: Backdrop(isPlain: arguments.contains("--plain"), hasText: !arguments.contains("--blank")))
                shell.rehearsedAnchor = NSRect(x: 130, y: 800, width: 40, height: 24)
                hide(backdrop)
                shell.toggle()
                try? await Task.sleep(for: .seconds(0.1))
                await picture(of: [backdrop] + NSApplication.shared.windows.filter { $0 is MenuPanel }, to: path, after: after ?? 3)
            case "together":
                // The panel over the map, for the README and the website.
                do { try await writeExamples() } catch { print(error); exit(1) }
                let engine = Engine(), map = Stage(size: CGSize(width: 1040, height: 700)), shell = Shell(engine: example())
                await engine.rehearse(at: value("--at").flatMap(Double.init) ?? 0.35)
                JourneyMap.Rehearsal.span = value("--span").flatMap(Double.init) ?? 1.4
                JourneyMap.Rehearsal.shift = value("--shift").flatMap(Double.init) ?? 0
                Shell.fill(map, .map, engine)
                hide(map)
                try? await Task.sleep(for: .seconds(after ?? 12))
                shell.rehearsedAnchor = NSRect(x: 100, y: 790, width: 40, height: 24)
                shell.toggle()
                try? await Task.sleep(for: .seconds(0.1))
                // The map was there first.
                NSApplication.shared.windows.first { $0 is MenuPanel }?.makeKey()
                await picture(of: [map] + NSApplication.shared.windows.filter { $0 is MenuPanel }, to: path, after: 3)
            case "motion":
                // Pictures one after the other while the panel opens and closes.
                let shell = Shell(engine: example()), backdrop = Stage(size: CGSize(width: 480, height: 760))
                backdrop.contentView = NSHostingView(rootView: Backdrop(isPlain: arguments.contains("--plain")))
                shell.rehearsedAnchor = NSRect(x: 130, y: 800, width: 40, height: 24)
                hide(backdrop)
                try? await Task.sleep(for: .seconds(1))
                var frames: [(String, CGImage)] = []
                for _ in 0..<2 {
                    let start = ContinuousClock.now
                    shell.toggle()
                    guard let panel = NSApplication.shared.windows.last(where: { $0 is MenuPanel && $0.isVisible }) else { exit(1) }
                    while (ContinuousClock.now - start).seconds < 0.62 {
                        let time = (ContinuousClock.now - start).seconds
                        if let image = capture([backdrop, panel]) { frames.append((time.formatted(.number.precision(.fractionLength(2))), image)) }
                        try? await Task.sleep(for: .seconds(0.05))
                    }
                    try? await Task.sleep(for: .seconds(1))
                }
                let strip = VStack { ForEach([0, frames.count / 2], id: \.self) { row in
                    HStack { ForEach(frames.indices.dropFirst(row).prefix(frames.count / 2), id: \.self) { i in
                        VStack { Text(frames[i].0); Image(decorative: frames[i].1, scale: 5) }
                    } }
                } }.padding().background(.white)
                let renderer = ImageRenderer(content: strip)
                renderer.scale = 2
                if let image = renderer.cgImage { save(image, to: path) }
            case "offer":
                let engine = example(), backdrop = Stage(size: CGSize(width: 480, height: 300))
                engine.preview(only: value("--with").map { $0.split(separator: ",").map(String.init) } ?? [])
                let shell = Shell(engine: engine)
                backdrop.contentView = NSHostingView(rootView: Backdrop(isPlain: arguments.contains("--plain")))
                shell.rehearsedAnchor = NSRect(x: 130, y: 330, width: 40, height: 24)
                hide(backdrop)
                shell.show(arguments.contains("--plug") ? .plugIn : .join("WIFI@DB"))
                await picture(of: [backdrop] + NSApplication.shared.windows.filter { $0 is MenuPanel }, to: path, after: after ?? 2)
            case "portal":
                // What this Wi-Fi's login looks like. Logs in for real with --accept.
                let interfaces = Interfaces()
                try? await Task.sleep(for: .seconds(2))
                guard let wifi = interfaces["en0"] else { exit(1) }
                let client = BoundClient(interface: wifi)
                print("reach:", await client.reach())
                guard let portal = await client.portal(first: nil) else { print("no portal"); exit(0) }
                print(portal)
                if arguments.contains("--accept") {
                    print("accepted:", await client.acceptTerms(of: portal))
                    for _ in 0..<5 {
                        print("reach:", await client.reach())
                        try? await Task.sleep(for: .seconds(1))
                    }
                }
            case "login":
                // A real page over the real Wi-Fi, whatever the Mac itself uses.
                let interfaces = Interfaces()
                try? await Task.sleep(for: .seconds(2))
                guard let wifi = interfaces["en0"], let url = value("--url").flatMap(URL.init(string:)) else { exit(1) }
                let window = Stage(size: CGSize(width: 480, height: 680))
                window.contentView = NSHostingView(rootView: LoginView(client: BoundClient(interface: wifi), url: url) { print("online") })
                await picture(of: [window], to: path, after: after ?? 12)
            case "panel":
                let engine = example()
                await engine.loadStats()
                let backdrop = Stage(size: CGSize(width: 460, height: 700)), panel = Stage(size: CGSize(width: Panel.width, height: 640))
                backdrop.contentView = NSHostingView(rootView: Backdrop())
                panel.styleMask = [.borderless]
                panel.isOpaque = false
                panel.backgroundColor = .clear
                panel.contentView = NSHostingView(rootView: Panel(engine: engine, open: { _ in }).frame(maxHeight: .infinity, alignment: .top).ignoresSafeArea())
                panel.setFrame(backdrop.frame.insetBy(dx: 58, dy: 30), display: true)
                if arguments.contains("--switch") {
                    // Caught in the middle of a switch.
                    Task {
                        try? await Task.sleep(for: .seconds((after ?? 3) - 0.15))
                        engine.use(engine.links[0], pretending: true)
                    }
                }
                await picture(of: [backdrop, panel], to: path, after: after ?? 3)
            case "map":
                let engine = Engine()
                if arguments.contains("--examples") {
                    do { try await writeExamples() } catch { print(error); exit(1) }
                    await engine.rehearse(at: value("--at").flatMap(Double.init) ?? 0.35)
                } else { await engine.loadJourneys() }
                JourneyMap.Rehearsal.pointer = value("--pointer").flatMap(Double.init).flatMap { x in value("--pointer", 2).flatMap(Double.init).map { CGPoint(x: x, y: $0) } }
                JourneyMap.Rehearsal.metric = value("--mode").flatMap(JourneyMap.Metric.init(rawValue:))
                JourneyMap.Rehearsal.showsModes = arguments.contains("--modes")
                JourneyMap.Rehearsal.span = value("--span").flatMap(Double.init)
                let window = Stage(size: CGSize(width: 1040, height: 700))
                Shell.fill(window, .map, engine)
                await picture(of: [window], to: path, after: after ?? 12)
            default:
                guard let page = Shell.Page(rawValue: what) else { exit(1) }
                let window = Stage(size: CGSize(width: 480, height: 600)), engine = example()
                engine.hasUnlimitedData = arguments.contains("--new") ? nil : true
                Shell.fill(window, page, engine)
                await picture(of: [window], to: path, after: after ?? 4)
            }
            exit(0)
        }
    }

    /// Three made-up journeys from Hannover to Würzburg, in a folder of their own.
    private static func writeExamples() async throws {
        Engine.folder = FileManager.default.temporaryDirectory.appending(path: "examples-\(getpid())")
        try FileManager.default.createDirectory(at: Engine.folder, withIntermediateDirectories: true)
        let store = try Store(path: Engine.folder.appending(path: "journeys.sqlite").path)
        func length(_ line: Rails.Line) -> Double { zip(line.points, line.points.dropFirst()).reduce(0) { $0 + Coordinate($1.0).distance(to: Coordinate($1.1)) } }
        guard let line = await Rails.all.value.lines.filter(\.isFast).max(by: { length($0) < length($1) }) else { return }
        let points = line.points.reversed().map(Coordinate.init)
        /// Kilometres with no connection, and with a weak one.
        let gaps: [LinkKind: (dead: [ClosedRange<Double>], weak: [ClosedRange<Double>])] = [
            .cellular: ([83...88, 143...147, 187...190, 262...265], [58...62, 121...130, 158...163, 200...206, 226...229, 301...306]),
            .train: ([82...86, 144...148, 211...215, 263...266], [34...41, 118...132, 157...166, 199...208, 224...236, 290...299]),
        ]
        for (trip, day) in [18.0, 11, 4].enumerated() {
            var time = Date(timeIntervalSince1970: 1_797_600_000 - day * 86_400).timeIntervalSince1970, km = 0.0, count = 0
            for (a, b) in zip(points, points.dropFirst()) {
                let distance = a.distance(to: b), steps = max(1, Int(distance / 130))
                for step in 0..<steps {
                    let share = Double(step) / Double(steps), wave = sin(km / 7 + Double(trip)), kmh = 205 + 38 * sin(km / 31)
                    let place = Coordinate(lat: a.lat + (b.lat - a.lat) * share, lon: a.lon + (b.lon - a.lon) * share)
                    let shift = Double(trip) * 0.4
                    func isDead(_ kind: LinkKind) -> Bool { gaps[kind]?.dead.contains { $0.contains(km - shift) } ?? false }
                    func isWeak(_ kind: LinkKind) -> Bool { gaps[kind]?.weak.contains { $0.contains(km + shift) } ?? false }
                    let used: LinkKind = (isDead(.cellular) || isWeak(.cellular)) && !isDead(.train) ? .train : .cellular
                    count += 1
                    for kind in [LinkKind.cellular, .train] {
                        let isDead = isDead(kind), isWeak = isWeak(kind)
                        let delay = (kind == .cellular ? 62.0 : 190) + 25 * wave + (isWeak ? 620 : 0)
                        let speed = isDead ? nil : (kind == .cellular ? 21_000.0 : 2_600) * (1 + 0.5 * wave) * (isWeak ? 0.06 : 1)
                        try store.insert(Sample(trip: Int64(trip + 1), time: time, kind: kind, rttMs: isDead ? nil : delay, kbps: count % 12 == 0 ? speed : nil,
                                                rssi: kind == .train ? -58 + 6 * wave : nil, rating: kind == .cellular ? (isWeak ? "LTE" : "5G") : nil,
                                                position: place, kmh: kmh, active: kind == used), source: "portal")
                    }
                    km += distance / Double(steps) / 1000
                    time += distance / Double(steps) / (kmh / 3.6)
                }
            }
        }
    }

    /// How often today's rules would have switched on the last journey.
    private static func replay() {
        guard let store = try? Store(path: Engine.folder.appending(path: "journeys.sqlite").path), let trip = try? store.journeys().last?.trip,
              let samples = try? store.samples(trip: trip), let first = samples.first?.time, let last = samples.last?.time else { return }
        for limited in [false, true] {
            var policy = SwitchPolicy(), health: [String: LinkHealth] = [:], active = "train", count = 0, seconds = ["train": 0, "cellular": 0], next = 0
            for now in stride(from: first, through: last, by: 1) {
                while next < samples.count, samples[next].time <= now {
                    let s = samples[next]
                    if let kbps = s.kbps { health[s.kind.rawValue, default: .init()].kbps = kbps } else {
                        health[s.kind.rawValue, default: .init()].add(ProbeResult(time: Date(timeIntervalSince1970: s.time), rttMs: s.rttMs))
                    }
                    next += 1
                }
                for kind in health.keys {
                    // A probe is written down when it ends. A failed one takes about six seconds.
                    let coming = samples[next...].prefix(40).first { $0.kind.rawValue == kind && $0.kbps == nil }
                    let start = coming.map { $0.time - ($0.rttMs ?? 6000) / 1000 }
                    health[kind]?.waitingSince = start.flatMap { $0 <= now ? Date(timeIntervalSince1970: $0) : nil }
                }
                seconds[active, default: 0] += 1
                if let to = policy.decide(now: Date(timeIntervalSince1970: now), active: active, links: health, limited: limited ? ["cellular"] : []) {
                    active = to
                    count += 1
                }
            }
            print(limited ? "limited:" : "unlimited:", count, "switches in", Int(last - first) / 60, "min,", seconds)
        }
    }

    /// - Parameter isNew: on a route without any recordings.
    private static func example(isNew: Bool = false) -> Engine {
        // No drawing with somebody else's logo in pictures for the public.
        let engine = Engine(), isPlain = CommandLine.arguments.contains("--no-logo")
        engine.isSetUp = true
        engine.autoSwitch = true
        func health(_ rtt: Double, _ kbps: Double) -> LinkHealth {
            var h = LinkHealth()
            for _ in 0..<5 { h.add(ProbeResult(time: .now, rttMs: rtt)) }
            h.kbps = kbps
            return h
        }
        let wifi = Link(service: Service(name: "Wi-Fi", device: "en0", address: "a", router: "b", isWiFi: true), kind: .train, health: health(210, 1900))
        let usb = Link(service: Service(name: "iPhone USB", device: "en7", address: "c", router: "d", isWiFi: false), kind: .cellular, health: health(62, 24_300))
        engine.preview(
            links: [wifi, usb], active: "en7",
            forecast: isNew ? nil : Forecast(
                segments: [.init(start: 0, end: 110, level: .good), .init(start: 110, end: 290, level: .dead), .init(start: 290, end: 520, level: .good),
                           .init(start: 520, end: 610, level: .weak), .init(start: 610, end: 900, level: .good)],
                links: [.cellular: [.init(start: 0, end: 110, level: .good), .init(start: 110, end: 290, level: .dead), .init(start: 290, end: 900, level: .good)],
                        .train: [.init(start: 0, end: 80, level: .good), .init(start: 80, end: 300, level: .dead), .init(start: 300, end: 520, level: .weak), .init(start: 520, end: 900, level: .good)]],
                nextDrop: .init(startsIn: 110, endsIn: 290, position: Coordinate(lat: 50, lon: 8)), dropsSoon: [], tripCount: 3),
            train: TrainStatus(position: nil, kmh: 212, now: "WEAK", next: "UNSTABLE", nextIn: 600, series: isPlain ? nil : "412"),
            nextStop: NextStop(name: isPlain ? "Göttingen" : "Wittenberg", arrival: .now + 700), journeys: isNew ? 0 : 3)
        return engine
    }

    /// Every menu bar icon, on light and dark.
    private static func icons(to path: String) {
        let icons = LinkKind.allCases.flatMap { kind in (0...4).map { MenuIcon.image(kind, bars: $0, isDown: $0 == 0) } }
        let grid = VStack(spacing: 0) {
            ForEach([ColorScheme.light, .dark], id: \.self) { scheme in
                HStack(spacing: 14) { ForEach(Array(icons.enumerated()), id: \.offset) { Image(nsImage: $1) } }
                    .foregroundStyle(scheme == .dark ? .white : .black)
                    .padding(8).background(scheme == .dark ? .black : .white)
            }
        }
        let renderer = ImageRenderer(content: grid)
        renderer.scale = 2
        if let image = renderer.cgImage { save(image, to: path) }
    }

    /// The train on the map, large and as it is.
    private static func marker(to path: String) {
        let renderer = ImageRenderer(content: HStack { TrainMarker(heading: 0, scale: 6); TrainMarker(heading: 35, scale: 6); TrainMarker(heading: 35) }
            .padding(20).background(Color(red: 0.9, green: 0.93, blue: 0.87)))
        renderer.scale = 2
        if let image = renderer.cgImage { save(image, to: path) }
    }

    /// Something to see through the glass.
    private struct Backdrop: View {
        var isPlain = false, hasText = true

        var body: some View {
            if CommandLine.arguments.contains("--sparse") { sparse } else if isPlain { page } else { colorful }
        }

        /// Mostly white, like a chat with a list beside it.
        private var sparse: some View {
            VStack(alignment: .leading, spacing: 0) {
                Color(white: 0.93).frame(height: 40).padding(.top, 90)
                Text("almost entirely, and the first message").padding(.vertical, 60)
                VStack(alignment: .leading, spacing: 14) {
                    Text("Usage").foregroundStyle(.secondary)
                    HStack { Image(systemName: "cpu"); Text("Previous agents"); Spacer(); Text("4"); Image(systemName: "chevron.right") }
                    Divider()
                    HStack { Image(systemName: "folder"); Text("Files changed"); Spacer(); Text("12"); Image(systemName: "chevron.right") }
                }
                .padding(16).background(Color(white: 0.985), in: .rect(cornerRadius: 12)).overlay { RoundedRectangle(cornerRadius: 12).stroke(.black.opacity(0.12)) }
                Text("page. A light tint keeps the text on the glass readable while you work.").padding(.top, 110)
            }
            .font(.title3).foregroundStyle(.black.opacity(0.85)).padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(.white).ignoresSafeArea()
        }

        /// A white window with some text, where glass has little to show.
        private var page: some View {
            VStack(alignment: .leading, spacing: 22) {
                if hasText {
                    Text(String(repeating: "Lorem ipsum dolor sit amet. ", count: 9)).lineSpacing(8)
                    HStack(spacing: 14) {
                        RoundedRectangle(cornerRadius: 12).fill(.blue.gradient)
                        RoundedRectangle(cornerRadius: 12).fill(.orange.gradient)
                        RoundedRectangle(cornerRadius: 12).fill(.green.gradient)
                    }
                    .frame(height: 90)
                    Text(String(repeating: "Lorem ipsum dolor sit amet. ", count: 6)).lineSpacing(8)
                    Text("Lorem ipsum dolor sit amet.").padding(14).background(.black.opacity(0.08), in: .capsule).frame(maxWidth: .infinity, alignment: .trailing)
                    Text(String(repeating: "Lorem ipsum dolor sit amet. ", count: 14)).lineSpacing(8)
                }
            }
            .font(.title3).foregroundStyle(.black.opacity(0.85)).padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top).background(.white).ignoresSafeArea()
        }

        private var colorful: some View {
            LinearGradient(colors: [.orange, .pink, .indigo, .teal], startPoint: .topLeading, endPoint: .bottomTrailing)
                .overlay { Text(String(repeating: "Lorem ipsum dolor sit amet. ", count: 90)).font(.title3).foregroundStyle(.white.opacity(0.7)) }
                .ignoresSafeArea()
        }
    }

    /// Lies behind the desktop picture, but claims to be visible, because covered maps aren't drawn.
    final class Stage: NSWindow {
        override var occlusionState: OcclusionState { .visible }
        override var canBecomeKey: Bool { true }
        override func constrainFrameRect(_ frame: NSRect, to _: NSScreen?) -> NSRect { frame }

        convenience init(size: CGSize) {
            self.init(contentRect: NSRect(origin: CGPoint(x: 60, y: 60), size: size), styleMask: [.titled, .fullSizeContentView], backing: .buffered, defer: false)
        }
    }

    /// Puts the windows where nobody sees them and takes a picture of just them.
    private static func picture(of windows: [NSWindow], to path: String, after seconds: Double) async {
        windows.forEach(hide)
        try? await Task.sleep(for: .seconds(seconds))
        let words = CommandLine.arguments
        if let i = words.firstIndex(of: "--click"), words.count > i + 2, let x = Double(words[i + 1]), let y = Double(words[i + 2]), let window = windows.last {
            click(window, CGPoint(x: x, y: y))
            let settle = words.firstIndex(of: "--settle").flatMap { words.count > $0 + 1 ? Double(words[$0 + 1]) : nil }
            try? await Task.sleep(for: .seconds(settle ?? 1.5))
        }
        // Popovers are windows of their own.
        guard let image = capture(windows + windows.flatMap { $0.childWindows ?? [] }) else { return print("capture failed") }
        save(image, to: path)
        print("captured", image.width, image.height, windows.last?.isKeyWindow == true ? "key" : "not key")
    }

    private static func capture(_ windows: [NSWindow]) -> CGImage? {
        typealias Capture = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
        var ids = windows.reversed().map { UnsafeRawPointer(bitPattern: $0.windowNumber) }
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray"),
              let list = CFArrayCreate(nil, &ids, ids.count, nil) else { return nil }
        return unsafeBitCast(symbol, to: Capture.self)(.null, list, 0)?.takeRetainedValue()
    }

    /// Below the desktop picture.
    static func hide(_ window: NSWindow) {
        window.level = .init(Int(CGWindowLevelForKey(.desktopWindow)) - 1)
        window.collectionBehavior = [.stationary, .ignoresCycle]
        window.ignoresMouseEvents = true
        window.orderFrontRegardless()
    }

    /// Clicks inside this program only. The real pointer stays where it is.
    /// - Parameter point: from the top left.
    private static func click(_ window: NSWindow, _ point: CGPoint) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let place = NSPoint(x: point.x, y: window.frame.height - point.y)
            if let event = NSEvent.mouseEvent(with: type, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { window.sendEvent(event) }
        }
    }

    /// Opens the real panel, clicks through its rows and says which windows are open.
    private static func rehearseShell() async {
        let shell = Shell()
        shell.rehearsedAnchor = NSRect(x: 700, y: 900, width: 40, height: 24)
        func windows() -> String {
            NSApplication.shared.windows.filter { $0.isVisible && $0.alphaValue > 0 }.map { "\($0 is MenuPanel ? "panel" : $0.title) \(Int($0.frame.width))x\(Int($0.frame.height)) top \(Int($0.frame.maxY))" }.sorted().joined(separator: ", ")
        }
        for (row, fromBottom) in [("Map", 108.0), ("Setup", 80)] {
            shell.toggle()
            try? await Task.sleep(for: .seconds(1.5))
            print("panel open:", windows())
            guard let panel = NSApplication.shared.windows.first(where: { $0 is MenuPanel && $0.isVisible }) else { return print("no panel") }
            click(panel, CGPoint(x: 60, y: panel.frame.height - fromBottom))
            try? await Task.sleep(for: .seconds(1.5))
            print("clicked \(row):", windows())
        }
        shell.toggle()
        try? await Task.sleep(for: .seconds(1))
        shell.toggle()
        try? await Task.sleep(for: .seconds(1))
        print("opened and closed:", windows())
        shell.toggle()
        try? await Task.sleep(for: .seconds(1.5))
        guard let panel = NSApplication.shared.windows.first(where: { $0 is MenuPanel && $0.isVisible }) else { return print("no panel") }
        // Below the header.
        click(panel, CGPoint(x: 200, y: Panel.margin.top + 172))
        try? await Task.sleep(for: .seconds(1))
        print("clicked between the pieces:", windows())
    }

    private static func save(_ image: CGImage, to path: String) {
        try? NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}

private extension Coordinate {
    init(_ c: CLLocationCoordinate2D) { self.init(lat: c.latitude, lon: c.longitude) }
}
#endif
