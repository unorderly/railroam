import AppKit
import SwiftUI
import RailroamCore

/// The menu bar item, its panel and the app's windows. SwiftUI's own menu bar panel can't be
/// closed from code and keeps its content alive, so it couldn't make way for the map.
@MainActor
final class Shell: NSObject, NSApplicationDelegate, NSWindowDelegate {
    enum Page: String { case map, setup, login }

    let engine: Engine
    private(set) var item: NSStatusItem?
    private var panel: MenuPanel?
    private var offerPanel: MenuPanel?
    /// The train's Wi-Fi comes and goes with the signal, but asking once is enough.
    private var asked: (offer: Offer, at: Date)?
    private var panelClosedAt = Date.distantPast
    private var outsideClicks: Any?
    private var windows: [Page: NSWindow] = [:]
    /// Set in rehearsals, which have no menu bar item and must stay out of sight.
    var rehearsedAnchor: NSRect?

    init(engine: Engine = Engine()) { self.engine = engine }

    // MARK: App

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApplication.shared.mainMenu = menu()
        engine.start()
        engine.updates.start()
        addItem()
        // Only when somebody opened the app, not when it starts along with the Mac.
        if !engine.isSetUp, NSApplication.shared.isActive { open(.setup) }
    }

    func addItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.sendAction(on: [.leftMouseDown, .rightMouseDown])
        item.button?.imagePosition = .imageLeading
        self.item = item
        Task {
            for await label in Observations({ [engine] in MenuBarLabel(engine) }) { show(label) }
        }
        Task {
            for await offer in Observations({ [engine] in engine.offer }) { show(offer) }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { open(engine.isSetUp ? .map : .setup) }
        return false
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // The new version takes over in a moment and finds everything as after a crash. Putting the
        // network settings back now could cut off the connection.
        if engine.updates.isInstalling { return .terminateNow }
        // Whichever is first. Nothing may keep the app from quitting, and the next start makes up
        // for what's missing.
        Task {
            await engine.restore()
            sender.reply(toApplicationShouldTerminate: true)
        }
        Task {
            try? await Task.sleep(for: .seconds(4))
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    private func show(_ label: MenuBarLabel) {
        guard let button = item?.button else { return }
        button.image = MenuIcon.image(label.kind, bars: label.bars, isDown: label.isDown)
        button.title = label.text.isEmpty ? "" : " " + label.text
        button.setAccessibilityLabel(label.spoken)
    }

    // MARK: Panel

    @objc func toggle() {
        // The same click has just closed it by taking the focus away.
        guard panel == nil else { return closePanel() }
        if Date.now.timeIntervalSince(panelClosedAt) > 0.25 { openPanel() }
    }

    /// Something made of glass, right below the menu bar item.
    private func hang(_ content: some View) -> MenuPanel? {
        guard let anchor = item?.button?.window?.frame ?? rehearsedAnchor, let screen = item?.button?.window?.screen ?? .main else { return nil }
        let panel = MenuPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.setUp()
        let area = screen.visibleFrame, margin = Panel.margin, width = Panel.width + margin.leading + margin.trailing
        let left = min(max(anchor.minX - 8, area.minX + 8), area.maxX - Panel.width - 8) - margin.leading, top = anchor.minY
        let placed = content
            .environment(panel.presence)
            // Once everything has its place, or the pieces would fly in from the corner.
            .onAppear { DispatchQueue.main.async { panel.presence.isShown = true } }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { [weak panel] height in
                // The top stays under the menu bar when the panel grows.
                panel?.setFrame(NSRect(x: left, y: top - height, width: width, height: height), display: true)
            }
            .frame(maxHeight: .infinity, alignment: .top)
            .ignoresSafeArea()
        let host = PanelContent(rootView: placed)
        host.sizingOptions = []
        panel.contentView = host
        panel.setFrame(NSRect(x: left, y: top - 400, width: width, height: 400), display: false)
        return panel
    }

    /// Asks without taking the keyboard away from whatever somebody is typing in.
    func show(_ offer: Offer?) {
        offerPanel?.leave()
        offerPanel = nil
        // The panel shows it as well.
        guard let offer, panel == nil, asked?.offer != offer || Date.now.timeIntervalSince(asked?.at ?? .distantPast) > 1800,
              let panel = hang(OfferPane(engine: engine, offer: offer).unfolds().frame(width: Panel.width).padding(Panel.margin)) else { return }
        offerPanel = panel
        asked = (offer, .now)
        #if DEBUG
        if rehearsedAnchor != nil { return Preview.hide(panel) }
        #endif
        panel.orderFrontRegardless()
        Task { [weak self, weak panel] in
            try? await Task.sleep(for: .seconds(60))
            if let panel, self?.offerPanel === panel { self?.show(nil) }
        }
    }

    private func openPanel() {
        show(nil)
        let content = Panel(engine: engine, open: { [weak self] in self?.open($0) }, close: { [weak self] in self?.closePanel() })
        guard let panel = hang(content) else { return }
        panel.onCancel = { [weak self] in self?.closePanel() }
        panel.delegate = self
        self.panel = panel
        show(panel)
        // The button takes its highlight back when the click ends.
        DispatchQueue.main.async { [weak self] in if self?.panel != nil { self?.item?.button?.highlight(true) } }
        guard rehearsedAnchor == nil else { return }
        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.closePanel() }
        }
    }

    func closePanel() {
        guard let panel else { return }
        self.panel = nil
        panelClosedAt = .now
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
        item?.button?.highlight(false)
        panel.delegate = nil
        panel.leave()
    }

    func windowDidResignKey(_ notification: Notification) {
        if rehearsedAnchor == nil, notification.object as? NSPanel === panel { closePanel() }
    }

    // MARK: Windows

    func open(_ page: Page) {
        closePanel()
        if page == .login, engine.loginPage == nil { return }
        let window = windows[page] ?? NSWindow()
        if windows[page] == nil {
            Self.fill(window, page, engine)
            window.center()
            if page == .map { window.setFrameAutosaveName("Map") }
            window.delegate = self
            windows[page] = window
        }
        if rehearsedAnchor == nil { NSApplication.shared.activate() }
        show(window)
    }

    private func show(_ window: NSWindow) {
        #if DEBUG
        if rehearsedAnchor != nil { return Preview.hide(window) }
        #endif
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        // A closed map shouldn't keep reading the journeys.
        guard let (page, window) = windows.first(where: { $0.value === notification.object as? NSWindow }) else { return }
        windows[page] = nil
        DispatchQueue.main.async { window.contentView = nil }
    }

    static func fill(_ window: NSWindow, _ page: Page, _ engine: Engine, whenLoggedIn: (() -> Void)? = nil) {
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]
        window.styleMask = [.titled, .closable]
        switch page {
        case .map:
            window.title = "Railroam Map"
            window.styleMask.formUnion([.miniaturizable, .resizable, .fullSizeContentView])
            window.hideTitleBar()
            window.contentView = NSHostingView(rootView: JourneyMap(engine: engine))
            window.contentMinSize = NSSize(width: 760, height: 480)
            window.setContentSize(NSSize(width: 1040, height: 700))
        case .setup:
            window.title = "Set Up Railroam"
            window.styleMask.insert(.fullSizeContentView)
            window.hideTitleBar()
            let content = NSHostingController(rootView: SetupView(engine: engine) { [weak window] in window?.close() })
            content.safeAreaRegions = []
            window.contentViewController = content
        case .login:
            window.title = "Log In to Wi-Fi"
            if let (client, url) = engine.loginPage {
                window.contentView = NSHostingView(rootView: LoginView(client: client, url: url, done: whenLoggedIn ?? { [weak window] in
                    engine.loggedIn()
                    window?.close()
                }))
            }
            window.setContentSize(NSSize(width: 480, height: 680))
        }
    }

    // MARK: Menu

    /// Never visible for a menu bar app, but it's what makes ⌘W, ⌘C and ⌘Q work in the windows.
    private func menu() -> NSMenu {
        let bar = NSMenu()
        func add(_ title: String, _ entries: [NSMenuItem]) {
            let item = NSMenuItem(), menu = NSMenu(title: title)
            menu.items = entries
            item.submenu = menu
            bar.addItem(item)
        }
        let setup = NSMenuItem(title: "Setup…", action: #selector(openSetup), keyEquivalent: ",")
        setup.target = self
        let update = NSMenuItem(title: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        update.target = self
        add("Railroam", [update, setup, NSMenuItem(title: "Quit Railroam", action: #selector(NSApplication.terminate), keyEquivalent: "q")])
        add("Edit", [NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c"),
                     NSMenuItem(title: "Select All", action: #selector(NSText.selectAll), keyEquivalent: "a")])
        add("Window", [NSMenuItem(title: "Close", action: #selector(NSWindow.performClose), keyEquivalent: "w"),
                       NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize), keyEquivalent: "m")])
        return bar
    }

    @objc private func openSetup() { open(.setup) }
    @objc private func checkForUpdates() { engine.updates.check() }
}

/// The first click counts, also when the panel isn't in front.
final class PanelContent<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Takes clicks and keys without bringing the whole app to the front.
final class MenuPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    var onCancel: () -> Void = {}
    override func cancelOperation(_ sender: Any?) { onCancel() }
    let presence = Presence()

    /// Clicks already go to whatever is below while the pieces disappear.
    func leave() {
        ignoresMouseEvents = true
        presence.isShown = false
        Task {
            try? await Task.sleep(for: .seconds(Presence.farewell))
            orderOut(nil)
            contentView = nil
        }
    }

    func setUp() {
        // It would be a shadow of the whole window. Each piece of glass has its own.
        hasShadow = false
        // Said explicitly, clicks between the pieces don't fall through to the windows behind.
        ignoresMouseEvents = false
        isMovable = false
        isOpaque = false
        backgroundColor = .clear
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
    }
}

private extension NSWindow {
    func hideTitleBar() {
        titlebarAppearsTransparent = true
        titleVisibility = .hidden
    }
}

/// What the menu bar shows.
struct MenuBarLabel: Equatable, Sendable {
    var kind: LinkKind?
    var bars = 0
    var isDown = true
    var text = ""
    var spoken = ""

    @MainActor init(_ engine: Engine) {
        let link = engine.activeLink
        kind = link?.kind
        bars = link?.health.bars ?? 0
        isDown = link == nil || link?.health.state == .down
        if let drop = engine.forecast?.nextDrop {
            if drop.startsIn == 0 || engine.isOffline, let end = drop.endsIn { text = "back in \(short(end))" } else if drop.startsIn <= 300 {
                text = "drops in \(short(drop.startsIn))"
            }
        }
        let quality = isDown ? "no internet" : link?.health.state == .unknown ? "checking" : "\(bars) of 4 bars"
        spoken = [link?.title ?? "Railroam", quality, text].filter { !$0.isEmpty }.joined(separator: ", ")
    }
}
