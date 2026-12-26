import SwiftUI
import AppKit
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    weak var engine: KestrelEngine?
    var onTerminate: (() -> Void)?

    private var statusItem: NSStatusItem?
    private var cancellables = Set<AnyCancellable>()
    private var isQuitting = false

    func attach(engine: KestrelEngine) {
        guard self.engine == nil else { return }
        self.engine = engine
        self.onTerminate = { [weak engine] in
            engine?.cleanupOnExit()
        }
        setupStatusBarItem()

        engine.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshStatusIcon() }
            .store(in: &cancellables)

        engine.$theme
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshStatusIcon() }
            .store(in: &cancellables)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        DispatchQueue.main.async { [weak self] in
            self?.configureMainWindow()
            NSApp.activate(ignoringOtherApps: true)
        }
    }

    private func configureMainWindow() {
        guard let window = NSApp.windows.first(where: { $0.canBecomeKey }) ?? NSApp.windows.first else { return }
        window.delegate = self
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.styleMask.insert(.fullSizeContentView)
        window.styleMask.remove(.resizable)
        window.isMovableByWindowBackground = true
        window.backgroundColor = NSColor(red: 0.014, green: 0.018, blue: 0.016, alpha: 1.0)
        window.standardWindowButton(.zoomButton)?.isHidden = true
        window.center()
    }

    // Hide to Menu Bar when closing window while connected (keep VPN running!)
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        if isQuitting { return true }
        if let engine, engine.state != .disconnected {
            sender.orderOut(nil)
            return false
        }
        return true
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showMainWindow()
        }
        return true
    }

    func applicationWillTerminate(_ notification: Notification) {
        isQuitting = true
        onTerminate?()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        guard let engine else { return true }
        return engine.state == .disconnected
    }

    // MARK: - Native macOS Menu Bar Icon (NSStatusItem)
    private func setupStatusBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        self.statusItem = item
        refreshStatusIcon()
    }

    private func refreshStatusIcon() {
        guard let button = statusItem?.button else { return }
        let state = engine?.state ?? .disconnected
        let theme = engine?.theme ?? .emerald
        button.image = Self.makeMenuBarIcon(state: state, theme: theme)
        button.toolTip = (state == .connected) ? "Verge · Защита активна" : "Verge"
    }

    private static func makeMenuBarIcon(state: TunnelState, theme: AppTheme) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let connected = (state == .connected)
        let connecting = (state == .connecting)

        // When disconnected, pure macOS monochrome template image (auto-adapts Light/Dark menu bar).
        // When connected/connecting, draw crisp foreground V + glowing status dot!
        let img = NSImage(size: size, flipped: false) { rect in
            let isDarkBar = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let fgColor: NSColor = (connected || connecting)
                ? (isDarkBar ? NSColor.white : NSColor.black)
                : NSColor.labelColor

            // Dual-blade Verge "V" matching app icon geometry
            let leftBlade = NSBezierPath()
            leftBlade.move(to: NSPoint(x: 2.8, y: 14.8))
            leftBlade.line(to: NSPoint(x: 6.0, y: 14.8))
            leftBlade.line(to: NSPoint(x: 9.7, y: 4.5))
            leftBlade.line(to: NSPoint(x: 8.6, y: 2.8))
            leftBlade.line(to: NSPoint(x: 7.4, y: 3.4))
            leftBlade.close()

            let rightBlade = NSBezierPath()
            rightBlade.move(to: NSPoint(x: 11.7, y: 14.8))
            rightBlade.line(to: NSPoint(x: 14.9, y: 14.8))
            rightBlade.line(to: NSPoint(x: 10.3, y: 3.2))
            rightBlade.line(to: NSPoint(x: 8.7, y: 2.8))
            rightBlade.line(to: NSPoint(x: 8.1, y: 4.4))
            rightBlade.close()

            fgColor.withAlphaComponent(connected ? 0.65 : 0.55).setFill()
            rightBlade.fill()

            fgColor.setFill()
            leftBlade.fill()

            if connected || connecting {
                let dotColor: NSColor = {
                    if connecting {
                        return NSColor(red: 0.98, green: 0.78, blue: 0.30, alpha: 1.0)
                    }
                    switch theme {
                    case .emerald: return NSColor(red: 0.30, green: 0.88, blue: 0.54, alpha: 1.0)
                    case .cobalt:  return NSColor(red: 0.30, green: 0.76, blue: 1.00, alpha: 1.0)
                    case .amber:   return NSColor(red: 0.98, green: 0.74, blue: 0.26, alpha: 1.0)
                    }
                }()
                let dotRect = NSRect(x: 12.2, y: 1.6, width: 5.0, height: 5.0)
                dotColor.setFill()
                NSBezierPath(ovalIn: dotRect).fill()
            }
            return true
        }
        img.isTemplate = !(connected || connecting)
        return img
    }

    // Rebuild dropdown menu dynamically right before opening
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let engine else { return }
        let ru = (engine.language == .ru)

        // 1. Live Status header
        let statusText: String = {
            switch engine.state {
            case .disconnected:
                return ru ? "○ Не подключён" : "○ Disconnected"
            case .connecting:
                return ru ? "◐ Подключение…" : "◐ Connecting…"
            case .connected:
                let node = engine.selectedNode
                let loc = "\(node.country(engine.language)), \(node.city(engine.language))"
                let modeTag = engine.tunActive ? "TUN" : (ru ? "Прокси" : "Proxy")
                return ru ? "● \(loc) · \(node.pingMs) мс (\(modeTag))" : "● \(loc) · \(node.pingMs) ms (\(modeTag))"
            }
        }()
        let statusItemRow = NSMenuItem(title: statusText, action: nil, keyEquivalent: "")
        statusItemRow.isEnabled = false
        menu.addItem(statusItemRow)

        if engine.state == .connected {
            let statsLine = ru
                ? "   ↓ \(engine.downloadVal) \(engine.downloadUnit) · ↑ \(engine.uploadVal) \(engine.uploadUnit) · Реклама: \(engine.blockedAdsCount)"
                : "   ↓ \(engine.downloadVal) \(engine.downloadUnit) · ↑ \(engine.uploadVal) \(engine.uploadUnit) · Ads: \(engine.blockedAdsCount)"
            let statsRow = NSMenuItem(title: statsLine, action: nil, keyEquivalent: "")
            statsRow.isEnabled = false
            menu.addItem(statsRow)
        }

        if engine.customProxyEnabled && engine.hasValidCustomProxy {
            let pText = ru
                ? "   Свой прокси: \(engine.customProxyHost)"
                : "   Custom Proxy: \(engine.customProxyHost)"
            let pRow = NSMenuItem(title: pText, action: nil, keyEquivalent: "")
            pRow.isEnabled = false
            menu.addItem(pRow)
        }

        menu.addItem(.separator())

        // 2. Connect / Disconnect (only if activated)
        if engine.isActivated {
            let toggleTitle: String = {
                switch engine.state {
                case .disconnected: return ru ? "Подключить" : "Connect"
                case .connecting:   return ru ? "Отменить подключение" : "Cancel Connection"
                case .connected:    return ru ? "Отключить" : "Disconnect"
                }
            }()
            let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(menuToggleConnection), keyEquivalent: "")
            toggleItem.target = self
            menu.addItem(toggleItem)
        }

        // 3. Open Verge window
        let openItem = NSMenuItem(title: ru ? "Открыть Verge" : "Open Verge", action: #selector(menuOpenWindow), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        // 4. Speed Test shortcut
        if engine.isActivated {
            let speedItem = NSMenuItem(title: ru ? "Тест скорости" : "Speed Test", action: #selector(menuOpenSpeedTest), keyEquivalent: "")
            speedItem.target = self
            menu.addItem(speedItem)
        }

        menu.addItem(.separator())

        // 5. Quit cleanly
        let quitItem = NSMenuItem(title: ru ? "Выйти из Verge" : "Quit Verge", action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    @objc private func menuToggleConnection() {
        engine?.toggleConnection()
    }

    @objc private func menuOpenWindow() {
        showMainWindow()
    }

    @objc private func menuOpenSpeedTest() {
        engine?.requestedTab = .speed
        showMainWindow()
    }

    @objc private func menuQuit() {
        isQuitting = true
        engine?.cleanupOnExit()
        NSApp.terminate(nil)
    }

    private func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.canBecomeKey }) ?? NSApp.windows.first {
            window.makeKeyAndOrderFront(nil)
        }
    }
}

@main
struct VergeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var engine = KestrelEngine()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(engine)
                .frame(width: 840, height: 630)
                .preferredColorScheme(.dark)
                .onAppear {
                    appDelegate.attach(engine: engine)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
    }
}
