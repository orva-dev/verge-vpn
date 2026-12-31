import SwiftUI
import AppKit
import Combine

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate, NSMenuDelegate {
    weak var engine: KestrelEngine?
    var onTerminate: (() -> Void)?

    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var appearanceObservation: NSKeyValueObservation?
    private var cancellables = Set<AnyCancellable>()
    private var signalSources: [DispatchSourceSignal] = []
    private var isQuitting = false
    private var lastStatusIconKey: String = ""

    func attach(engine: KestrelEngine) {
        guard self.engine == nil else { return }
        self.engine = engine
        self.onTerminate = { [weak engine] in
            engine?.cleanupOnExit()
        }
        setupSignalHandlers()
        setupStatusBarItem(engine: engine)

        engine.$state
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshStatusIcon() }
            .store(in: &cancellables)

        engine.$theme
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshStatusIcon() }
            .store(in: &cancellables)

        engine.$language
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.refreshStatusIcon() }
            .store(in: &cancellables)
    }

    private func setupSignalHandlers() {
        for sig in [SIGINT, SIGTERM] {
            signal(sig, SIG_IGN)
            let src = DispatchSource.makeSignalSource(signal: sig, queue: .main)
            src.setEventHandler { [weak self] in
                self?.quitApp()
            }
            src.resume()
            signalSources.append(src)
        }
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
        window.backgroundColor = VergePalette.canvasNS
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

    // MARK: - Native macOS Top Menu Bar Status Item + Liquid Glass Popover
    private func setupStatusBarItem(engine: KestrelEngine) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let button = item.button {
            button.target = self
            button.action = #selector(handleStatusButtonClick(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])

            // Re-render icon automatically when macOS Menu Bar flips between light/dark wallpaper!
            appearanceObservation = button.observe(\.effectiveAppearance, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in
                    self?.refreshStatusIcon()
                }
            }
        }
        self.statusItem = item

        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.appearance = NSAppearance(named: .darkAqua)
        let root = MenuBarPopoverView(
            onOpenMainWindow: { [weak self] in
                self?.closePopover()
                self?.showMainWindow()
            },
            onOpenTab: { [weak self] tab in
                self?.closePopover()
                self?.engine?.requestedTab = tab
                self?.showMainWindow()
            },
            onQuit: { [weak self] in
                self?.closePopover()
                self?.quitApp()
            }
        )
        .environmentObject(engine)
        pop.contentViewController = NSHostingController(rootView: root)
        self.popover = pop

        refreshStatusIcon()
    }

    @objc private func handleStatusButtonClick(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        let isRightClick = (event?.type == .rightMouseUp) || (event?.modifierFlags.contains(.control) == true)
        if isRightClick {
            closePopover()
            showContextMenu(from: sender)
        } else {
            togglePopover(from: sender)
        }
    }

    private func togglePopover(from button: NSStatusBarButton) {
        guard let popover else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func closePopover() {
        popover?.performClose(nil)
    }

    private func showContextMenu(from button: NSStatusBarButton) {
        guard let engine else { return }
        let l = engine.l10n
        let menu = NSMenu()
        if engine.isActivated {
            let toggleTitle: String = {
                switch engine.state {
                case .disconnected: return l.btnConnect
                case .connecting:   return l.btnDisconnect
                case .connected:    return l.btnDisconnect
                }
            }()
            let toggleItem = NSMenuItem(title: toggleTitle, action: #selector(menuToggleConnection), keyEquivalent: "")
            toggleItem.target = self
            menu.addItem(toggleItem)
            menu.addItem(.separator())
        }
        let openItem = NSMenuItem(title: l.menuOpenWindow, action: #selector(menuOpenWindow), keyEquivalent: "")
        openItem.target = self
        menu.addItem(openItem)

        let quitItem = NSMenuItem(title: l.menuQuit, action: #selector(menuQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)

        statusItem?.menu = menu
        button.performClick(nil)
        statusItem?.menu = nil
    }

    private func refreshStatusIcon() {
        guard let button = statusItem?.button else { return }
        let state = engine?.state ?? .disconnected
        let theme = engine?.theme ?? .emerald
        let lang = engine?.language ?? .ru
        let isDarkBar = button.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let key = "\(state)-\(theme.rawValue)-\(lang.rawValue)-\(isDarkBar)"
        guard key != lastStatusIconKey else { return }
        lastStatusIconKey = key
        button.image = Self.makeMenuBarIcon(state: state, theme: theme, isDarkBar: isDarkBar)
        let l = L10n(lang: lang)
        button.toolTip = (state == .connected) ? "Verge · \(l.connected)" : "Verge"
    }

    private static func makeMenuBarIcon(state: TunnelState, theme: AppTheme, isDarkBar: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let connected = (state == .connected)
        let connecting = (state == .connecting)

        // When disconnected, pure macOS template image adapts automatically to any menu bar tint.
        // When connected/connecting, draw crisp foreground V using button.effectiveAppearance + theme status dot.
        let img = NSImage(size: size, flipped: false) { _ in
            let fgColor: NSColor = (connected || connecting)
                ? (isDarkBar ? NSColor.white : NSColor.black)
                : NSColor.labelColor

            // Dual-blade Verge "V" matching app icon geometry
            let leftBlade = NSBezierPath()
            leftBlade.move(to: NSPoint(x: 2.6, y: 14.8))
            leftBlade.line(to: NSPoint(x: 5.9, y: 14.8))
            leftBlade.line(to: NSPoint(x: 9.6, y: 4.4))
            leftBlade.line(to: NSPoint(x: 8.5, y: 2.8))
            leftBlade.line(to: NSPoint(x: 7.3, y: 3.4))
            leftBlade.close()

            let rightBlade = NSBezierPath()
            rightBlade.move(to: NSPoint(x: 11.6, y: 14.8))
            rightBlade.line(to: NSPoint(x: 14.9, y: 14.8))
            rightBlade.line(to: NSPoint(x: 10.2, y: 3.2))
            rightBlade.line(to: NSPoint(x: 8.6, y: 2.8))
            rightBlade.line(to: NSPoint(x: 8.0, y: 4.4))
            rightBlade.close()

            fgColor.withAlphaComponent(connected ? 0.62 : 0.52).setFill()
            rightBlade.fill()

            fgColor.setFill()
            leftBlade.fill()

            if connected || connecting {
                let dotColor: NSColor = connecting
                    ? NSColor(red: 0.96, green: 0.75, blue: 0.28, alpha: 1.0)
                    : theme.statusDotNS
                let dotRect = NSRect(x: 12.2, y: 1.6, width: 5.2, height: 5.2)
                dotColor.setFill()
                NSBezierPath(ovalIn: dotRect).fill()
            }
            return true
        }
        img.isTemplate = !(connected || connecting)
        return img
    }

    @objc private func menuToggleConnection() {
        engine?.toggleConnection()
    }

    @objc private func menuOpenWindow() {
        showMainWindow()
    }

    @objc private func menuQuit() {
        quitApp()
    }

    func quitApp() {
        isQuitting = true
        NSApp.terminate(nil) // applicationWillTerminate owns cleanup.
    }

    func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.canBecomeKey }) ?? NSApp.windows.first {
            window.makeKeyAndOrderFront(nil)
        }
    }
}

/// Native macOS Top Application Menu Bar (Verge · Connection · Go · View)
struct VergeMenuCommands: Commands {
    @ObservedObject var engine: KestrelEngine
    let appDelegate: AppDelegate

    var body: some Commands {
        let l = engine.l10n

        CommandGroup(replacing: .appSettings) {
            Button(l.tabSettings) {
                if engine.isActivated {
                    engine.requestedTab = .settings
                }
                appDelegate.showMainWindow()
            }
            .keyboardShortcut(",", modifiers: .command)
        }

        CommandMenu(l.menuConnection) {
            Button(engine.state == .disconnected ? l.btnConnect : l.btnDisconnect) {
                engine.toggleConnection()
            }
            .keyboardShortcut("k", modifiers: .command)
            .disabled(!engine.isActivated)

            Button(l.refreshPing) {
                engine.measureRealPings()
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(!engine.isActivated || engine.isRefreshingPings)

            Button(l.speedTitle) {
                engine.requestedTab = .speed
                appDelegate.showMainWindow()
                if !engine.speedPhase.isRunning {
                    engine.startSpeedTest()
                }
            }
            .keyboardShortcut("t", modifiers: [.command, .shift])
            .disabled(!engine.isActivated)

            Divider()

            Toggle(l.smartModeTitle, isOn: $engine.smartRouting)
                .disabled(!engine.isActivated)
            Toggle(l.whitelistTitle, isOn: $engine.whitelistBypass)
                .disabled(!engine.isActivated)
            Toggle(l.tunModeTitle, isOn: $engine.tunMode)
                .disabled(!engine.isActivated)
            Toggle(l.adBlockTitle, isOn: $engine.adBlock)
                .disabled(!engine.isActivated)
            Toggle(l.cleanDnsTitle, isOn: $engine.cleanDns)
                .disabled(!engine.isActivated)
            Toggle(l.autoConnTitle, isOn: $engine.autoConnect)
                .disabled(!engine.isActivated)

            Divider()

            Button(l.proxyTitle) {
                engine.requestedTab = .features
                appDelegate.showMainWindow()
                engine.showProxySheet = true
            }
            .keyboardShortcut("p", modifiers: [.command, .shift])
            .disabled(!engine.isActivated)
        }

        CommandMenu(l.menuNavigate) {
            Button(l.tabHome) {
                engine.requestedTab = .home
                appDelegate.showMainWindow()
            }
            .keyboardShortcut("1", modifiers: .command)
            .disabled(!engine.isActivated)

            Button(l.tabLocations) {
                engine.requestedTab = .locations
                appDelegate.showMainWindow()
            }
            .keyboardShortcut("2", modifiers: .command)
            .disabled(!engine.isActivated)

            Button(l.tabSpeed) {
                engine.requestedTab = .speed
                appDelegate.showMainWindow()
            }
            .keyboardShortcut("3", modifiers: .command)
            .disabled(!engine.isActivated)

            Button(l.tabFeatures) {
                engine.requestedTab = .features
                appDelegate.showMainWindow()
            }
            .keyboardShortcut("4", modifiers: .command)
            .disabled(!engine.isActivated)

            Button(l.tabSettings) {
                engine.requestedTab = .settings
                appDelegate.showMainWindow()
            }
            .keyboardShortcut("5", modifiers: .command)
            .disabled(!engine.isActivated)
        }

        CommandMenu(l.menuAppearance) {
            Picker(l.themeLabel, selection: $engine.theme) {
                ForEach(AppTheme.allCases) { th in
                    Text(th.name(engine.language)).tag(th)
                }
            }
            Picker(l.languageLabel, selection: $engine.language) {
                ForEach(AppLanguage.allCases) { lang in
                    Text(lang.displayName).tag(lang)
                }
            }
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
                .onOpenURL { url in
                    guard url.scheme?.lowercased() == "verge" else { return }
                    appDelegate.showMainWindow()
                    let prompt = NSAlert()
                    prompt.messageText = engine.language == .ru ? "Импортировать ключ Verge?" : "Import Verge key?"
                    prompt.addButton(withTitle: "OK")
                    prompt.addButton(withTitle: engine.language == .ru ? "Отмена" : "Cancel")
                    if prompt.runModal() == .alertFirstButtonReturn {
                        _ = engine.activate(key: url.absoluteString)
                    }
                }
                .onAppear {
                    appDelegate.attach(engine: engine)
                }
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .commands {
            VergeMenuCommands(engine: engine, appDelegate: appDelegate)
        }
    }
}
