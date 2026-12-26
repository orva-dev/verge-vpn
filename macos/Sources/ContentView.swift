import SwiftUI
import AppKit

enum AppTab: Int, CaseIterable {
    case home      = 0
    case locations = 1 // Second tab, as requested
    case speed     = 2
    case features  = 3
    case settings  = 4

    func title(_ l: L10n) -> String {
        switch self {
        case .home:      return l.tabHome
        case .locations: return l.tabLocations
        case .speed:     return l.tabSpeed
        case .features:  return l.tabFeatures
        case .settings:  return l.tabSettings
        }
    }

    var icon: String {
        switch self {
        case .home:      return "house"
        case .locations: return "globe.europe.africa"
        case .speed:     return "gauge.with.dots.needle.67percent"
        case .features:  return "sparkles"
        case .settings:  return "slider.horizontal.3"
        }
    }

    var activeIcon: String {
        switch self {
        case .home:      return "house.fill"
        case .locations: return "globe.europe.africa.fill"
        case .speed:     return "gauge.with.dots.needle.67percent"
        case .features:  return "sparkles"
        case .settings:  return "slider.horizontal.3"
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var engine: KestrelEngine
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var activeTab: AppTab = .home
    @State private var keyInput: String = ""
    @State private var keyError: Bool = false
    @State private var shakeOffset: CGFloat = 0
    @State private var confettiStart: Date = Date()

    @State private var buttonHovered: Bool = false
    @State private var serverHovered: Bool = false
    @State private var hoveredTab: AppTab? = nil
    @State private var hoveredNodeId: UUID? = nil
    @State private var shimmerTrigger: Int = 0
    @State private var onboardingEntered: Bool = false
    @State private var keyCopied: Bool = false
    @State private var keyRevealed: Bool = false
    @State private var showLaunchSplash: Bool = true

    // Custom SOCKS5 Proxy editor draft state
    @State private var draftQuickPaste: String = ""
    @State private var draftHost: String = ""
    @State private var draftPort: String = ""
    @State private var draftUser: String = ""
    @State private var draftPass: String = ""
    @State private var draftMode: CustomProxyMode = .all
    @State private var draftShowPass: Bool = false
    @State private var draftError: String? = nil

    @Namespace private var dockNS

    private let winW: CGFloat = 840
    private let winH: CGFloat = 630

    var body: some View {
        ZStack {
            // Pure obsidian background (no blurry green blob behind button!)
            Color(red: 0.014, green: 0.018, blue: 0.016)
                .ignoresSafeArea()

            // Static memory-cached Earth layer — NEVER flickers, NEVER blurs, 120fps smooth
            staticEarthBackdrop

            // Smooth dark scrim when viewing secondary tabs or onboarding (cheap opacity, zero GPU blur lag!)
            Color(red: 0.014, green: 0.018, blue: 0.016)
                .opacity(scrimOpacity)
                .animation(.easeOut(duration: 0.25), value: activeTab)
                .animation(.easeOut(duration: 0.25), value: engine.isActivated)
                .allowsHitTesting(false)

            // Isolated 60fps Earth arc: Origin (~250km region) -> Destination country
            if engine.isActivated && activeTab == .home {
                EarthRouteArcView(
                    originPoint: engine.originRegion.mapPoint(for: engine.activeGlobeProjection),
                    destPoint: engine.selectedNode.mapPoint(for: engine.activeGlobeProjection),
                    originLabel: "\(engine.l10n.originPrefix) · \(engine.originRegion.title(engine.language))",
                    destLabel: engine.selectedNode.country(engine.language),
                    state: engine.state,
                    theme: engine.theme,
                    reduceMotion: reduceMotion
                )
                .frame(width: winW, height: winH)
                .transition(.opacity)
            }

            // Route between Onboarding / Celebration / Main App
            if !engine.isActivated {
                if engine.showCelebration {
                    celebrationView
                        .transition(.opacity.combined(with: .scale(scale: 0.96)))
                } else {
                    onboardingView
                        .transition(.opacity)
                }
            } else {
                mainAppScaffold
                    .transition(.opacity)
            }

            if engine.showProxySheet {
                customProxyOverlay
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    .zIndex(50)
            }

            // Quiet auto-dismissing status toast (top-center)
            if let toast = engine.toast {
                VStack {
                    toastBanner(toast)
                        .padding(.top, 16)
                    Spacer()
                }
                .transition(.opacity.combined(with: .offset(y: -10)))
                .zIndex(80)
                .allowsHitTesting(false)
            }

            // Short ~0.8s launch reveal animation (glass V + glint + theme glow -> fades into app)
            if showLaunchSplash {
                VergeLaunchSplashOverlay(theme: engine.theme, reduceMotion: reduceMotion) {
                    showLaunchSplash = false
                }
                .zIndex(100)
            }

            // Hidden keyboard shortcuts: Cmd+1..5 tabs, Cmd+K connect/disconnect, Esc close modal
            Group {
                Button("") { if engine.isActivated { withAnimation(.spring(duration: 0.28, bounce: 0)) { activeTab = .home } } }
                    .keyboardShortcut("1", modifiers: .command)
                Button("") { if engine.isActivated { withAnimation(.spring(duration: 0.28, bounce: 0)) { activeTab = .locations } } }
                    .keyboardShortcut("2", modifiers: .command)
                Button("") { if engine.isActivated { withAnimation(.spring(duration: 0.28, bounce: 0)) { activeTab = .speed } } }
                    .keyboardShortcut("3", modifiers: .command)
                Button("") { if engine.isActivated { withAnimation(.spring(duration: 0.28, bounce: 0)) { activeTab = .features } } }
                    .keyboardShortcut("4", modifiers: .command)
                Button("") { if engine.isActivated { withAnimation(.spring(duration: 0.28, bounce: 0)) { activeTab = .settings } } }
                    .keyboardShortcut("5", modifiers: .command)
                Button("") { if engine.isActivated { engine.toggleConnection() } }
                    .keyboardShortcut("k", modifiers: .command)
                Button("") {
                    if engine.showProxySheet {
                        withAnimation(.easeOut(duration: 0.18)) { engine.showProxySheet = false }
                    }
                }
                .keyboardShortcut(.escape, modifiers: [])
            }
            .frame(width: 0, height: 0)
            .opacity(0)
            .allowsHitTesting(false)
        }
        .frame(width: winW, height: winH)
        .animation(.spring(duration: 0.35, bounce: 0), value: engine.isActivated)
        .animation(.spring(duration: 0.35, bounce: 0), value: engine.showCelebration)
        .animation(.spring(duration: 0.28, bounce: 0), value: engine.showProxySheet)
        .animation(.spring(duration: 0.26, bounce: 0), value: engine.toast)
        .onChange(of: engine.showCelebration) { _, showing in
            if showing { confettiStart = Date() }
        }
        .onChange(of: engine.requestedTab) { _, tab in
            if let tab {
                withAnimation(.spring(duration: 0.28, bounce: 0)) {
                    activeTab = tab
                }
                engine.requestedTab = nil
            }
        }
    }

    private func toastBanner(_ toast: StatusToast) -> some View {
        let accent: Color = {
            switch toast.kind {
            case .success: return engine.theme.accentLight
            case .warning: return Color(red: 0.98, green: 0.78, blue: 0.32)
            case .info:    return Color.white.opacity(0.85)
            }
        }()
        let icon: String = {
            switch toast.kind {
            case .success: return "checkmark.circle.fill"
            case .warning: return "exclamationmark.triangle.fill"
            case .info:    return "info.circle.fill"
            }
        }()
        return HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(accent)
            Text(toast.message)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(.white.opacity(0.94))
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            Capsule()
                .fill(Color(red: 0.06, green: 0.08, blue: 0.07).opacity(0.95))
                .overlay(Capsule().strokeBorder(accent.opacity(0.36), lineWidth: 1))
        )
        .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
    }

    private var scrimOpacity: Double {
        if !engine.isActivated { return 0.56 }
        return activeTab == .home ? 0.0 : 0.78
    }

    // MARK: - Zero-Lag Cached Earth Backdrop (Atlantic / Eurasia seamless crossfade)
    private var staticEarthBackdrop: some View {
        let isEurasia = (engine.activeGlobeProjection == .eurasia)
        return ZStack(alignment: .bottom) {
            if let atlanticImg = EarthAssetCache.wideEarth {
                Image(nsImage: atlanticImg)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: winW, height: winH)
                    .offset(y: 44)
                    .opacity(isEurasia ? 0.0 : 1.0)
            }

            if let asiaImg = EarthAssetCache.asiaEarth {
                Image(nsImage: asiaImg)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: winW, height: winH)
                    .offset(y: 44)
                    .opacity(isEurasia ? 1.0 : 0.0)
            }

            // Subtle top feather so the y:+44 offset blends seamlessly into obsidian space
            LinearGradient(
                colors: [
                    Color(red: 0.014, green: 0.018, blue: 0.016),
                    Color(red: 0.014, green: 0.018, blue: 0.016).opacity(0.65),
                    Color.clear
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 92)
            .frame(maxHeight: .infinity, alignment: .top)

            // Crisp bottom vignette so bottom pills float legibly
            LinearGradient(
                colors: [
                    Color.clear,
                    Color.clear,
                    Color(red: 0.014, green: 0.018, blue: 0.016).opacity(0.65),
                    Color(red: 0.014, green: 0.018, blue: 0.016)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 175)
        }
        .frame(width: winW, height: winH)
        .clipped()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: engine.activeGlobeProjection)
        .allowsHitTesting(false)
    }

    // MARK: - Screen 1: Onboarding ("Добро пожаловать, введите свой ключ")
    private var onboardingView: some View {
        let l = engine.l10n
        return ZStack {
            VStack(spacing: 18) {
                // Native Liquid Glass Verge app icon (matches active theme)
                Group {
                    if let iconImg = EarthAssetCache.icon(for: engine.theme) {
                        Image(nsImage: iconImg)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 92, height: 92)
                            .shadow(color: engine.theme.accentMain.opacity(0.34), radius: 18, y: 6)
                    } else {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 42, weight: .semibold))
                            .foregroundStyle(
                                LinearGradient(colors: [engine.theme.accentLight, engine.theme.accentMain], startPoint: .top, endPoint: .bottom)
                            )
                    }
                }
                .opacity(onboardingEntered || reduceMotion ? 1 : 0)
                .offset(y: onboardingEntered || reduceMotion ? 0 : 10)
                .animation(.spring(duration: 0.45, bounce: 0), value: onboardingEntered)

                VStack(spacing: 8) {
                    Text(l.welcomeTitle)
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundColor(.white)

                    Text(l.welcomeSubtitle)
                        .font(.system(size: 14))
                        .foregroundColor(.white.opacity(0.62))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                }
                .opacity(onboardingEntered || reduceMotion ? 1 : 0)
                .offset(y: onboardingEntered || reduceMotion ? 0 : 10)
                .animation(.spring(duration: 0.45, bounce: 0).delay(0.07), value: onboardingEntered)

                // Key input field
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "key.fill")
                            .font(.system(size: 14))
                            .foregroundColor(.white.opacity(0.45))

                        TextField(l.keyPlaceholder, text: $keyInput)
                            .textFieldStyle(.plain)
                            .font(.system(size: 14.5, weight: .medium, design: .monospaced))
                            .foregroundColor(.white)
                            .onSubmit { tryActivateKey() }
                    }
                    .padding(.horizontal, 16)
                    .frame(width: 390, height: 50)
                    .background(
                        RoundedRectangle(cornerRadius: 16)
                            .fill(Color.white.opacity(0.07))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16)
                                    .strokeBorder(
                                        keyError ? Color.red.opacity(0.75) : Color.white.opacity(0.14),
                                        lineWidth: 1.2
                                    )
                            )
                    )
                    .offset(x: shakeOffset)

                    if keyError {
                        Text(l.invalidKey)
                            .font(.system(size: 12))
                            .foregroundColor(Color(red: 1.0, green: 0.45, blue: 0.45))
                            .transition(.opacity)
                    }

                    // Activate button
                    Button {
                        tryActivateKey()
                    } label: {
                        Text(l.activateBtn)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 390, height: 48)
                            .background(
                                RoundedRectangle(cornerRadius: 16)
                                    .fill(
                                        LinearGradient(
                                            colors: [engine.theme.accentLight, engine.theme.accentDark],
                                            startPoint: .top, endPoint: .bottom
                                        )
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 16)
                                            .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                                    )
                            )
                    }
                    .buttonStyle(TactileScaleStyle())

                    // One-click demo key chip shown ONLY in Promo build (never in Live build!)
                    if engine.isPromoBuild {
                        Button {
                            withAnimation(.easeOut(duration: 0.15)) {
                                keyInput = KestrelEngine.promoDemoKey
                                keyError = false
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(l.fillTestKey)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundColor(.white.opacity(0.55))
                                Text(KestrelEngine.promoDemoKey)
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .foregroundColor(engine.theme.accentLight)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Capsule().fill(Color.white.opacity(0.05)))
                        }
                        .buttonStyle(TactileScaleStyle())
                        .padding(.top, 4)
                    }
                }
                .padding(.top, 6)
                .opacity(onboardingEntered || reduceMotion ? 1 : 0)
                .offset(y: onboardingEntered || reduceMotion ? 0 : 10)
                .animation(.spring(duration: 0.45, bounce: 0).delay(0.14), value: onboardingEntered)
            }
            .padding(34)
            .background(
                RoundedRectangle(cornerRadius: 28)
                    .fill(Color(red: 0.05, green: 0.07, blue: 0.06).opacity(0.86))
                    .overlay(
                        RoundedRectangle(cornerRadius: 28)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.16), Color.white.opacity(0.04)],
                                    startPoint: .top, endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                    )
            )
            .shadow(color: .black.opacity(0.55), radius: 28, y: 12)
            .onAppear {
                if !onboardingEntered { onboardingEntered = true }
            }
        }
        .frame(width: winW, height: winH)
        .overlay(alignment: .topTrailing) {
            languageTogglePill
                .padding(.top, 22)
                .padding(.trailing, 28)
        }
    }

    private func tryActivateKey() {
        if engine.activate(key: keyInput) {
            keyError = false
            confettiStart = Date()
        } else {
            withAnimation(.easeOut(duration: 0.15)) { keyError = true }
            withAnimation(.spring(duration: 0.08, bounce: 0.5)) { shakeOffset = -10 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                withAnimation(.spring(duration: 0.08, bounce: 0.5)) { shakeOffset = 10 }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                withAnimation(.spring(duration: 0.12, bounce: 0)) { shakeOffset = 0 }
            }
        }
    }

    // MARK: - Celebration Screen with 60fps Confetti & Animated Glass Checkmark
    private var celebrationView: some View {
        let l = engine.l10n
        return ZStack {
            ConfettiBurstView(accent: engine.theme.accentMain, startDate: confettiStart, reduceMotion: reduceMotion)

            VStack(spacing: 18) {
                AnimatedCheckmarkSeal(theme: engine.theme, reduceMotion: reduceMotion)

                Text(l.congratsTitle)
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                    .foregroundColor(.white)

                Text(l.congratsSub)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundColor(.white.opacity(0.76))

                Button {
                    engine.finishCelebration()
                } label: {
                    Text(l.openAppBtn)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(width: 240, height: 48)
                        .background(
                            Capsule()
                                .fill(LinearGradient(colors: [engine.theme.accentLight, engine.theme.accentDark], startPoint: .top, endPoint: .bottom))
                        )
                }
                .buttonStyle(TactileScaleStyle())
                .padding(.top, 10)
            }
            .padding(40)
            .background(
                RoundedRectangle(cornerRadius: 28)
                    .fill(Color(red: 0.05, green: 0.07, blue: 0.06).opacity(0.88))
                    .overlay(RoundedRectangle(cornerRadius: 28).strokeBorder(engine.theme.accentLight.opacity(0.30), lineWidth: 1))
            )
            .shadow(color: .black.opacity(0.6), radius: 30, y: 14)
        }
    }

    // MARK: - Main App Scaffold (4:3)
    private var mainAppScaffold: some View {
        VStack(spacing: 0) {
            // Content stage with smooth subtle vertical spring transition
            ZStack {
                switch activeTab {
                case .home:
                    homeStage
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .offset(y: reduceMotion ? 0 : 6)),
                            removal: .opacity
                        ))
                case .locations:
                    locationsStage
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .offset(y: reduceMotion ? 0 : 6)),
                            removal: .opacity
                        ))
                case .speed:
                    speedStage
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .offset(y: reduceMotion ? 0 : 6)),
                            removal: .opacity
                        ))
                case .features:
                    featuresStage
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .offset(y: reduceMotion ? 0 : 6)),
                            removal: .opacity
                        ))
                case .settings:
                    settingsStage
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .offset(y: reduceMotion ? 0 : 6)),
                            removal: .opacity
                        ))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.spring(duration: 0.28, bounce: 0), value: activeTab)

            // Balanced bottom bar: [Location Pill (330)] — [CENTER SHIELD (58)] — [Nav Dock (330)]
            bottomBalancedBar
                .padding(.horizontal, 28)
                .padding(.bottom, 22)
        }
    }

    // MARK: - Tab 1: Home (Clean Status without redundant caption, Clean Button)
    private var homeStage: some View {
        let l = engine.l10n
        return VStack(spacing: 0) {
            VStack(spacing: 5) {
                HStack(spacing: 6) {
                    LiveStatusDot(
                        color: statusDotColor,
                        pulsing: engine.state != .disconnected,
                        reduceMotion: reduceMotion
                    )
                    Text(statusTitle)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.96))
                        .contentTransition(.opacity)
                }

                HStack(spacing: 6) {
                    if engine.state == .connected {
                        Button {
                            withAnimation(.spring(duration: 0.28, bounce: 0)) { activeTab = .features }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: engine.tunActive ? "macbook.and.iphone" : "network")
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundColor(engine.theme.accentLight)
                                Text(engine.tunActive ? l.badgeTun : l.badgeProxyOnly)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(.white.opacity(0.84))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(Color.white.opacity(0.07))
                                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))
                            )
                        }
                        .buttonStyle(TactileScaleStyle())
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    }

                    if engine.whitelistBypass {
                        Button {
                            withAnimation(.spring(duration: 0.28, bounce: 0)) { activeTab = .features }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundColor(engine.theme.accentLight)
                                Text(l.whitelistBadge)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(.white.opacity(0.88))
                                if engine.state == .connected && !engine.activeTunnelSni.isEmpty {
                                    Text(engine.activeTunnelSni)
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .foregroundColor(engine.theme.accentLight)
                                        .padding(.horizontal, 5.5)
                                        .padding(.vertical, 1.5)
                                        .background(Capsule().fill(engine.theme.accentMain.opacity(0.20)))
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(engine.theme.accentDark.opacity(0.30))
                                    .overlay(Capsule().strokeBorder(engine.theme.accentLight.opacity(0.42), lineWidth: 0.8))
                            )
                        }
                        .buttonStyle(TactileScaleStyle())
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    }

                    if engine.customProxyEnabled && engine.hasValidCustomProxy {
                        Button {
                            openProxyEditor()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "network.badge.shield.half.filled")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundColor(engine.theme.accentLight)
                                Text("\(l.proxyBadge) · \(engine.customProxyHost)")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(.white.opacity(0.86))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(engine.theme.accentDark.opacity(0.32))
                                    .overlay(Capsule().strokeBorder(engine.theme.accentLight.opacity(0.40), lineWidth: 0.8))
                            )
                        }
                        .buttonStyle(TactileScaleStyle())
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    }
                }
                .padding(.top, 3)
            }
            .padding(.top, 26)

            // Timer (rolls in smoothly when connected)
            if engine.state == .connected {
                Text(engine.formattedTimer)
                    .font(.system(size: 38, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .tracking(1.2)
                    .foregroundColor(.white)
                    .contentTransition(.numericText())
                    .padding(.top, 10)
                    .transition(.opacity.combined(with: .offset(y: -6)))
            }

            // Upload | Download — NO charts when disconnected; clean sparklines appear ONLY when connected!
            speedTelemetryRow
                .padding(.top, engine.state == .connected ? 12 : 24)
                .padding(.bottom, engine.state == .connected ? 24 : 34)

            // Clean Connect button + crisp glass housing (NO blurry green cloud behind it!)
            cleanActionButton

            Spacer()
        }
    }

    private var statusDotColor: Color {
        switch engine.state {
        case .disconnected: return Color.white.opacity(0.32)
        case .connecting:   return Color(red: 0.98, green: 0.78, blue: 0.30)
        case .connected:    return engine.theme.accentLight
        }
    }

    private var statusTitle: String {
        let l = engine.l10n
        switch engine.state {
        case .disconnected: return l.notConnected
        case .connecting:   return l.connecting
        case .connected:    return l.connected
        }
    }

    private var speedTelemetryRow: some View {
        let l = engine.l10n
        return HStack(spacing: 0) {
            metricUnit(
                arrow: "arrow.up",
                title: l.upload,
                value: engine.uploadVal,
                unit: engine.uploadUnit,
                series: engine.upHistory,
                tint: engine.theme.accentLight
            )

            Rectangle()
                .fill(Color.white.opacity(0.14))
                .frame(width: 1, height: 30)
                .padding(.horizontal, 36)

            metricUnit(
                arrow: "arrow.down",
                title: l.download,
                value: engine.downloadVal,
                unit: engine.downloadUnit,
                series: engine.downHistory,
                tint: engine.theme.accentMain
            )
        }
    }

    private func metricUnit(arrow: String, title: String, value: Int, unit: String,
                            series: [Double], tint: Color) -> some View {
        HStack(alignment: .center, spacing: 11) {
            Image(systemName: arrow)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(.white.opacity(0.68))

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundColor(.white.opacity(0.45))

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(value)")
                        .font(.system(size: 22, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(.white)
                        .contentTransition(.numericText())
                    Text(unit)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(.white.opacity(0.55))
                }
            }

            // Sparkline appears ONLY when connected — completely absent when disconnected!
            if engine.state == .connected {
                MiniSparkline(values: series, tint: tint)
                    .frame(width: 54, height: 22)
                    .padding(.leading, 4)
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }
        }
    }

    private var cleanActionButton: some View {
        let l = engine.l10n
        let label: String = {
            switch engine.state {
            case .disconnected: return l.btnConnect
            case .connecting:   return l.btnConnecting
            case .connected:    return l.btnDisconnect
            }
        }()

        return Button {
            engine.toggleConnection()
        } label: {
            ZStack {
                // Crisp outer concentric glass bezel (inner 56 + pad 11 => outer 78)
                Capsule()
                    .fill(
                        engine.state == .connected
                        ? engine.theme.accentDark.opacity(buttonHovered ? 0.22 : 0.16)
                        : Color.white.opacity(buttonHovered ? 0.08 : 0.05)
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        engine.state == .connected
                                            ? engine.theme.accentLight.opacity(buttonHovered ? 0.45 : 0.30)
                                            : Color.white.opacity(buttonHovered ? 0.26 : 0.14),
                                        Color.white.opacity(0.04)
                                    ],
                                    startPoint: .top, endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                    )
                    .frame(width: 214, height: 78)

                // Connecting crisp orbital ring
                if engine.state == .connecting {
                    TimelineView(.animation(paused: reduceMotion)) { tl in
                        let deg = (tl.date.timeIntervalSinceReferenceDate * 240).truncatingRemainder(dividingBy: 360)
                        Capsule()
                            .stroke(
                                AngularGradient(
                                    colors: [.clear, .clear, engine.theme.accentLight, .white],
                                    center: .center,
                                    angle: .degrees(deg)
                                ),
                                lineWidth: 2
                            )
                            .frame(width: 213, height: 77)
                    }
                }

                // Inner solid gradient capsule with layered depth & one-shot specular sweep
                ZStack {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [engine.theme.accentLight, engine.theme.accentDark],
                                startPoint: .top, endPoint: .bottom
                            )
                        )
                    SpecularSweepOverlay(trigger: shimmerTrigger, reduceMotion: reduceMotion)
                    Capsule()
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.48), Color.white.opacity(0.06)],
                                startPoint: .top, endPoint: .bottom
                            ),
                            lineWidth: 1
                        )
                }
                .frame(width: 192, height: 56)
                .shadow(color: engine.theme.accentMain.opacity(buttonHovered ? 0.36 : 0.20), radius: buttonHovered ? 18 : 12, y: 6)
                .shadow(color: Color.black.opacity(0.36), radius: 8, y: 4)

                HStack(spacing: 8) {
                    // Contextual icon crossfade (scale 0.25->1, opacity 0->1, blur 4->0)
                    ZStack {
                        Image(systemName: "power")
                            .font(.system(size: 14, weight: .bold))
                            .scaleEffect(engine.state == .disconnected ? 1.0 : 0.25)
                            .opacity(engine.state == .disconnected ? 1.0 : 0.0)
                            .blur(radius: engine.state == .disconnected ? 0 : 4)

                        Image(systemName: "bolt.fill")
                            .font(.system(size: 13.5, weight: .bold))
                            .scaleEffect(engine.state == .connecting ? 1.0 : 0.25)
                            .opacity(engine.state == .connecting ? 1.0 : 0.0)
                            .blur(radius: engine.state == .connecting ? 0 : 4)

                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 14.5, weight: .semibold))
                            .scaleEffect(engine.state == .connected ? 1.0 : 0.25)
                            .opacity(engine.state == .connected ? 1.0 : 0.0)
                            .blur(radius: engine.state == .connected ? 0 : 4)
                    }
                    .frame(width: 16, height: 16)
                    .animation(.spring(duration: 0.30, bounce: 0), value: engine.state)

                    Text(label)
                        .font(.system(size: 15.5, weight: .semibold))
                        .contentTransition(.opacity)
                }
                .foregroundColor(.white)
            }
        }
        .buttonStyle(TactileScaleStyle())
        .onHover { h in
            withAnimation(.easeOut(duration: 0.16)) { buttonHovered = h }
            if h { shimmerTrigger += 1 }
        }
        .onChange(of: engine.state) { _, st in
            if st == .connected { shimmerTrigger += 1 }
        }
    }

    // MARK: - Bottom Symmetrical Bar: [Location 330pt] — [SHIELD 58pt] — [Nav Dock 330pt]
    private var bottomBalancedBar: some View {
        HStack(alignment: .center, spacing: 0) {
            locationPill
                .frame(width: 334, height: 58)

            Spacer()

            CenterShieldMedallion(
                state: engine.state,
                theme: engine.theme,
                reduceMotion: reduceMotion,
                action: { engine.toggleConnection() }
            )

            Spacer()

            navDockPill
                .frame(width: 334, height: 58)
        }
    }

    private var locationPill: some View {
        let node = engine.selectedNode
        return Button {
            withAnimation(.spring(duration: 0.28, bounce: 0)) {
                activeTab = (activeTab == .locations) ? .home : .locations
            }
        } label: {
            HStack(spacing: 11) {
                CircularFlagView(code: node.code, size: 36)

                VStack(alignment: .leading, spacing: 2) {
                    Text(node.country(engine.language))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text(node.city(engine.language))
                        .font(.system(size: 11.5))
                        .foregroundColor(.white.opacity(0.52))
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                HStack(spacing: 7) {
                    SignalBarsView(bars: node.bars, accent: engine.theme.accentLight)
                    Text("\(node.pingMs)ms")
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundColor(.white.opacity(0.86))
                        .contentTransition(.numericText())
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(.white.opacity(serverHovered ? 0.85 : 0.42))
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                Capsule()
                    .fill(Color(red: 0.08, green: 0.10, blue: 0.09).opacity(serverHovered ? 0.96 : 0.90))
                    .overlay(
                        Capsule().strokeBorder(Color.white.opacity(serverHovered ? 0.18 : 0.10), lineWidth: 1)
                    )
            )
            .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
        }
        .buttonStyle(TactileScaleStyle())
        .onHover { h in withAnimation(.easeOut(duration: 0.12)) { serverHovered = h } }
    }

    private var navDockPill: some View {
        let l = engine.l10n
        return HStack(spacing: 2) {
            ForEach(AppTab.allCases, id: \.self) { tab in
                let isActive = (activeTab == tab)
                let isHover  = (hoveredTab == tab)
                Button {
                    withAnimation(.spring(duration: 0.28, bounce: 0)) {
                        activeTab = tab
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isActive ? tab.activeIcon : tab.icon)
                            .font(.system(size: 14, weight: isActive ? .semibold : .regular))
                        if isActive {
                            Text(tab.title(l))
                                .font(.system(size: 12.5, weight: .semibold))
                                .lineLimit(1)
                        }
                    }
                    .foregroundColor(isActive ? Color(red: 0.05, green: 0.07, blue: 0.06) : .white.opacity(isHover ? 0.92 : 0.56))
                    .frame(minWidth: isActive ? 98 : 42, minHeight: 44)
                    .padding(.horizontal, isActive ? 12 : 4)
                    .background {
                        if isActive {
                            Capsule()
                                .fill(Color.white)
                                .matchedGeometryEffect(id: "dockPill", in: dockNS)
                        } else if isHover {
                            Capsule()
                                .fill(Color.white.opacity(0.08))
                        }
                    }
                }
                .buttonStyle(TactileScaleStyle())
                .onHover { h in
                    withAnimation(.easeOut(duration: 0.12)) {
                        hoveredTab = h ? tab : (hoveredTab == tab ? nil : hoveredTab)
                    }
                }
            }
        }
        .padding(.horizontal, 7)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            Capsule()
                .fill(Color(red: 0.08, green: 0.10, blue: 0.09).opacity(0.90))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
        )
        .shadow(color: .black.opacity(0.45), radius: 14, y: 6)
    }

    // MARK: - Tab 2: Locations (Instrumental Hero Card for single US node, 2-col Grid for Promo)
    private var locationsStage: some View {
        let l = engine.l10n
        return VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(l.locationsTitle)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundColor(.white)
                    Text("\(l.locationsSub) · \(l.originPrefix): \(engine.originRegion.title(engine.language))")
                        .font(.system(size: 12.5))
                        .foregroundColor(.white.opacity(0.55))
                }
                Spacer()
                Button {
                    engine.measureRealPings()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11.5, weight: .semibold))
                            .rotationEffect(.degrees(engine.isRefreshingPings ? 360 : 0))
                            .animation(
                                engine.isRefreshingPings
                                    ? .linear(duration: 0.75).repeatForever(autoreverses: false)
                                    : .easeOut(duration: 0.2),
                                value: engine.isRefreshingPings
                            )
                        Text(l.refreshPing)
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundColor(.white.opacity(0.84))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(0.07))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
                    )
                }
                .buttonStyle(TactileScaleStyle())
                .disabled(engine.isRefreshingPings)
                .accessibilityLabel(l.refreshPing)
            }
            .padding(.top, 36)

            if engine.nodes.count == 1, let node = engine.nodes.first {
                singleNodeHeroStage(node: node)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)], spacing: 14) {
                    ForEach(Array(engine.nodes.enumerated()), id: \.element.id) { idx, node in
                        let selected = (idx == engine.selectedNodeIndex)
                        let hovered  = (hoveredNodeId == node.id)
                        Button {
                            engine.selectNode(index: idx)
                            withAnimation(.spring(duration: 0.28, bounce: 0)) {
                                activeTab = .home
                            }
                        } label: {
                            HStack(spacing: 12) {
                                CircularFlagView(code: node.code, size: 38)
                                VStack(alignment: .leading, spacing: 2.5) {
                                    Text(node.country(engine.language))
                                        .font(.system(size: 14.5, weight: .semibold))
                                        .foregroundColor(.white)
                                    Text(node.city(engine.language))
                                        .font(.system(size: 12))
                                        .foregroundColor(.white.opacity(0.55))
                                }
                                Spacer()
                                SignalBarsView(bars: node.bars, accent: engine.theme.accentLight)
                                Text("\(node.pingMs) \(l.speedUnitMs)")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .monospacedDigit()
                                    .foregroundColor(.white.opacity(0.86))
                                    .contentTransition(.numericText())
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(engine.theme.accentLight)
                                    .scaleEffect(selected ? 1.0 : 0.25)
                                    .opacity(selected ? 1.0 : 0.0)
                                    .blur(radius: selected ? 0 : 4)
                                    .animation(.spring(duration: 0.28, bounce: 0), value: selected)
                            }
                            .padding(14)
                            .background(
                                RoundedRectangle(cornerRadius: 18)
                                    .fill(selected
                                        ? engine.theme.accentDark.opacity(0.38)
                                        : Color.white.opacity(hovered ? 0.08 : 0.045))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 18)
                                            .strokeBorder(
                                                selected ? engine.theme.accentLight.opacity(0.65)
                                                         : Color.white.opacity(hovered ? 0.16 : 0.08),
                                                lineWidth: 1
                                            )
                                    )
                            )
                        }
                        .buttonStyle(TactileScaleStyle())
                        .onHover { h in
                            withAnimation(.easeOut(duration: 0.12)) {
                                hoveredNodeId = h ? node.id : (hoveredNodeId == node.id ? nil : hoveredNodeId)
                            }
                        }
                    }
                }
            }
            Spacer()
        }
        .padding(.horizontal, 32)
    }

    private func singleNodeHeroStage(node: ServerNode) -> some View {
        let l = engine.l10n
        let samples = engine.pingHistory.isEmpty ? [node.pingMs] : engine.pingHistory
        let minP = samples.min() ?? node.pingMs
        let avgP = samples.reduce(0, +) / max(1, samples.count)

        return VStack(spacing: 14) {
            // Hero server card: Flag + City + Live Ping + Ping Stability Chart
            VStack(spacing: 16) {
                HStack(spacing: 14) {
                    CircularFlagView(code: node.code, size: 46)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text("\(node.country(engine.language)), \(node.city(engine.language))")
                                .font(.system(size: 17, weight: .bold))
                                .foregroundColor(.white)
                            Text(l.heroActiveNode)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(engine.theme.accentLight)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(engine.theme.accentMain.opacity(0.18)))
                        }
                        Text("\(l.heroEncryptedCh) · TLS 1.3")
                            .font(.system(size: 12))
                            .foregroundColor(.white.opacity(0.55))
                    }
                    Spacer()
                    HStack(spacing: 10) {
                        SignalBarsView(bars: node.bars, accent: engine.theme.accentLight)
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text("\(node.pingMs)")
                                .font(.system(size: 26, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(.white)
                                .contentTransition(.numericText())
                            Text(l.speedUnitMs)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.white.opacity(0.55))
                        }
                    }
                }

                // Instrumental Ping History Chart + Min / Avg / Now row
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(l.heroPingHistory)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.white.opacity(0.55))
                        Spacer()
                        HStack(spacing: 16) {
                            pingStatBadge(label: l.heroPingMin, value: "\(minP) \(l.speedUnitMs)")
                            pingStatBadge(label: l.heroPingAvg, value: "\(avgP) \(l.speedUnitMs)")
                            pingStatBadge(label: l.heroPingNow, value: "\(node.pingMs) \(l.speedUnitMs)", highlighted: true)
                        }
                    }
                    PingHistoryChart(samples: samples, tint: engine.theme.accentLight)
                        .frame(height: 88)
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color.white.opacity(0.035))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
                )
            }
            .padding(20)
            .background(cardBackground)

            // Active Route Pipeline Card
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(l.heroRouteTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.60))
                    Spacer()
                    Button {
                        openProxyEditor()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "network.badge.shield.half.filled")
                                .font(.system(size: 11, weight: .semibold))
                            Text(engine.customProxyEnabled && engine.hasValidCustomProxy ? l.proxyConfigure : l.proxyTitle)
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundColor(engine.theme.accentLight)
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 10) {
                    routeStepPill(icon: "location.fill", title: engine.originRegion.title(engine.language), sub: l.originPrefix, active: true)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white.opacity(0.32))
                    routeStepPill(icon: "lock.shield.fill", title: node.city(engine.language), sub: node.country(engine.language), active: engine.state == .connected)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white.opacity(0.32))
                    if engine.whitelistBypass {
                        Button {
                            withAnimation(.spring(duration: 0.28, bounce: 0)) { activeTab = .features }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                                    .font(.system(size: 10.5, weight: .semibold))
                                    .foregroundColor(engine.theme.accentLight)
                                Text(l.whitelistBadge)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundColor(.white.opacity(0.88))
                                if engine.state == .connected && !engine.activeTunnelSni.isEmpty {
                                    Text(engine.activeTunnelSni)
                                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                                        .foregroundColor(engine.theme.accentLight)
                                        .padding(.horizontal, 5.5)
                                        .padding(.vertical, 1.5)
                                        .background(Capsule().fill(engine.theme.accentMain.opacity(0.20)))
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(engine.theme.accentDark.opacity(0.30))
                                    .overlay(Capsule().strokeBorder(engine.theme.accentLight.opacity(0.42), lineWidth: 0.8))
                            )
                        }
                        .buttonStyle(TactileScaleStyle())
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                    }

                    if engine.customProxyEnabled && engine.hasValidCustomProxy {
                        routeStepPill(icon: "network.badge.shield.half.filled",
                                      title: engine.customProxyHost,
                                      sub: engine.customProxyMode == .all ? l.proxyModeAll : l.proxyModeAi,
                                      active: true)
                    } else {
                        routeStepPill(icon: "globe",
                                      title: engine.smartRouting ? l.heroDirectRu : l.heroEncryptedCh,
                                      sub: engine.smartRouting ? "Smart Split" : "Direct US",
                                      active: engine.smartRouting)
                    }
                }
            }
            .padding(18)
            .background(cardBackground)
        }
    }

    private func pingStatBadge(label: String, value: String, highlighted: Bool = false) -> some View {
        HStack(spacing: 5) {
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.45))
            Text(value)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundColor(highlighted ? engine.theme.accentLight : .white.opacity(0.82))
        }
    }

    private func routeStepPill(icon: String, title: String, sub: String, active: Bool) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundColor(active ? engine.theme.accentLight : .white.opacity(0.55))
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(active ? engine.theme.accentMain.opacity(0.16) : Color.white.opacity(0.06))
                )
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text(sub)
                    .font(.system(size: 10.5))
                    .foregroundColor(.white.opacity(0.48))
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color.white.opacity(0.045))
                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        )
    }

    // MARK: - Tab 3: Built-in Apple-Style Speed Test (Ping, Download, Upload)
    private var speedStage: some View {
        let l = engine.l10n
        let viaVerge = engine.speedPhase == .idle ? (engine.state == .connected) : engine.speedWasViaVerge
        let routeText: String = {
            if viaVerge {
                let loc = engine.speedTestedLocation.isEmpty
                    ? "\(engine.selectedNode.country(engine.language)), \(engine.selectedNode.city(engine.language))"
                    : engine.speedTestedLocation
                return "\(l.speedViaVerge) · \(loc)"
            }
            return l.speedDirect
        }()

        let phaseCaption: String = {
            switch engine.speedPhase {
            case .idle:     return l.speedReady
            case .ping:     return l.speedPhasePing
            case .download: return l.speedPhaseDown
            case .upload:   return l.speedPhaseUp
            case .done:     return l.speedPhaseDone
            }
        }()

        let btnTitle: String = {
            if engine.speedPhase.isRunning { return l.speedStopBtn }
            if engine.speedPhase == .done  { return l.speedRetryBtn }
            return l.speedStartBtn
        }()

        return VStack(alignment: .leading, spacing: 16) {
            // Header row with clean connection route pill
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(l.speedTitle)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundColor(.white)
                    Text(l.speedHintIdle)
                        .font(.system(size: 12.5))
                        .foregroundColor(.white.opacity(0.52))
                }
                Spacer()
                HStack(spacing: 6) {
                    LiveStatusDot(
                        color: viaVerge ? engine.theme.accentLight : Color.white.opacity(0.38),
                        pulsing: viaVerge || engine.speedPhase.isRunning,
                        reduceMotion: reduceMotion
                    )
                    Text(routeText)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white.opacity(0.88))
                }
                .padding(.horizontal, 13)
                .padding(.vertical, 7)
                .background(
                    Capsule()
                        .fill(Color.white.opacity(0.07))
                        .overlay(
                            Capsule().strokeBorder(
                                viaVerge ? engine.theme.accentLight.opacity(0.38) : Color.white.opacity(0.10),
                                lineWidth: 1
                            )
                        )
                )
            }
            .padding(.top, 36)

            // Main two-column stage: Left radial gauge + CTA, Right 3 metric cards + verdict
            HStack(spacing: 18) {
                // Left card: 120fps Radial Speed Gauge + Action Pill
                VStack(spacing: 14) {
                    SpeedGaugeView(
                        mbps: engine.speedGaugeMbps,
                        phase: engine.speedPhase,
                        pingMs: engine.speedPingMs,
                        theme: engine.theme,
                        unitMbps: l.speedUnitMbps,
                        unitMs: l.speedUnitMs,
                        phaseCaption: phaseCaption,
                        reduceMotion: reduceMotion
                    )
                    .frame(width: 264, height: 244)

                    Button {
                        engine.toggleSpeedTest()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: engine.speedPhase.isRunning ? "stop.fill" : (engine.speedPhase == .done ? "arrow.clockwise" : "play.fill"))
                                .font(.system(size: 12, weight: .bold))
                                .offset(x: (!engine.speedPhase.isRunning && engine.speedPhase != .done) ? 1.0 : 0)
                            Text(btnTitle)
                                .font(.system(size: 14.5, weight: .semibold))
                                .contentTransition(.opacity)
                        }
                        .foregroundColor(.white)
                        .frame(width: 210, height: 46)
                        .background(
                            Capsule()
                                .fill(
                                    engine.speedPhase.isRunning
                                    ? LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.09)], startPoint: .top, endPoint: .bottom)
                                    : LinearGradient(colors: [engine.theme.accentLight, engine.theme.accentDark], startPoint: .top, endPoint: .bottom)
                                )
                                .overlay(
                                    Capsule().strokeBorder(Color.white.opacity(engine.speedPhase.isRunning ? 0.18 : 0.35), lineWidth: 1)
                                )
                        )
                        .shadow(color: engine.speedPhase.isRunning ? .clear : engine.theme.accentMain.opacity(0.28), radius: 12, y: 4)
                    }
                    .buttonStyle(TactileScaleStyle())
                }
                .padding(.vertical, 22)
                .padding(.horizontal, 24)
                .frame(width: 344, height: 378)
                .background(cardBackground)

                // Right column: Ping, Download, Upload cards + human-readable summary
                VStack(spacing: 12) {
                    speedMetricCard(
                        icon: "waveform.path.ecg",
                        title: l.speedPingLabel,
                        valueText: engine.speedPingMs.map { "\($0)" } ?? "—",
                        unit: engine.speedPingMs != nil ? l.speedUnitMs : "",
                        isActive: engine.speedPhase == .ping,
                        samples: [],
                        tint: engine.theme.accentLight
                    )

                    speedMetricCard(
                        icon: "arrow.down",
                        title: l.speedDownLabel,
                        valueText: formatMbpsValue(engine.speedDownMbps),
                        unit: engine.speedDownMbps != nil ? l.speedUnitMbps : "",
                        isActive: engine.speedPhase == .download,
                        samples: engine.speedDownSamples,
                        tint: engine.theme.accentMain
                    )

                    speedMetricCard(
                        icon: "arrow.up",
                        title: l.speedUpLabel,
                        valueText: formatMbpsValue(engine.speedUpMbps),
                        unit: engine.speedUpMbps != nil ? l.speedUnitMbps : "",
                        isActive: engine.speedPhase == .upload,
                        samples: engine.speedUpSamples,
                        tint: engine.theme.accentLight
                    )

                    // Bottom human-readable verdict pill
                    HStack(spacing: 10) {
                        Image(systemName: engine.speedPhase == .done ? "checkmark.circle.fill" : "sparkles")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(engine.speedPhase == .done ? engine.theme.accentLight : .white.opacity(0.42))
                        Text(speedVerdictText)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(.white.opacity(engine.speedPhase == .done ? 0.88 : 0.50))
                            .lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 15)
                    .frame(maxWidth: .infinity)
                    .frame(height: 54)
                    .background(
                        RoundedRectangle(cornerRadius: 16)
                            .fill(engine.speedPhase == .done ? engine.theme.accentDark.opacity(0.24) : Color.white.opacity(0.04))
                            .overlay(
                                RoundedRectangle(cornerRadius: 16)
                                    .strokeBorder(engine.speedPhase == .done ? engine.theme.accentLight.opacity(0.32) : Color.white.opacity(0.07), lineWidth: 1)
                            )
                    )
                }
                .frame(maxWidth: .infinity)
            }

            Spacer()
        }
        .padding(.horizontal, 32)
    }

    private func formatMbpsValue(_ v: Double?) -> String {
        guard let v = v else { return "—" }
        if v >= 100 { return String(format: "%.0f", v) }
        return String(format: "%.1f", v)
    }

    private var speedVerdictText: String {
        let l = engine.l10n
        guard engine.speedPhase == .done, let down = engine.speedDownMbps else {
            return engine.speedPhase.isRunning
                ? (engine.language == .ru ? "Идёт живой замер канала…" : "Measuring live connection…")
                : l.speedHintIdle
        }
        if down >= 40 { return l.speedVerdictFast }
        if down >= 15 { return l.speedVerdictGood }
        return l.speedVerdictBasic
    }

    private func speedMetricCard(icon: String, title: String, valueText: String, unit: String,
                                 isActive: Bool, samples: [Double], tint: Color) -> some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(isActive ? engine.theme.accentMain.opacity(0.24) : Color.white.opacity(0.06))
                    .frame(width: 42, height: 42)
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(isActive ? engine.theme.accentLight : .white.opacity(0.75))
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white.opacity(0.55))

                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(valueText)
                        .font(.system(size: 24, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(.white)
                        .contentTransition(.numericText())
                    if !unit.isEmpty {
                        Text(unit)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white.opacity(0.55))
                    }
                }
            }

            Spacer(minLength: 8)

            if samples.count > 1 {
                MiniSparkline(values: samples, tint: tint)
                    .frame(width: 94, height: 30)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .frame(height: 96)
        .background(
            RoundedRectangle(cornerRadius: 18)
                .fill(isActive ? engine.theme.accentDark.opacity(0.28) : Color(red: 0.06, green: 0.08, blue: 0.07).opacity(0.86))
                .overlay(
                    RoundedRectangle(cornerRadius: 18)
                        .strokeBorder(
                            isActive ? engine.theme.accentLight.opacity(0.62) : Color.white.opacity(0.09),
                            lineWidth: isActive ? 1.3 : 1.0
                        )
                )
        )
        .animation(.easeOut(duration: 0.2), value: isActive)
    }

    // MARK: - Tab 4: 100% Real Engine-Wired VPN Features (Zero Fake Toggles)
    private var featuresStage: some View {
        let l = engine.l10n
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(l.featuresTitle)
                        .font(.system(size: 22, weight: .bold))
                        .foregroundColor(.white)
                    Text(l.featuresSub)
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.55))
                }
                Spacer()
                if engine.state == .connected {
                    HStack(spacing: 12) {
                        liveMiniStat(label: l.liveStatsAds, value: "\(engine.blockedAdsCount)", tint: engine.theme.accentLight)
                        liveMiniStat(label: l.liveStatsVpn, value: "\(engine.vpnConnsCount)", tint: .white.opacity(0.85))
                        liveMiniStat(label: l.liveStatsDirect, value: "\(engine.directConnsCount)", tint: .white.opacity(0.62))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(0.055))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.09), lineWidth: 1))
                    )
                    .transition(.opacity)
                }
            }
            .padding(.top, 26)

            // Featured Smart Split Card (Russian everyday services direct)
            HStack(spacing: 12) {
                featureIcon("wand.and.stars")
                VStack(alignment: .leading, spacing: 2) {
                    Text(l.smartModeTitle)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(.white)
                    Text(l.smartModeDesc)
                        .font(.system(size: 11.5))
                        .foregroundColor(.white.opacity(0.55))
                }
                Spacer(minLength: 8)
                Toggle("", isOn: $engine.smartRouting)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(engine.theme.accentMain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(cardBackground)

            // Compact Whitelist Bypass Card (SNI fragmentation + Russian whitelist SNI cascade for cellular hotspot)
            HStack(spacing: 12) {
                featureIcon("antenna.radiowaves.left.and.right")
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        Text(l.whitelistTitle)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(.white)
                        if engine.whitelistBypass && engine.state == .connected && !engine.activeTunnelSni.isEmpty {
                            Text(engine.activeTunnelSni)
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundColor(engine.theme.accentLight)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(engine.theme.accentMain.opacity(0.20)))
                        }
                    }
                    Text(l.whitelistDesc)
                        .font(.system(size: 11.5))
                        .foregroundColor(engine.whitelistBypass ? engine.theme.accentLight.opacity(0.88) : .white.opacity(0.55))
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: $engine.whitelistBypass)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(engine.theme.accentMain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 22)
                    .fill(engine.whitelistBypass
                          ? engine.theme.accentDark.opacity(0.24)
                          : Color(red: 0.058, green: 0.078, blue: 0.068).opacity(0.88))
                    .overlay(
                        RoundedRectangle(cornerRadius: 22)
                            .strokeBorder(
                                engine.whitelistBypass
                                ? engine.theme.accentLight.opacity(0.45)
                                : Color.white.opacity(0.09),
                                lineWidth: 1
                            )
                    )
            )

            // Featured Custom Residential SOCKS5 Proxy over VPN Card
            HStack(spacing: 12) {
                featureIcon("network.badge.shield.half.filled")
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        Text(l.proxyTitle)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(.white)
                        Text("SOCKS5")
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundColor(engine.theme.accentLight)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(engine.theme.accentMain.opacity(0.18)))
                    }
                    Text(engine.customProxyShortSummary)
                        .font(.system(size: 11.5))
                        .foregroundColor(engine.customProxyEnabled && engine.hasValidCustomProxy ? engine.theme.accentLight.opacity(0.92) : .white.opacity(0.55))
                        .lineLimit(1)
                }
                Spacer(minLength: 8)

                Button {
                    openProxyEditor()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11, weight: .semibold))
                        Text(l.proxyConfigure)
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(0.10))
                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
                    )
                }
                .buttonStyle(TactileScaleStyle())

                Toggle("", isOn: Binding(
                    get: { engine.customProxyEnabled && engine.hasValidCustomProxy },
                    set: { on in
                        if on && !engine.hasValidCustomProxy {
                            openProxyEditor()
                        } else {
                            engine.customProxyEnabled = on
                        }
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .tint(engine.theme.accentMain)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 22)
                    .fill(engine.customProxyEnabled && engine.hasValidCustomProxy
                          ? engine.theme.accentDark.opacity(0.24)
                          : Color(red: 0.058, green: 0.078, blue: 0.068).opacity(0.88))
                    .overlay(
                        RoundedRectangle(cornerRadius: 22)
                            .strokeBorder(
                                engine.customProxyEnabled && engine.hasValidCustomProxy
                                ? engine.theme.accentLight.opacity(0.45)
                                : Color.white.opacity(0.09),
                                lineWidth: 1
                            )
                    )
            )

            // 2x2 Real Engine-Wired Controls (with live status tags)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                featureCard(
                    icon: "macbook.and.iphone",
                    title: l.tunModeTitle,
                    desc: l.tunModeDesc,
                    badge: engine.state == .connected ? (engine.tunActive ? l.tunActiveTag : l.tunStandbyTag) : nil,
                    isOn: $engine.tunMode
                )
                featureCard(
                    icon: "nosign",
                    title: l.adBlockTitle,
                    desc: l.adBlockDesc,
                    badge: (engine.state == .connected && engine.blockedAdsCount > 0) ? "\(engine.blockedAdsCount)" : nil,
                    isOn: $engine.adBlock
                )
                featureCard(
                    icon: "shield.lefthalf.filled",
                    title: l.cleanDnsTitle,
                    desc: l.cleanDnsDesc,
                    badge: nil,
                    isOn: $engine.cleanDns
                )
                featureCard(
                    icon: "bolt.circle.fill",
                    title: l.autoConnTitle,
                    desc: l.autoConnDesc,
                    badge: nil,
                    isOn: $engine.autoConnect
                )
            }

            Spacer()
        }
        .padding(.horizontal, 32)
    }

    private func liveMiniStat(label: String, value: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundColor(.white.opacity(0.46))
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundColor(tint)
                .contentTransition(.numericText())
        }
    }

    private func openProxyEditor() {
        draftHost = engine.customProxyHost
        draftPort = engine.customProxyPort
        draftUser = engine.customProxyUser
        draftPass = engine.customProxyPass
        draftMode = engine.customProxyMode
        draftQuickPaste = ""
        draftError = nil
        draftShowPass = false
        withAnimation(.spring(duration: 0.28, bounce: 0)) {
            engine.showProxySheet = true
        }
    }

    private func applyQuickPaste(_ text: String) {
        if let parsed = KestrelEngine.parseProxyString(text) {
            withAnimation(.easeOut(duration: 0.16)) {
                draftHost = parsed.host
                draftPort = parsed.port
                draftUser = parsed.user
                draftPass = parsed.pass
                draftError = nil
            }
        }
    }

    // MARK: - Glass Sheet Overlay: Configure Custom Residential SOCKS5 Proxy
    private var customProxyOverlay: some View {
        let l = engine.l10n
        return ZStack {
            Color.black.opacity(0.64)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(.easeOut(duration: 0.2)) { engine.showProxySheet = false }
                }

            VStack(alignment: .leading, spacing: 14) {
                // Header
                HStack(spacing: 12) {
                    featureIcon("network.badge.shield.half.filled")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l.proxyTitle)
                            .font(.system(size: 18, weight: .bold))
                            .foregroundColor(.white)
                        Text(l.proxySheetSub)
                            .font(.system(size: 11.5))
                            .foregroundColor(.white.opacity(0.55))
                    }
                    Spacer()
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { engine.showProxySheet = false }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .foregroundColor(.white.opacity(0.65))
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(TactileScaleStyle())
                }

                // Quick Paste row
                VStack(alignment: .leading, spacing: 6) {
                    Text(l.proxyQuickPaste)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.62))

                    HStack(spacing: 8) {
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 13))
                            .foregroundColor(engine.theme.accentLight.opacity(0.85))
                        TextField(l.proxyQuickHint, text: $draftQuickPaste)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5, design: .monospaced))
                            .foregroundColor(.white)
                            .onChange(of: draftQuickPaste) { _, val in
                                applyQuickPaste(val)
                            }
                        Button {
                            if let clip = NSPasteboard.general.string(forType: .string) {
                                draftQuickPaste = clip.trimmingCharacters(in: .whitespacesAndNewlines)
                                applyQuickPaste(draftQuickPaste)
                            }
                        } label: {
                            Text(l.proxyPasteBtn)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(.black)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 5)
                                .background(Capsule().fill(engine.theme.accentLight))
                        }
                        .buttonStyle(TactileScaleStyle())
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .fill(Color.white.opacity(0.06))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(engine.theme.accentLight.opacity(0.26), lineWidth: 1))
                    )
                }

                // Host + Port
                HStack(spacing: 10) {
                    proxyField(label: l.proxyHostLabel, placeholder: "203.0.113.42", text: $draftHost, mono: true)
                    proxyField(label: l.proxyPortLabel, placeholder: "50101", text: $draftPort, mono: true)
                        .frame(width: 130)
                }

                // Username + Password
                HStack(spacing: 10) {
                    proxyField(label: l.proxyUserLabel, placeholder: "username", text: $draftUser, mono: true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(l.proxyPassLabel)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(.white.opacity(0.55))
                        HStack(spacing: 6) {
                            Group {
                                if draftShowPass {
                                    TextField("••••••••", text: $draftPass)
                                } else {
                                    SecureField("••••••••", text: $draftPass)
                                }
                            }
                            .textFieldStyle(.plain)
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundColor(.white)

                            Button {
                                draftShowPass.toggle()
                            } label: {
                                Image(systemName: draftShowPass ? "eye.slash" : "eye")
                                    .font(.system(size: 12))
                                    .foregroundColor(.white.opacity(0.50))
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 38)
                        .background(
                            RoundedRectangle(cornerRadius: 12)
                                .fill(Color.white.opacity(0.06))
                                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.11), lineWidth: 1))
                        )
                    }
                }

                // Mode selector (All VPN traffic vs AI only)
                VStack(alignment: .leading, spacing: 6) {
                    Text(l.proxyModeLabel)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.62))

                    HStack(spacing: 10) {
                        proxyModeTile(mode: .all, icon: "globe", title: l.proxyModeAll, desc: l.proxyModeAllDesc)
                        proxyModeTile(mode: .ai,  icon: "sparkles", title: l.proxyModeAi, desc: l.proxyModeAiDesc)
                    }
                }

                // Test Proxy row + live status
                HStack(spacing: 10) {
                    Button {
                        engine.testCustomProxy(host: draftHost, port: draftPort, user: draftUser, pass: draftPass)
                    } label: {
                        HStack(spacing: 6) {
                            if engine.proxyCheckState == .testing {
                                ProgressView()
                                    .scaleEffect(0.6)
                                    .frame(width: 14, height: 14)
                            } else {
                                Image(systemName: "bolt.horizontal.circle.fill")
                                    .font(.system(size: 13))
                            }
                            Text(engine.proxyCheckState == .testing ? l.proxyTesting : l.proxyTestBtn)
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(
                            Capsule()
                                .fill(Color.white.opacity(0.10))
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
                        )
                    }
                    .buttonStyle(TactileScaleStyle())
                    .disabled(engine.proxyCheckState == .testing)

                    proxyTestResultPill
                    Spacer(minLength: 0)
                }

                if let err = draftError {
                    Text(err)
                        .font(.system(size: 11.5))
                        .foregroundColor(Color(red: 1.0, green: 0.45, blue: 0.45))
                }

                // Bottom action buttons
                HStack(spacing: 10) {
                    if engine.hasValidCustomProxy {
                        Button {
                            engine.clearCustomProxy()
                            draftHost = ""; draftPort = ""; draftUser = ""; draftPass = ""; draftQuickPaste = ""
                            withAnimation(.easeOut(duration: 0.18)) { engine.showProxySheet = false }
                        } label: {
                            Text(l.proxyClearBtn)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(Color(red: 1.0, green: 0.48, blue: 0.48))
                                .padding(.horizontal, 14)
                                .frame(height: 40)
                                .background(Capsule().fill(Color.red.opacity(0.12)))
                        }
                        .buttonStyle(TactileScaleStyle())
                    }

                    Spacer()

                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { engine.showProxySheet = false }
                    } label: {
                        Text(l.proxyCancelBtn)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(.white.opacity(0.72))
                            .padding(.horizontal, 18)
                            .frame(height: 40)
                            .background(Capsule().fill(Color.white.opacity(0.08)))
                    }
                    .buttonStyle(TactileScaleStyle())

                    Button {
                        let h = draftHost.trimmingCharacters(in: .whitespacesAndNewlines)
                        let p = Int(draftPort.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
                        guard !h.isEmpty && p >= 1 && p <= 65535 else {
                            draftError = l.proxyInvalidHint
                            return
                        }
                        draftError = nil
                        engine.saveCustomProxy(host: h, port: "\(p)", user: draftUser, pass: draftPass, mode: draftMode, enable: true)
                        withAnimation(.spring(duration: 0.24, bounce: 0)) { engine.showProxySheet = false }
                    } label: {
                        Text(l.proxySaveBtn)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(.white)
                            .padding(.horizontal, 22)
                            .frame(height: 40)
                            .background(
                                Capsule()
                                    .fill(LinearGradient(colors: [engine.theme.accentLight, engine.theme.accentDark], startPoint: .top, endPoint: .bottom))
                                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.32), lineWidth: 1))
                            )
                    }
                    .buttonStyle(TactileScaleStyle())
                }
                .padding(.top, 2)
            }
            .padding(24)
            .frame(width: 600)
            .background(
                RoundedRectangle(cornerRadius: 24)
                    .fill(Color(red: 0.055, green: 0.075, blue: 0.065).opacity(0.97))
                    .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(engine.theme.accentLight.opacity(0.24), lineWidth: 1))
            )
            .shadow(color: .black.opacity(0.68), radius: 34, y: 14)
        }
    }

    private func proxyField(label: String, placeholder: String, text: Binding<String>, mono: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(.white.opacity(0.55))
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(mono ? .system(size: 13, design: .monospaced) : .system(size: 13))
                .foregroundColor(.white)
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color.white.opacity(0.06))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.11), lineWidth: 1))
                )
        }
    }

    private func proxyModeTile(mode: CustomProxyMode, icon: String, title: String, desc: String) -> some View {
        let active = (draftMode == mode)
        return Button {
            withAnimation(.easeOut(duration: 0.16)) { draftMode = mode }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(active ? engine.theme.accentLight : .white.opacity(0.6))
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.white)
                }
                Text(desc)
                    .font(.system(size: 10.5))
                    .foregroundColor(.white.opacity(0.52))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(active ? engine.theme.accentDark.opacity(0.36) : Color.white.opacity(0.05))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(active ? engine.theme.accentLight.opacity(0.65) : Color.white.opacity(0.09), lineWidth: 1.1)
                    )
            )
        }
        .buttonStyle(TactileScaleStyle())
    }

    @ViewBuilder
    private var proxyTestResultPill: some View {
        switch engine.proxyCheckState {
        case .idle, .testing:
            EmptyView()
        case .success(let ip, let country, let city, let isp, let pingMs):
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 12))
                    .foregroundColor(engine.theme.accentLight)
                Text("\(country)\(city.isEmpty ? "" : ", \(city)") · \(isp) · \(ip) · \(pingMs)\(engine.l10n.speedUnitMs)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.88))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Capsule().fill(engine.theme.accentDark.opacity(0.30)))
        case .failed(let msg):
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5))
                    .foregroundColor(Color(red: 1.0, green: 0.48, blue: 0.45))
                Text(msg)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Color(red: 1.0, green: 0.56, blue: 0.54))
                    .lineLimit(1)
            }
        }
    }

    private func featureIcon(_ name: String) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10)
                .fill(engine.theme.accentMain.opacity(0.16))
                .frame(width: 34, height: 34)
            Image(systemName: name)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(engine.theme.accentLight)
        }
    }

    private func featureCard(icon: String, title: String, desc: String, badge: String?, isOn: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                featureIcon(icon)
                if let badge {
                    Text(badge)
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(engine.theme.accentLight)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(engine.theme.accentMain.opacity(0.16)))
                }
                Spacer()
                Toggle("", isOn: isOn)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .tint(engine.theme.accentMain)
            }
            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(.white)
            Text(desc)
                .font(.system(size: 11.5))
                .foregroundColor(.white.opacity(0.52))
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground)
    }

    // MARK: - Tab 5: Settings (Language, Themes, Access Key, Shortcuts - region auto-detected by IP in background)
    private var settingsStage: some View {
        let l = engine.l10n
        return VStack(alignment: .leading, spacing: 14) {
            Text(l.settingsTitle)
                .font(.system(size: 22, weight: .bold))
                .foregroundColor(.white)
                .padding(.top, 36)

            HStack(alignment: .top, spacing: 16) {
                // Left column: Language + Color Theme
                VStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(l.languageLabel)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(.white.opacity(0.60))

                        HStack(spacing: 10) {
                            ForEach(AppLanguage.allCases) { lang in
                                let active = (engine.language == lang)
                                Button {
                                    withAnimation(.easeOut(duration: 0.16)) { engine.language = lang }
                                } label: {
                                    Text(lang.displayName)
                                        .font(.system(size: 13.5, weight: active ? .semibold : .regular))
                                        .foregroundColor(active ? .black : .white.opacity(0.80))
                                        .frame(maxWidth: .infinity, minHeight: 40)
                                        .background(
                                            RoundedRectangle(cornerRadius: 10)
                                                .fill(active ? Color.white : Color.white.opacity(0.07))
                                        )
                                }
                                .buttonStyle(TactileScaleStyle())
                            }
                        }
                    }
                    .padding(16)
                    .background(cardBackground)

                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(l.themeLabel)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(.white.opacity(0.60))
                            Spacer()
                            if let iconImg = EarthAssetCache.icon(for: engine.theme) {
                                Image(nsImage: iconImg)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 30, height: 30)
                                    .id(engine.theme)
                                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
                            }
                        }

                        HStack(spacing: 10) {
                            ForEach(AppTheme.allCases) { th in
                                let active = (engine.theme == th)
                                Button {
                                    withAnimation(.easeOut(duration: 0.20)) { engine.theme = th }
                                } label: {
                                    HStack(spacing: 7) {
                                        Circle()
                                            .fill(th.accentMain)
                                            .frame(width: 12, height: 12)
                                        Text(th.name(engine.language))
                                            .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                                            .foregroundColor(.white)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 40)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10)
                                            .fill(active ? th.accentDark.opacity(0.42) : Color.white.opacity(0.06))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 10)
                                                    .strokeBorder(active ? th.accentLight.opacity(0.70) : Color.clear, lineWidth: 1.2)
                                            )
                                    )
                                }
                                .buttonStyle(TactileScaleStyle())
                            }
                        }
                    }
                    .padding(16)
                    .background(cardBackground)
                }
                .frame(maxWidth: .infinity)

                // Right column: Access Key + Keyboard Shortcuts
                VStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(l.accessKeyLabel)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(.white.opacity(0.60))
                            Spacer()
                            Text(l.keyActive)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(engine.theme.accentLight)
                        }

                        HStack(spacing: 8) {
                            Text(keyRevealed && !engine.activeKey.isEmpty ? engine.activeKey : "VRG-••••-••••-••••")
                                .font(.system(size: 13.5, weight: .medium, design: .monospaced))
                                .foregroundColor(.white.opacity(0.90))
                            Spacer()
                            Button {
                                withAnimation(.easeOut(duration: 0.14)) { keyRevealed.toggle() }
                            } label: {
                                Image(systemName: keyRevealed ? "eye.slash" : "eye")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundColor(.white.opacity(0.62))
                                    .frame(width: 28, height: 28)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.07)))
                            }
                            .buttonStyle(TactileScaleStyle())
                            .accessibilityLabel(keyRevealed ? "Hide key" : "Show key")

                            Button {
                                guard !engine.activeKey.isEmpty else { return }
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.setString(engine.activeKey, forType: .string)
                                engine.showToast(l.toastKeyCopied, kind: .success, duration: 2.2)
                                withAnimation(.spring(duration: 0.28, bounce: 0)) { keyCopied = true }
                                DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                                    withAnimation(.spring(duration: 0.28, bounce: 0)) { keyCopied = false }
                                }
                            } label: {
                                ZStack {
                                    Image(systemName: "doc.on.doc")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundColor(.white.opacity(0.72))
                                        .scaleEffect(keyCopied ? 0.25 : 1.0)
                                        .opacity(keyCopied ? 0.0 : 1.0)
                                        .blur(radius: keyCopied ? 4 : 0)
                                    Image(systemName: "checkmark")
                                        .font(.system(size: 12, weight: .bold))
                                        .foregroundColor(engine.theme.accentLight)
                                        .scaleEffect(keyCopied ? 1.0 : 0.25)
                                        .opacity(keyCopied ? 1.0 : 0.0)
                                        .blur(radius: keyCopied ? 0 : 4)
                                }
                                .frame(width: 28, height: 28)
                                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.07)))
                            }
                            .buttonStyle(TactileScaleStyle())
                            .accessibilityLabel(l.copyKeyHint)
                        }

                        Button {
                            engine.resetKey()
                        } label: {
                            Text(l.changeKeyBtn)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity, minHeight: 38)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.10)))
                        }
                        .buttonStyle(TactileScaleStyle())
                    }
                    .padding(16)
                    .background(cardBackground)

                    VStack(alignment: .leading, spacing: 10) {
                        Text(l.shortcutsLabel)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(.white.opacity(0.60))

                        HStack(spacing: 12) {
                            shortcutHint(keys: "⌘K", label: engine.language == .ru ? "Подключить" : "Connect")
                            Spacer()
                            shortcutHint(keys: "⌘1-5", label: engine.language == .ru ? "Вкладки" : "Tabs")
                            Spacer()
                            shortcutHint(keys: "⌘Q", label: engine.language == .ru ? "Выход" : "Quit")
                        }
                    }
                    .padding(16)
                    .background(cardBackground)

                    HStack {
                        Spacer()
                        Text("Verge 1.4 · Kestrel v6")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundColor(.white.opacity(0.32))
                    }
                    .padding(.top, 2)
                }
                .frame(maxWidth: .infinity)
            }
            Spacer()
        }
        .padding(.horizontal, 32)
    }

    private func shortcutHint(keys: String, label: String) -> some View {
        HStack(spacing: 6) {
            Text(keys)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundColor(.white.opacity(0.86))
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.white.opacity(0.08))
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.white.opacity(0.14), lineWidth: 0.8))
                )
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(.white.opacity(0.55))
        }
    }

    private var languageTogglePill: some View {
        HStack(spacing: 4) {
            ForEach(AppLanguage.allCases) { lang in
                Button {
                    withAnimation(.easeOut(duration: 0.14)) { engine.language = lang }
                } label: {
                    Text(lang.rawValue)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(engine.language == lang ? .black : .white.opacity(0.65))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(engine.language == lang ? Color.white : Color.clear))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(Color.white.opacity(0.08)))
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 22)
            .fill(Color(red: 0.058, green: 0.078, blue: 0.068).opacity(0.88))
            .overlay(
                RoundedRectangle(cornerRadius: 22)
                    .strokeBorder(
                        LinearGradient(
                            colors: [Color.white.opacity(0.14), Color.white.opacity(0.04)],
                            startPoint: .top, endPoint: .bottom
                        ),
                        lineWidth: 1
                    )
            )
            .shadow(color: .black.opacity(0.26), radius: 12, y: 6)
    }
}
