import SwiftUI
import AppKit

enum AppTab: Int, CaseIterable {
    case home      = 0
    case locations = 1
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
        case .features:  return "slider.horizontal.below.rectangle"
        case .settings:  return "gearshape"
        }
    }

    var activeIcon: String {
        switch self {
        case .home:      return "house.fill"
        case .locations: return "globe.europe.africa.fill"
        case .speed:     return "gauge.with.dots.needle.67percent"
        case .features:  return "slider.horizontal.below.rectangle"
        case .settings:  return "gearshape.fill"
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
    @FocusState private var keyFieldFocused: Bool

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
    private let stageTopPadding: CGFloat = 40

    var body: some View {
        ZStack {
            // Pure obsidian space canvas (neutral graphite ramp - works with every theme)
            VergePalette.canvas
                .ignoresSafeArea()

            // Zero-flicker cached Earth horizon backdrop (Atlantic / Eurasia seamless crossfade)
            staticEarthBackdrop

            // Quiet scrim for secondary tabs & onboarding (zero GPU blur cost)
            VergePalette.canvas
                .opacity(scrimOpacity)
                .animation(.easeOut(duration: 0.24), value: activeTab)
                .animation(.easeOut(duration: 0.24), value: engine.isActivated)
                .allowsHitTesting(false)

            // Isolated 120fps Earth route arc on Home tab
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

            if engine.showTunInstallPrompt {
                tunInstallOverlay
                    .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    .zIndex(60)
            }

            // Quiet auto-dismissing status toast docked cleanly above the bottom bar (never overlaps header/status!)
            if let toast = engine.toast {
                VStack {
                    Spacer()
                    toastBanner(toast)
                        .padding(.bottom, engine.isActivated ? 92 : 28)
                }
                .transition(.opacity.combined(with: .offset(y: 8)))
                .zIndex(80)
                .allowsHitTesting(toast.actionTitle != nil)
            }

            // Short ~0.8s launch reveal animation (glass V + glint + theme glow -> fades into app)
            if showLaunchSplash {
                VergeLaunchSplashOverlay(theme: engine.theme, reduceMotion: reduceMotion) {
                    showLaunchSplash = false
                    if !engine.isActivated && !engine.showCelebration {
                        keyFieldFocused = true
                    }
                }
                .zIndex(100)
            }

            // Esc closes modal overlays
            Button("") {
                if engine.showProxySheet {
                    withAnimation(.easeOut(duration: 0.18)) { engine.showProxySheet = false }
                } else if engine.showTunInstallPrompt && !engine.isInstallingTunService {
                    withAnimation(.easeOut(duration: 0.18)) { engine.showTunInstallPrompt = false }
                }
            }
            .keyboardShortcut(.escape, modifiers: [])
            .frame(width: 0, height: 0)
            .opacity(0)
            .allowsHitTesting(false)
        }
        .frame(width: winW, height: winH)
        .animation(.spring(duration: 0.34, bounce: 0), value: engine.isActivated)
        .animation(.spring(duration: 0.34, bounce: 0), value: engine.showCelebration)
        .animation(.spring(duration: 0.26, bounce: 0), value: engine.showProxySheet)
        .animation(.spring(duration: 0.26, bounce: 0), value: engine.showTunInstallPrompt)
        .animation(.spring(duration: 0.26, bounce: 0), value: engine.toast)
        .onChange(of: engine.showCelebration) { _, showing in
            if showing { confettiStart = Date() }
        }
        .onChange(of: engine.showProxySheet) { _, open in
            if open { syncProxyDraftFromEngine() }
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
            case .warning: return VergePalette.warning
            case .info:    return VergePalette.textPrimary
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
                .foregroundColor(VergePalette.textPrimary)
            if let actionTitle = toast.actionTitle, let actionId = toast.actionId {
                Button {
                    engine.handleToastAction(actionId)
                } label: {
                    Text(actionTitle)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(engine.theme.buttonForeground)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(
                            Capsule().fill(LinearGradient(colors: [engine.theme.buttonTop, engine.theme.buttonBottom], startPoint: .top, endPoint: .bottom))
                        )
                }
                .buttonStyle(TactileScaleStyle())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(
            Capsule()
                .fill(VergePalette.surfaceElevated.opacity(0.96))
                .overlay(Capsule().strokeBorder(accent.opacity(0.32), lineWidth: 1))
        )
        .shadow(color: .black.opacity(0.42), radius: 14, y: 6)
    }

    private var scrimOpacity: Double {
        if !engine.isActivated { return 0.56 }
        return activeTab == .home ? 0.0 : 0.80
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

            // Seamless top blend from deep obsidian space
            LinearGradient(
                colors: [
                    VergePalette.canvas,
                    VergePalette.canvas.opacity(0.65),
                    Color.clear
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 96)
            .frame(maxHeight: .infinity, alignment: .top)

            // Crisp bottom vignette so bottom navigation pills read cleanly
            LinearGradient(
                colors: [
                    Color.clear,
                    Color.clear,
                    VergePalette.canvas.opacity(0.62),
                    VergePalette.canvas
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 172)
        }
        .frame(width: winW, height: winH)
        .clipped()
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: engine.activeGlobeProjection)
        .allowsHitTesting(false)
    }

    // MARK: - Screen 1: Onboarding ("Добро пожаловать в Verge")
    private var onboardingView: some View {
        let l = engine.l10n
        return ZStack {
            VStack(spacing: 20) {
                Group {
                    if let iconImg = EarthAssetCache.icon(for: engine.theme) {
                        Image(nsImage: iconImg)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 92, height: 92)
                    } else {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 42, weight: .semibold))
                            .foregroundStyle(
                                LinearGradient(colors: [engine.theme.accentLight, engine.theme.accentMain], startPoint: .top, endPoint: .bottom)
                            )
                    }
                }
                .opacity(onboardingEntered || reduceMotion ? 1 : 0)
                .offset(y: onboardingEntered || reduceMotion ? 0 : 8)
                .animation(.spring(duration: 0.42, bounce: 0), value: onboardingEntered)

                VStack(spacing: 8) {
                    Text(l.welcomeTitle)
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .foregroundColor(VergePalette.textPrimary)

                    Text(l.welcomeSubtitle)
                        .font(.system(size: 13.5))
                        .foregroundColor(VergePalette.textSecondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 400)
                }
                .opacity(onboardingEntered || reduceMotion ? 1 : 0)
                .offset(y: onboardingEntered || reduceMotion ? 0 : 8)
                .animation(.spring(duration: 0.42, bounce: 0).delay(0.06), value: onboardingEntered)

                VStack(spacing: 12) {
                    HStack(spacing: 10) {
                        Image(systemName: "key")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(VergePalette.textMuted)

                        TextField(l.keyPlaceholder, text: $keyInput)
                            .textFieldStyle(.plain)
                            .font(.system(size: 14, weight: .medium, design: .monospaced))
                            .foregroundColor(VergePalette.textPrimary)
                            .focused($keyFieldFocused)
                            .onSubmit { tryActivateKey() }

                        Button {
                            if let clip = NSPasteboard.general.string(forType: .string) {
                                withAnimation(.easeOut(duration: 0.14)) {
                                    keyInput = clip.trimmingCharacters(in: .whitespacesAndNewlines)
                                    keyError = false
                                }
                            }
                        } label: {
                            Text(l.pasteKeyBtn)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(VergePalette.textPrimary)
                                .padding(.horizontal, 12)
                                .frame(height: 30)
                                .background(
                                    RoundedRectangle(cornerRadius: 8)
                                        .fill(VergePalette.controlHover)
                                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(VergePalette.hairline, lineWidth: 1))
                                )
                        }
                        .buttonStyle(TactileScaleStyle())
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, 8)
                    .frame(width: 404, height: 48)
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .fill(VergePalette.controlFill)
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .strokeBorder(
                                        keyError ? VergePalette.danger.opacity(0.80) : VergePalette.hairlineStrong,
                                        lineWidth: 1
                                    )
                            )
                    )
                    .offset(x: shakeOffset)

                    if keyError {
                        Text(l.invalidKey)
                            .font(.system(size: 12))
                            .foregroundColor(VergePalette.danger)
                            .transition(.opacity)
                    }

                    Button {
                        tryActivateKey()
                    } label: {
                        Text(l.activateBtn)
                            .font(.system(size: 14.5, weight: .semibold))
                            .foregroundColor(engine.theme.buttonForeground)
                            .frame(width: 404, height: 46)
                            .background(
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(
                                        LinearGradient(
                                            colors: [engine.theme.buttonTop, engine.theme.buttonBottom],
                                            startPoint: .top, endPoint: .bottom
                                        )
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12)
                                            .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                                    )
                            )
                    }
                    .buttonStyle(TactileScaleStyle())

                    if engine.isPromoBuild {
                        Button {
                            withAnimation(.easeOut(duration: 0.14)) {
                                keyInput = KestrelEngine.promoDemoKey
                                keyError = false
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(l.fillTestKey)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundColor(VergePalette.textSecondary)
                                Text(KestrelEngine.promoDemoKey)
                                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                                    .foregroundColor(engine.theme.accentLight)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(VergePalette.controlFill)
                                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(VergePalette.hairline, lineWidth: 1))
                            )
                        }
                        .buttonStyle(TactileScaleStyle())
                        .padding(.top, 2)
                    }
                }
                .opacity(onboardingEntered || reduceMotion ? 1 : 0)
                .offset(y: onboardingEntered || reduceMotion ? 0 : 8)
                .animation(.spring(duration: 0.42, bounce: 0).delay(0.12), value: onboardingEntered)
            }
            .padding(32)
            .background(
                RoundedRectangle(cornerRadius: 24)
                    .fill(VergePalette.surface.opacity(0.92))
                    .overlay(
                        RoundedRectangle(cornerRadius: 24)
                            .strokeBorder(VergePalette.hairlineStrong, lineWidth: 1)
                    )
            )
            .shadow(color: .black.opacity(0.50), radius: 28, y: 12)
            .onAppear {
                if !onboardingEntered { onboardingEntered = true }
            }
        }
        .frame(width: winW, height: winH)
        .overlay(alignment: .topTrailing) {
            languageTogglePill
                .padding(.top, 20)
                .padding(.trailing, 28)
        }
    }

    private func tryActivateKey() {
        if engine.activate(key: keyInput) {
            keyError = false
            confettiStart = Date()
        } else {
            withAnimation(.easeOut(duration: 0.14)) { keyError = true }
            withAnimation(.spring(duration: 0.08, bounce: 0.4)) { shakeOffset = -10 }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                withAnimation(.spring(duration: 0.08, bounce: 0.4)) { shakeOffset = 10 }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                withAnimation(.spring(duration: 0.12, bounce: 0)) { shakeOffset = 0 }
            }
        }
    }

    // MARK: - Celebration Screen with Animated Liquid Glass Checkmark & Confetti
    private var celebrationView: some View {
        let l = engine.l10n
        return ZStack {
            ConfettiBurstView(accent: engine.theme.accentMain, startDate: confettiStart, reduceMotion: reduceMotion)

            VStack(spacing: 18) {
                AnimatedCheckmarkSeal(theme: engine.theme, reduceMotion: reduceMotion)

                VStack(spacing: 6) {
                    Text(l.congratsTitle)
                        .font(.system(size: 28, weight: .semibold, design: .rounded))
                        .foregroundColor(VergePalette.textPrimary)

                    Text(l.congratsSub)
                        .font(.system(size: 14.5))
                        .foregroundColor(VergePalette.textSecondary)
                        .multilineTextAlignment(.center)
                }

                Button {
                    engine.finishCelebration()
                } label: {
                    Text(l.openAppBtn)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundColor(engine.theme.buttonForeground)
                        .frame(width: 240, height: 46)
                        .background(
                            Capsule()
                                .fill(LinearGradient(colors: [engine.theme.buttonTop, engine.theme.buttonBottom], startPoint: .top, endPoint: .bottom))
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
                        )
                }
                .buttonStyle(TactileScaleStyle())
                .padding(.top, 8)
            }
            .padding(36)
            .background(
                RoundedRectangle(cornerRadius: 24)
                    .fill(VergePalette.surface.opacity(0.94))
                    .overlay(RoundedRectangle(cornerRadius: 24).strokeBorder(engine.theme.accentLight.opacity(0.28), lineWidth: 1))
            )
            .shadow(color: .black.opacity(0.52), radius: 28, y: 12)
        }
    }

    // MARK: - Main App Scaffold (840x630)
    private var mainAppScaffold: some View {
        VStack(spacing: 0) {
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
            .animation(.spring(duration: 0.26, bounce: 0), value: activeTab)

            bottomBalancedBar
                .padding(.horizontal, 28)
                .padding(.bottom, 20)
        }
    }

    // MARK: - Tab 1: Home (Zero Vertical Layout Shift: CTA button stays locked in optical center!)
    private var homeStage: some View {
        let l = engine.l10n
        return VStack(spacing: 0) {
            // Fixed-height status + route badges slot (58pt) so toggling never shifts content below
            VStack(spacing: 6) {
                HStack(spacing: 7) {
                    LiveStatusDot(
                        color: statusDotColor,
                        pulsing: engine.state != .disconnected,
                        reduceMotion: reduceMotion
                    )
                    Text(statusTitle)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(VergePalette.textPrimary)
                        .contentTransition(.opacity)
                }

                HStack(spacing: 6) {
                    if engine.state == .connected {
                        Button {
                            if !engine.tunActive && !engine.isPromoBuild && !engine.tunServiceInstalled {
                                withAnimation(.spring(duration: 0.26, bounce: 0)) {
                                    engine.showTunInstallPrompt = true
                                }
                            } else {
                                withAnimation(.spring(duration: 0.26, bounce: 0)) { activeTab = .features }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: engine.tunActive ? "macbook.and.iphone" : "network")
                                    .font(.system(size: 10, weight: .medium))
                                    .foregroundColor(engine.theme.accentLight)
                                Text(engine.tunActive ? l.badgeTun : l.badgeProxyOnly)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(VergePalette.textPrimary)
                                if !engine.activeTunnelSni.isEmpty {
                                    Text("·")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundColor(VergePalette.textMuted)
                                    Text(engine.activeTunnelSni)
                                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                        .foregroundColor(engine.theme.accentLight)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(VergePalette.surface.opacity(0.90))
                                    .overlay(Capsule().strokeBorder(engine.theme.accentLight.opacity(0.32), lineWidth: 1))
                            )
                        }
                        .buttonStyle(TactileScaleStyle())
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    }

                    if engine.customProxyEnabled && engine.hasValidCustomProxy {
                        Button {
                            openProxyEditor()
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "network.badge.shield.half.filled")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundColor(engine.theme.accentLight)
                                Text("\(l.proxyBadge) · \(engine.customProxyHost)")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundColor(VergePalette.textPrimary)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .background(
                                Capsule()
                                    .fill(VergePalette.surface.opacity(0.90))
                                    .overlay(Capsule().strokeBorder(engine.theme.accentLight.opacity(0.36), lineWidth: 1))
                            )
                        }
                        .buttonStyle(TactileScaleStyle())
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                    }
                }
                .frame(height: 24)
            }
            .frame(height: 54, alignment: .top)
            .padding(.top, 24)

            // Stable-height Timer (stays anchored; dims quietly when disconnected so CTA button never shifts!)
            Text(engine.formattedTimer)
                .font(.system(size: 38, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .tracking(1.0)
                .foregroundColor(engine.state == .connected ? VergePalette.textPrimary : Color.white.opacity(0.14))
                .contentTransition(.numericText())
                .frame(height: 46)
                .padding(.top, 6)
                .animation(.easeOut(duration: 0.24), value: engine.state)

            // Upload | Download telemetry row (localized units, crisp tabular digits)
            speedTelemetryRow
                .frame(height: 44)
                .padding(.top, 8)
                .padding(.bottom, 22)

            // Primary CTA Button (locked at exact vertical anchor across all states)
            cleanActionButton

            Spacer()
        }
    }

    private var statusDotColor: Color {
        switch engine.state {
        case .disconnected: return Color.white.opacity(0.32)
        case .connecting:   return VergePalette.warning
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
                .fill(VergePalette.hairlineStrong)
                .frame(width: 1, height: 28)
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
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: arrow)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(engine.state == .connected ? VergePalette.textSecondary : VergePalette.textMuted)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 11.5, weight: .regular))
                    .foregroundColor(VergePalette.textMuted)

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text("\(value)")
                        .font(.system(size: 21, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(engine.state == .connected ? VergePalette.textPrimary : VergePalette.textSecondary)
                        .contentTransition(.numericText())
                    Text(unit)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(VergePalette.textMuted)
                }
            }

            if engine.state == .connected {
                MiniSparkline(values: series, tint: tint)
                    .frame(width: 52, height: 22)
                    .padding(.leading, 4)
                    .transition(.opacity.combined(with: .scale(scale: 0.88)))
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
                // Concentric outer housing (inner 56 + pad 9 => outer 74)
                Capsule()
                    .fill(
                        engine.state == .connected
                        ? engine.theme.accentDark.opacity(buttonHovered ? 0.24 : 0.16)
                        : Color.white.opacity(buttonHovered ? 0.08 : 0.045)
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                engine.state == .connected
                                    ? engine.theme.accentLight.opacity(buttonHovered ? 0.42 : 0.26)
                                    : Color.white.opacity(buttonHovered ? 0.22 : 0.12),
                                lineWidth: 1
                            )
                    )
                    .frame(width: 210, height: 74)

                // Connecting orbital sweep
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
                            .frame(width: 209, height: 73)
                    }
                }

                // Inner calibrated CTA capsule (WCAG >= 5:1 in all 3 themes, neutral elevation shadow)
                ZStack {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [engine.theme.buttonTop, engine.theme.buttonBottom],
                                startPoint: .top, endPoint: .bottom
                            )
                        )
                    SpecularSweepOverlay(trigger: shimmerTrigger, reduceMotion: reduceMotion)
                    Capsule()
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.36), Color.white.opacity(0.06)],
                                startPoint: .top, endPoint: .bottom
                            ),
                            lineWidth: 1
                        )
                }
                .frame(width: 192, height: 56)
                .shadow(color: Color.black.opacity(0.42), radius: 12, y: 6)

                HStack(spacing: 8) {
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
                        .font(.system(size: 15, weight: .semibold))
                        .contentTransition(.opacity)
                }
                .foregroundColor(engine.theme.buttonForeground)
            }
        }
        .buttonStyle(TactileScaleStyle())
        .onHover { h in
            withAnimation(.easeOut(duration: 0.14)) { buttonHovered = h }
            if h { shimmerTrigger += 1 }
        }
        .onChange(of: engine.state) { _, st in
            if st == .connected { shimmerTrigger += 1 }
        }
    }

    // MARK: - Bottom Symmetrical Bar: [Location 334pt] - [SHIELD 56pt] - [Nav Dock 334pt]
    private var bottomBalancedBar: some View {
        HStack(alignment: .center, spacing: 0) {
            locationPill
                .frame(width: 334, height: 56)

            Spacer()

            CenterShieldMedallion(
                state: engine.state,
                theme: engine.theme,
                reduceMotion: reduceMotion,
                action: { engine.toggleConnection() }
            )

            Spacer()

            navDockPill
                .frame(width: 334, height: 56)
        }
    }

    private var locationPill: some View {
        let node = engine.selectedNode
        let l = engine.l10n
        return Button {
            withAnimation(.spring(duration: 0.26, bounce: 0)) {
                activeTab = (activeTab == .locations) ? .home : .locations
            }
        } label: {
            HStack(spacing: 11) {
                CircularFlagView(code: node.code, size: 34)

                VStack(alignment: .leading, spacing: 2) {
                    Text(node.country(engine.language))
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(VergePalette.textPrimary)
                        .lineLimit(1)
                    Text(node.city(engine.language))
                        .font(.system(size: 11.5))
                        .foregroundColor(VergePalette.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                HStack(spacing: 7) {
                    SignalBarsView(bars: node.bars, accent: engine.theme.accentLight)
                    Text("\(node.pingMs) \(l.unitMs)")
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundColor(VergePalette.textPrimary)
                        .contentTransition(.numericText())
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(serverHovered ? VergePalette.textPrimary : VergePalette.textMuted)
                }
            }
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(
                Capsule()
                    .fill(VergePalette.surfaceElevated.opacity(serverHovered ? 0.96 : 0.90))
                    .overlay(
                        Capsule().strokeBorder(serverHovered ? VergePalette.hairlineStrong : VergePalette.hairline, lineWidth: 1)
                    )
            )
            .shadow(color: .black.opacity(0.42), radius: 14, y: 6)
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
                    withAnimation(.spring(duration: 0.26, bounce: 0)) {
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
                    .foregroundColor(isActive ? Color(red: 0.06, green: 0.07, blue: 0.08) : (isHover ? VergePalette.textPrimary : VergePalette.textSecondary))
                    .frame(minWidth: isActive ? 98 : 42, minHeight: 42)
                    .padding(.horizontal, isActive ? 12 : 4)
                    .background {
                        if isActive {
                            Capsule()
                                .fill(Color.white.opacity(0.95))
                                .matchedGeometryEffect(id: "dockPill", in: dockNS)
                        } else if isHover {
                            Capsule()
                                .fill(VergePalette.controlFill)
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
                .fill(VergePalette.surfaceElevated.opacity(0.90))
                .overlay(Capsule().strokeBorder(VergePalette.hairline, lineWidth: 1))
        )
        .shadow(color: .black.opacity(0.42), radius: 14, y: 6)
    }

    // MARK: - Tab 2: Locations (Asymmetric 56/44 Split in Promo, Full Hero Card in Live)
    private var locationsStage: some View {
        let l = engine.l10n
        return VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(l.locationsTitle)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(VergePalette.textPrimary)
                    Text("\(l.locationsSub) · \(l.originPrefix): \(engine.originRegion.title(engine.language))")
                        .font(.system(size: 12.5))
                        .foregroundColor(VergePalette.textSecondary)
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
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundColor(VergePalette.textPrimary)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(
                        RoundedRectangle(cornerRadius: 10)
                            .fill(VergePalette.controlFill)
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(VergePalette.hairline, lineWidth: 1))
                    )
                }
                .buttonStyle(TactileScaleStyle())
                .disabled(engine.isRefreshingPings)
                .accessibilityLabel(l.refreshPing)
            }
            .padding(.top, stageTopPadding)

            if engine.nodes.count == 1, let node = engine.nodes.first {
                singleNodeHeroStage(node: node)
            } else {
                multiNodeSplitStage
            }
            Spacer()
        }
        .padding(.horizontal, 32)
    }

    /// Asymmetric 56/44 split: clean 5-row server list on the left (zero orphan card!), live ping chart + route inspector on the right
    private var multiNodeSplitStage: some View {
        let l = engine.l10n
        let sel = engine.selectedNode
        let samples = engine.pingHistory.isEmpty ? [sel.pingMs] : engine.pingHistory
        let minP = samples.min() ?? sel.pingMs
        let avgP = samples.reduce(0, +) / max(1, samples.count)

        return HStack(alignment: .top, spacing: 16) {
            // Left (56%): unified server list card
            VStack(spacing: 0) {
                ForEach(Array(engine.nodes.enumerated()), id: \.element.id) { idx, node in
                    let selected = (idx == engine.selectedNodeIndex)
                    let hovered  = (hoveredNodeId == node.id)
                    Button {
                        engine.selectNode(index: idx)
                    } label: {
                        HStack(spacing: 12) {
                            CircularFlagView(code: node.code, size: 34)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(node.country(engine.language))
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundColor(VergePalette.textPrimary)
                                Text(node.city(engine.language))
                                    .font(.system(size: 12))
                                    .foregroundColor(VergePalette.textSecondary)
                            }
                            Spacer()
                            SignalBarsView(bars: node.bars, accent: engine.theme.accentLight)
                            Text("\(node.pingMs) \(l.unitMs)")
                                .font(.system(size: 12.5, weight: .medium))
                                .monospacedDigit()
                                .foregroundColor(VergePalette.textPrimary)
                                .frame(minWidth: 52, alignment: .trailing)
                                .contentTransition(.numericText())
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(engine.theme.accentLight)
                                .scaleEffect(selected ? 1.0 : 0.25)
                                .opacity(selected ? 1.0 : 0.0)
                                .blur(radius: selected ? 0 : 4)
                                .animation(.spring(duration: 0.26, bounce: 0), value: selected)
                                .frame(width: 18)
                        }
                        .padding(.horizontal, 16)
                        .frame(height: 68)
                        .background(
                            selected
                            ? engine.theme.accentDark.opacity(0.24)
                            : (hovered ? VergePalette.controlFill : Color.clear)
                        )
                    }
                    .buttonStyle(.plain)
                    .onHover { h in
                        withAnimation(.easeOut(duration: 0.12)) {
                            hoveredNodeId = h ? node.id : (hoveredNodeId == node.id ? nil : hoveredNodeId)
                        }
                    }

                    if idx < engine.nodes.count - 1 {
                        Divider().background(VergePalette.hairline).padding(.horizontal, 16)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .background(cardBackground)
            .frame(maxWidth: .infinity)

            // Right (44%): Live inspector for selected server (Ping Stability + Active Route)
            VStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        CircularFlagView(code: sel.code, size: 38)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(sel.country(engine.language))
                                .font(.system(size: 15.5, weight: .semibold))
                                .foregroundColor(VergePalette.textPrimary)
                            Text("\(sel.city(engine.language)) · TLS 1.3")
                                .font(.system(size: 12))
                                .foregroundColor(VergePalette.textSecondary)
                        }
                        Spacer()
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text("\(sel.pingMs)")
                                .font(.system(size: 22, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(VergePalette.textPrimary)
                            Text(l.unitMs)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(VergePalette.textSecondary)
                        }
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(engine.language == .ru ? "Отклик" : "Latency")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(VergePalette.textSecondary)
                                .lineLimit(1)
                            Spacer()
                            HStack(spacing: 12) {
                                pingStatBadge(label: l.heroPingMin, value: "\(minP) \(l.unitMs)")
                                pingStatBadge(label: l.heroPingAvg, value: "\(avgP) \(l.unitMs)")
                            }
                            .fixedSize(horizontal: true, vertical: false)
                        }
                        PingHistoryChart(samples: samples, tint: engine.theme.accentLight)
                            .frame(height: 82)
                    }
                    .padding(12)
                    .background(
                        RoundedRectangle(cornerRadius: 10)
                            .fill(Color.white.opacity(0.03))
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(VergePalette.hairline, lineWidth: 1))
                    )
                }
                .padding(16)
                .background(cardBackground)

                VStack(alignment: .leading, spacing: 10) {
                    Text(l.heroRouteTitle)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(VergePalette.textSecondary)

                    HStack(spacing: 8) {
                        routeStepPill(icon: "location", title: engine.originRegion.title(engine.language), sub: l.originPrefix, active: true)
                        Image(systemName: "arrow.right")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(VergePalette.textMuted)
                        routeStepPill(icon: "lock.shield", title: sel.city(engine.language), sub: sel.country(engine.language), active: engine.state == .connected)
                    }

                    Button {
                        withAnimation(.spring(duration: 0.26, bounce: 0)) { activeTab = .home }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "globe")
                                .font(.system(size: 12, weight: .medium))
                            Text(engine.language == .ru ? "Показать маршрут на карте" : "View Route on Globe")
                                .font(.system(size: 12.5, weight: .semibold))
                        }
                        .foregroundColor(VergePalette.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(
                            RoundedRectangle(cornerRadius: 10)
                                .fill(VergePalette.controlFill)
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(VergePalette.hairline, lineWidth: 1))
                        )
                    }
                    .buttonStyle(TactileScaleStyle())
                }
                .padding(16)
                .background(cardBackground)
            }
            .frame(width: 332)
        }
    }

    private func singleNodeHeroStage(node: ServerNode) -> some View {
        let l = engine.l10n
        let samples = engine.pingHistory.isEmpty ? [node.pingMs] : engine.pingHistory
        let minP = samples.min() ?? node.pingMs
        let avgP = samples.reduce(0, +) / max(1, samples.count)

        return VStack(spacing: 14) {
            VStack(spacing: 16) {
                HStack(spacing: 14) {
                    CircularFlagView(code: node.code, size: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text("\(node.country(engine.language)), \(node.city(engine.language))")
                                .font(.system(size: 16.5, weight: .semibold))
                                .foregroundColor(VergePalette.textPrimary)
                            Text(l.heroActiveNode)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(engine.theme.accentLight)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Capsule().fill(engine.theme.accentMain.opacity(0.16)))
                        }
                        Text("\(l.heroEncryptedCh) · TLS 1.3")
                            .font(.system(size: 12))
                            .foregroundColor(VergePalette.textSecondary)
                    }
                    Spacer()
                    HStack(spacing: 10) {
                        SignalBarsView(bars: node.bars, accent: engine.theme.accentLight)
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text("\(node.pingMs)")
                                .font(.system(size: 26, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundColor(VergePalette.textPrimary)
                                .contentTransition(.numericText())
                            Text(l.unitMs)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(VergePalette.textSecondary)
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(l.heroPingHistory)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(VergePalette.textSecondary)
                        Spacer()
                        HStack(spacing: 16) {
                            pingStatBadge(label: l.heroPingMin, value: "\(minP) \(l.unitMs)")
                            pingStatBadge(label: l.heroPingAvg, value: "\(avgP) \(l.unitMs)")
                            pingStatBadge(label: l.heroPingNow, value: "\(node.pingMs) \(l.unitMs)", highlighted: true)
                        }
                    }
                    PingHistoryChart(samples: samples, tint: engine.theme.accentLight)
                        .frame(height: 92)
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.white.opacity(0.03))
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(VergePalette.hairline, lineWidth: 1))
                )
            }
            .padding(20)
            .background(cardBackground)

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(l.heroRouteTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(VergePalette.textSecondary)
                    Spacer()
                    Button {
                        openProxyEditor()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "network.badge.shield.half.filled")
                                .font(.system(size: 11, weight: .medium))
                            Text(engine.customProxyEnabled && engine.hasValidCustomProxy ? l.proxyConfigure : l.proxyTitle)
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        .foregroundColor(engine.theme.accentLight)
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 10) {
                    routeStepPill(icon: "location", title: engine.originRegion.title(engine.language), sub: l.originPrefix, active: true)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(VergePalette.textMuted)
                    routeStepPill(icon: "lock.shield", title: node.city(engine.language), sub: node.country(engine.language), active: engine.state == .connected)
                    Image(systemName: "arrow.right")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundColor(VergePalette.textMuted)
                    if engine.customProxyEnabled && engine.hasValidCustomProxy {
                        routeStepPill(icon: "network.badge.shield.half.filled",
                                      title: engine.customProxyHost,
                                      sub: engine.customProxyMode == .all ? l.proxyModeAll : l.proxyModeAi,
                                      active: true)
                    } else {
                        routeStepPill(icon: "globe",
                                      title: engine.smartRouting ? l.heroDirectRu : l.heroEncryptedCh,
                                      sub: engine.smartRouting ? "Smart Split" : "Direct",
                                      active: engine.smartRouting)
                    }
                }
            }
            .padding(18)
            .background(cardBackground)
        }
    }

    private func pingStatBadge(label: String, value: String, highlighted: Bool = false) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(VergePalette.textMuted)
                .lineLimit(1)
            Text(value)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundColor(highlighted ? engine.theme.accentLight : VergePalette.textPrimary)
                .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func routeStepPill(icon: String, title: String, sub: String, active: Bool) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(active ? engine.theme.accentLight : VergePalette.textSecondary)
                .frame(width: 26, height: 26)
                .background(
                    RoundedRectangle(cornerRadius: 7)
                        .fill(active ? engine.theme.accentMain.opacity(0.14) : VergePalette.controlFill)
                )
            VStack(alignment: .leading, spacing: 1.5) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(VergePalette.textPrimary)
                    .lineLimit(1)
                Text(sub)
                    .font(.system(size: 10.5))
                    .foregroundColor(VergePalette.textMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color.white.opacity(0.035))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(VergePalette.hairline, lineWidth: 1))
        )
    }

    // MARK: - Tab 3: Built-in Speed Test (Ping, Download, Upload)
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
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(l.speedTitle)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(VergePalette.textPrimary)
                    Text(l.speedHintIdle)
                        .font(.system(size: 12.5))
                        .foregroundColor(VergePalette.textSecondary)
                }
                Spacer()
                HStack(spacing: 6) {
                    LiveStatusDot(
                        color: viaVerge ? engine.theme.accentLight : Color.white.opacity(0.38),
                        pulsing: viaVerge || engine.speedPhase.isRunning,
                        reduceMotion: reduceMotion
                    )
                    Text(routeText)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(VergePalette.textPrimary)
                }
                .padding(.horizontal, 12)
                .frame(height: 32)
                .background(
                    Capsule()
                        .fill(VergePalette.controlFill)
                        .overlay(
                            Capsule().strokeBorder(
                                viaVerge ? engine.theme.accentLight.opacity(0.36) : VergePalette.hairline,
                                lineWidth: 1
                            )
                        )
                )
            }
            .padding(.top, stageTopPadding)

            HStack(spacing: 16) {
                // Left card: 120fps Radial Speed Gauge + Action Pill
                VStack(spacing: 16) {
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
                        .foregroundColor(engine.speedPhase.isRunning ? VergePalette.textPrimary : engine.theme.buttonForeground)
                        .frame(width: 208, height: 44)
                        .background(
                            Capsule()
                                .fill(
                                    engine.speedPhase.isRunning
                                    ? LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0.08)], startPoint: .top, endPoint: .bottom)
                                    : LinearGradient(colors: [engine.theme.buttonTop, engine.theme.buttonBottom], startPoint: .top, endPoint: .bottom)
                                )
                                .overlay(
                                    Capsule().strokeBorder(Color.white.opacity(engine.speedPhase.isRunning ? 0.16 : 0.24), lineWidth: 1)
                                )
                        )
                    }
                    .buttonStyle(TactileScaleStyle())
                }
                .padding(.vertical, 20)
                .padding(.horizontal, 24)
                .frame(width: 344, height: 376)
                .background(cardBackground)

                // Right column: Ping, Download, Upload + clean verdict footer
                VStack(spacing: 12) {
                    speedMetricCard(
                        icon: "waveform.path.ecg",
                        title: l.speedPingLabel,
                        valueText: engine.speedPingMs.map { "\($0)" } ?? "--",
                        unit: engine.speedPingMs != nil ? l.unitMs : "",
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

                    HStack(spacing: 10) {
                        Image(systemName: engine.speedPhase == .done ? "checkmark.circle.fill" : "gauge.with.dots.needle.67percent")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(engine.speedPhase == .done ? engine.theme.accentLight : VergePalette.textMuted)
                        Text(speedVerdictText)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(engine.speedPhase == .done ? VergePalette.textPrimary : VergePalette.textSecondary)
                            .lineLimit(2)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)
                    .background(
                        RoundedRectangle(cornerRadius: 14)
                            .fill(engine.speedPhase == .done ? engine.theme.accentDark.opacity(0.22) : VergePalette.surface.opacity(0.82))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14)
                                    .strokeBorder(engine.speedPhase == .done ? engine.theme.accentLight.opacity(0.32) : VergePalette.hairline, lineWidth: 1)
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
        guard let v = v else { return "--" }
        if v >= 100 { return String(format: "%.0f", v) }
        return String(format: "%.1f", v)
    }

    private var speedVerdictText: String {
        let l = engine.l10n
        guard engine.speedPhase == .done, let down = engine.speedDownMbps else {
            return engine.speedPhase.isRunning
                ? (engine.language == .ru ? "Идёт живой замер канала…" : "Measuring live connection…")
                : l.speedFooterIdle
        }
        if down >= 40 { return l.speedVerdictFast }
        if down >= 15 { return l.speedVerdictGood }
        return l.speedVerdictBasic
    }

    private func speedMetricCard(icon: String, title: String, valueText: String, unit: String,
                                 isActive: Bool, samples: [Double], tint: Color) -> some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(isActive ? engine.theme.accentMain.opacity(0.18) : VergePalette.controlFill)
                    .frame(width: 40, height: 40)
                Image(systemName: icon)
                    .font(.system(size: 15.5, weight: .medium))
                    .foregroundColor(isActive ? engine.theme.accentLight : VergePalette.textSecondary)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(VergePalette.textSecondary)

                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(valueText)
                        .font(.system(size: 24, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(valueText == "--" ? VergePalette.textMuted : VergePalette.textPrimary)
                        .contentTransition(.numericText())
                    if !unit.isEmpty {
                        Text(unit)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundColor(VergePalette.textSecondary)
                    }
                }
            }

            Spacer(minLength: 8)

            if samples.count > 1 {
                MiniSparkline(values: samples, tint: tint)
                    .frame(width: 92, height: 30)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity)
        .frame(height: 96)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(isActive ? engine.theme.accentDark.opacity(0.24) : VergePalette.surface.opacity(0.90))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(
                            isActive ? engine.theme.accentLight.opacity(0.48) : VergePalette.hairline,
                            lineWidth: 1
                        )
                )
        )
        .animation(.easeOut(duration: 0.2), value: isActive)
    }

    // MARK: - Tab 4: Features (Rhythmic 3-tier hierarchy + themed VergeToggleStyle)
    private var featuresStage: some View {
        let l = engine.l10n
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(l.featuresTitle)
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(VergePalette.textPrimary)
                    Text(l.featuresSub)
                        .font(.system(size: 12.5))
                        .foregroundColor(VergePalette.textSecondary)
                }
                Spacer()
                if engine.state == .connected {
                    HStack(spacing: 12) {
                        liveMiniStat(label: l.liveStatsAds, value: "\(engine.blockedAdsCount)", tint: engine.theme.accentLight)
                        liveMiniStat(label: l.liveStatsVpn, value: "\(engine.vpnConnsCount)", tint: VergePalette.textPrimary)
                        liveMiniStat(label: l.liveStatsDirect, value: "\(engine.directConnsCount)", tint: VergePalette.textSecondary)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(
                        Capsule()
                            .fill(VergePalette.controlFill)
                            .overlay(Capsule().strokeBorder(VergePalette.hairline, lineWidth: 1))
                    )
                    .transition(.opacity)
                }
            }
            .padding(.top, stageTopPadding)

            // Tier 1: Primary routing modes (2-column cards)
            HStack(spacing: 12) {
                primaryModeCard(
                    icon: "wand.and.stars",
                    title: l.smartModeTitle,
                    desc: l.smartModeDesc,
                    badge: nil,
                    highlighted: engine.smartRouting,
                    isOn: $engine.smartRouting
                )

                primaryModeCard(
                    icon: "antenna.radiowaves.left.and.right",
                    title: l.whitelistTitle,
                    desc: l.whitelistDesc,
                    badge: (engine.whitelistBypass && engine.state == .connected && !engine.activeTunnelSni.isEmpty) ? engine.activeTunnelSni : nil,
                    highlighted: engine.whitelistBypass,
                    isOn: $engine.whitelistBypass
                )
            }

            // Tier 2: Custom Residential SOCKS5 Proxy over VPN
            HStack(spacing: 12) {
                featureIcon("network.badge.shield.half.filled", active: engine.customProxyEnabled && engine.hasValidCustomProxy)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 7) {
                        Text(l.proxyTitle)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(VergePalette.textPrimary)
                        Text("SOCKS5")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundColor(VergePalette.textSecondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 5).fill(VergePalette.controlFill))
                    }
                    Text(engine.customProxyShortSummary)
                        .font(.system(size: 11.5))
                        .foregroundColor(engine.customProxyEnabled && engine.hasValidCustomProxy ? engine.theme.accentLight : VergePalette.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)

                Button {
                    openProxyEditor()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11, weight: .medium))
                        Text(l.proxyConfigure)
                            .font(.system(size: 12, weight: .medium))
                    }
                    .foregroundColor(VergePalette.textPrimary)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 8)
                            .fill(VergePalette.controlHover)
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(VergePalette.hairline, lineWidth: 1))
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
                .toggleStyle(VergeToggleStyle(theme: engine.theme))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(
                RoundedRectangle(cornerRadius: 16)
                    .fill(engine.customProxyEnabled && engine.hasValidCustomProxy
                          ? engine.theme.accentDark.opacity(0.20)
                          : VergePalette.surface.opacity(0.90))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16)
                            .strokeBorder(
                                engine.customProxyEnabled && engine.hasValidCustomProxy
                                ? engine.theme.accentLight.opacity(0.38)
                                : VergePalette.hairline,
                                lineWidth: 1
                            )
                    )
            )

            // Tier 3: Unified System Controls Panel (4 crisp rows with hairline separators - no card-grid slop)
            VStack(spacing: 0) {
                systemControlRow(
                    icon: "macbook.and.iphone",
                    title: l.tunModeTitle,
                    desc: l.tunModeDesc,
                    badge: engine.state == .connected
                        ? (engine.tunActive ? l.tunActiveTag : l.tunStandbyTag)
                        : (!engine.isPromoBuild ? (engine.tunServiceInstalled ? l.tunReadyTag : l.tunSetupTag) : nil),
                    isOn: $engine.tunMode
                )
                Divider().background(VergePalette.hairline).padding(.horizontal, 16)
                systemControlRow(
                    icon: "nosign",
                    title: l.adBlockTitle,
                    desc: l.adBlockDesc,
                    badge: (engine.state == .connected && engine.blockedAdsCount > 0) ? "\(engine.blockedAdsCount)" : nil,
                    isOn: $engine.adBlock
                )
                Divider().background(VergePalette.hairline).padding(.horizontal, 16)
                systemControlRow(
                    icon: "shield.lefthalf.filled",
                    title: l.cleanDnsTitle,
                    desc: l.cleanDnsDesc,
                    badge: nil,
                    isOn: $engine.cleanDns
                )
                Divider().background(VergePalette.hairline).padding(.horizontal, 16)
                systemControlRow(
                    icon: "bolt.circle",
                    title: l.autoConnTitle,
                    desc: l.autoConnDesc,
                    badge: nil,
                    isOn: $engine.autoConnect
                )
            }
            .background(cardBackground)

            Spacer()
        }
        .padding(.horizontal, 32)
    }

    private func primaryModeCard(icon: String, title: String, desc: String, badge: String?, highlighted: Bool, isOn: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                featureIcon(icon, active: highlighted)
                if let badge {
                    Text(badge)
                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                        .foregroundColor(engine.theme.accentLight)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(engine.theme.accentMain.opacity(0.18)))
                }
                Spacer()
                Toggle("", isOn: isOn)
                    .labelsHidden()
                    .toggleStyle(VergeToggleStyle(theme: engine.theme))
            }
            Text(title)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(VergePalette.textPrimary)
            Text(desc)
                .font(.system(size: 11.5))
                .foregroundColor(VergePalette.textSecondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(highlighted ? engine.theme.accentDark.opacity(0.18) : VergePalette.surface.opacity(0.90))
                .overlay(
                    RoundedRectangle(cornerRadius: 16)
                        .strokeBorder(highlighted ? engine.theme.accentLight.opacity(0.36) : VergePalette.hairline, lineWidth: 1)
                )
        )
    }

    private func systemControlRow(icon: String, title: String, desc: String, badge: String?, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14.5, weight: .medium))
                .foregroundColor(isOn.wrappedValue ? engine.theme.accentLight : VergePalette.textSecondary)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(VergePalette.textPrimary)
                    if let badge {
                        Text(badge)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundColor(engine.theme.accentLight)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(engine.theme.accentMain.opacity(0.16)))
                    }
                }
                Text(desc)
                    .font(.system(size: 11.5))
                    .foregroundColor(VergePalette.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(VergeToggleStyle(theme: engine.theme))
        }
        .padding(.horizontal, 16)
        .frame(height: 54)
    }

    private func liveMiniStat(label: String, value: String, tint: Color) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundColor(VergePalette.textMuted)
            Text(value)
                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundColor(tint)
                .contentTransition(.numericText())
        }
    }

    private func syncProxyDraftFromEngine() {
        draftHost = engine.customProxyHost
        draftPort = engine.customProxyPort
        draftUser = engine.customProxyUser
        draftPass = engine.customProxyPass
        draftMode = engine.customProxyMode
        draftQuickPaste = ""
        draftError = nil
        draftShowPass = false
    }

    private func openProxyEditor() {
        syncProxyDraftFromEngine()
        withAnimation(.spring(duration: 0.26, bounce: 0)) {
            engine.showProxySheet = true
        }
    }

    private func applyQuickPaste(_ text: String) {
        if let parsed = KestrelEngine.parseProxyString(text) {
            withAnimation(.easeOut(duration: 0.14)) {
                draftHost = parsed.host
                draftPort = parsed.port
                draftUser = parsed.user
                draftPass = parsed.pass
                draftError = nil
            }
        }
    }

    // MARK: - Glass Sheet Overlay: One-Time TUN LaunchDaemon Setup
    private var tunInstallOverlay: some View {
        let l = engine.l10n
        return ZStack {
            Color.black.opacity(0.68)
                .ignoresSafeArea()
                .onTapGesture {
                    if !engine.isInstallingTunService {
                        withAnimation(.easeOut(duration: 0.18)) { engine.showTunInstallPrompt = false }
                    }
                }

            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    featureIcon("macbook.and.iphone", active: true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l.tunSheetTitle)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(VergePalette.textPrimary)
                        Text(l.tunSheetSub)
                            .font(.system(size: 11.5))
                            .foregroundColor(VergePalette.textSecondary)
                    }
                    Spacer()
                    if !engine.isInstallingTunService {
                        Button {
                            withAnimation(.easeOut(duration: 0.18)) { engine.showTunInstallPrompt = false }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(VergePalette.textSecondary)
                                .frame(width: 30, height: 30)
                                .background(Circle().fill(VergePalette.controlFill))
                        }
                        .buttonStyle(TactileScaleStyle())
                    }
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "checkmark.shield")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(engine.theme.accentLight)
                            .frame(width: 20)
                            .padding(.top, 1)
                        Text(l.tunSheetExplain)
                            .font(.system(size: 12.5))
                            .foregroundColor(VergePalette.textPrimary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Divider().background(VergePalette.hairline)

                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "bolt")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundColor(VergePalette.textSecondary)
                            .frame(width: 20)
                            .padding(.top, 1)
                        Text(l.tunSheetNoteProxy)
                            .font(.system(size: 12))
                            .foregroundColor(VergePalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 12)
                        .fill(VergePalette.controlFill)
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(VergePalette.hairline, lineWidth: 1))
                )

                HStack(spacing: 10) {
                    Spacer()
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { engine.showTunInstallPrompt = false }
                    } label: {
                        Text(l.proxyCancelBtn)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(VergePalette.textSecondary)
                            .padding(.horizontal, 16)
                            .frame(height: 38)
                            .background(RoundedRectangle(cornerRadius: 10).fill(VergePalette.controlFill))
                    }
                    .buttonStyle(TactileScaleStyle())
                    .disabled(engine.isInstallingTunService)

                    Button {
                        engine.installTunService()
                    } label: {
                        HStack(spacing: 8) {
                            if engine.isInstallingTunService {
                                ProgressView()
                                    .scaleEffect(0.6)
                                    .frame(width: 14, height: 14)
                            }
                            Text(engine.isInstallingTunService ? l.tunInstallingBtn : l.tunInstallBtn)
                                .font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundColor(engine.theme.buttonForeground)
                        .padding(.horizontal, 20)
                        .frame(height: 38)
                        .background(
                            RoundedRectangle(cornerRadius: 10)
                                .fill(LinearGradient(colors: [engine.theme.buttonTop, engine.theme.buttonBottom], startPoint: .top, endPoint: .bottom))
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
                        )
                    }
                    .buttonStyle(TactileScaleStyle())
                    .disabled(engine.isInstallingTunService)
                }
            }
            .padding(22)
            .frame(width: 520)
            .background(
                RoundedRectangle(cornerRadius: 20)
                    .fill(VergePalette.surfaceElevated.opacity(0.98))
                    .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(VergePalette.hairlineStrong, lineWidth: 1))
            )
            .shadow(color: .black.opacity(0.64), radius: 34, y: 14)
        }
    }

    // MARK: - Glass Sheet Overlay: Configure Custom Residential SOCKS5 Proxy
    private var customProxyOverlay: some View {
        let l = engine.l10n
        return ZStack {
            Color.black.opacity(0.68)
                .ignoresSafeArea()
                .onTapGesture {
                    withAnimation(.easeOut(duration: 0.18)) { engine.showProxySheet = false }
                }

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    featureIcon("network.badge.shield.half.filled", active: true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l.proxyTitle)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(VergePalette.textPrimary)
                        Text(l.proxySheetSub)
                            .font(.system(size: 11.5))
                            .foregroundColor(VergePalette.textSecondary)
                    }
                    Spacer()
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { engine.showProxySheet = false }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(VergePalette.textSecondary)
                            .frame(width: 30, height: 30)
                            .background(Circle().fill(VergePalette.controlFill))
                    }
                    .buttonStyle(TactileScaleStyle())
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(l.proxyQuickPaste)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(VergePalette.textSecondary)

                    HStack(spacing: 8) {
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 13))
                            .foregroundColor(VergePalette.textMuted)
                        TextField(l.proxyQuickHint, text: $draftQuickPaste)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5, design: .monospaced))
                            .foregroundColor(VergePalette.textPrimary)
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
                                .foregroundColor(engine.theme.buttonForeground)
                                .padding(.horizontal, 11)
                                .frame(height: 26)
                                .background(
                                    RoundedRectangle(cornerRadius: 7)
                                        .fill(LinearGradient(colors: [engine.theme.buttonTop, engine.theme.buttonBottom], startPoint: .top, endPoint: .bottom))
                                )
                        }
                        .buttonStyle(TactileScaleStyle())
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 40)
                    .background(
                        RoundedRectangle(cornerRadius: 10)
                            .fill(VergePalette.controlFill)
                            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(engine.theme.accentLight.opacity(0.28), lineWidth: 1))
                    )
                }

                HStack(spacing: 10) {
                    proxyField(label: l.proxyHostLabel, placeholder: "203.0.113.42", text: $draftHost, mono: true)
                    proxyField(label: l.proxyPortLabel, placeholder: "50101", text: $draftPort, mono: true)
                        .frame(width: 130)
                }

                HStack(spacing: 10) {
                    proxyField(label: l.proxyUserLabel, placeholder: "username", text: $draftUser, mono: true)
                    VStack(alignment: .leading, spacing: 5) {
                        Text(l.proxyPassLabel)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(VergePalette.textSecondary)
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
                            .foregroundColor(VergePalette.textPrimary)

                            Button {
                                draftShowPass.toggle()
                            } label: {
                                Image(systemName: draftShowPass ? "eye.slash" : "eye")
                                    .font(.system(size: 12))
                                    .foregroundColor(VergePalette.textMuted)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 38)
                        .background(
                            RoundedRectangle(cornerRadius: 10)
                                .fill(VergePalette.controlFill)
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(VergePalette.hairline, lineWidth: 1))
                        )
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text(l.proxyModeLabel)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(VergePalette.textSecondary)

                    HStack(spacing: 10) {
                        proxyModeTile(mode: .all, icon: "globe", title: l.proxyModeAll, desc: l.proxyModeAllDesc)
                        proxyModeTile(mode: .ai,  icon: "cpu", title: l.proxyModeAi, desc: l.proxyModeAiDesc)
                    }
                }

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
                                Image(systemName: "bolt.horizontal")
                                    .font(.system(size: 12.5, weight: .medium))
                            }
                            Text(engine.proxyCheckState == .testing ? l.proxyTesting : l.proxyTestBtn)
                                .font(.system(size: 12.5, weight: .medium))
                        }
                        .foregroundColor(VergePalette.textPrimary)
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .background(
                            RoundedRectangle(cornerRadius: 10)
                                .fill(VergePalette.controlHover)
                                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(VergePalette.hairline, lineWidth: 1))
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
                        .foregroundColor(VergePalette.danger)
                }

                HStack(spacing: 10) {
                    if engine.hasValidCustomProxy {
                        Button {
                            engine.clearCustomProxy()
                            draftHost = ""; draftPort = ""; draftUser = ""; draftPass = ""; draftQuickPaste = ""
                            withAnimation(.easeOut(duration: 0.18)) { engine.showProxySheet = false }
                        } label: {
                            Text(l.proxyClearBtn)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundColor(VergePalette.danger)
                                .padding(.horizontal, 14)
                                .frame(height: 38)
                                .background(RoundedRectangle(cornerRadius: 10).fill(VergePalette.danger.opacity(0.12)))
                        }
                        .buttonStyle(TactileScaleStyle())
                    }

                    Spacer()

                    Button {
                        withAnimation(.easeOut(duration: 0.18)) { engine.showProxySheet = false }
                    } label: {
                        Text(l.proxyCancelBtn)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundColor(VergePalette.textSecondary)
                            .padding(.horizontal, 16)
                            .frame(height: 38)
                            .background(RoundedRectangle(cornerRadius: 10).fill(VergePalette.controlFill))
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
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(engine.theme.buttonForeground)
                            .padding(.horizontal, 20)
                            .frame(height: 38)
                            .background(
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(LinearGradient(colors: [engine.theme.buttonTop, engine.theme.buttonBottom], startPoint: .top, endPoint: .bottom))
                                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
                            )
                    }
                    .buttonStyle(TactileScaleStyle())
                }
                .padding(.top, 2)
            }
            .padding(22)
            .frame(width: 600)
            .background(
                RoundedRectangle(cornerRadius: 20)
                    .fill(VergePalette.surfaceElevated.opacity(0.98))
                    .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(VergePalette.hairlineStrong, lineWidth: 1))
            )
            .shadow(color: .black.opacity(0.64), radius: 34, y: 14)
        }
    }

    private func proxyField(label: String, placeholder: String, text: Binding<String>, mono: Bool) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(VergePalette.textSecondary)
            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(mono ? .system(size: 13, design: .monospaced) : .system(size: 13))
                .foregroundColor(VergePalette.textPrimary)
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(VergePalette.controlFill)
                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(VergePalette.hairline, lineWidth: 1))
                )
        }
    }

    private func proxyModeTile(mode: CustomProxyMode, icon: String, title: String, desc: String) -> some View {
        let active = (draftMode == mode)
        return Button {
            withAnimation(.easeOut(duration: 0.14)) { draftMode = mode }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: icon)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(active ? engine.theme.accentLight : VergePalette.textSecondary)
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(VergePalette.textPrimary)
                }
                Text(desc)
                    .font(.system(size: 10.5))
                    .foregroundColor(VergePalette.textSecondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(active ? engine.theme.accentDark.opacity(0.28) : VergePalette.controlFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(active ? engine.theme.accentLight.opacity(0.55) : VergePalette.hairline, lineWidth: 1)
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
                Text("\(country)\(city.isEmpty ? "" : ", \(city)") · \(isp) · \(ip) · \(pingMs) \(engine.l10n.unitMs)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(VergePalette.textPrimary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 8).fill(engine.theme.accentDark.opacity(0.28)))
        case .failed(let msg):
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 11.5))
                    .foregroundColor(VergePalette.danger)
                Text(msg)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(VergePalette.danger)
                    .lineLimit(1)
            }
        }
    }

    private func featureIcon(_ name: String, active: Bool = true) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9)
                .fill(active ? engine.theme.accentMain.opacity(0.14) : VergePalette.controlFill)
                .frame(width: 32, height: 32)
            Image(systemName: name)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(active ? engine.theme.accentLight : VergePalette.textSecondary)
        }
    }

    // MARK: - Tab 5: Settings (Language, Themes, Access Key, Shortcuts - region auto-detected by IP in background)
    private var settingsStage: some View {
        let l = engine.l10n
        return VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 4) {
                Text(l.settingsTitle)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(VergePalette.textPrimary)
                Text(engine.language == .ru ? "Оформление, доступ и управление с клавиатуры" : "Appearance, access key, and keyboard controls")
                    .font(.system(size: 12.5))
                    .foregroundColor(VergePalette.textSecondary)
            }
            .padding(.top, stageTopPadding)

            HStack(alignment: .top, spacing: 16) {
                // Left column: Language + Color Theme
                VStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(l.languageLabel)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(VergePalette.textSecondary)

                        HStack(spacing: 8) {
                            ForEach(AppLanguage.allCases) { lang in
                                let active = (engine.language == lang)
                                Button {
                                    withAnimation(.easeOut(duration: 0.14)) { engine.language = lang }
                                } label: {
                                    Text(lang.displayName)
                                        .font(.system(size: 13, weight: active ? .semibold : .regular))
                                        .foregroundColor(active ? Color(red: 0.06, green: 0.07, blue: 0.08) : VergePalette.textPrimary)
                                        .frame(maxWidth: .infinity, minHeight: 38)
                                        .background(
                                            RoundedRectangle(cornerRadius: 10)
                                                .fill(active ? Color.white.opacity(0.95) : VergePalette.controlFill)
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
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(VergePalette.textSecondary)
                            Spacer()
                            if let iconImg = EarthAssetCache.icon(for: engine.theme) {
                                Image(nsImage: iconImg)
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                                    .frame(width: 28, height: 28)
                                    .id(engine.theme)
                                    .transition(.opacity.combined(with: .scale(scale: 0.88)))
                            }
                        }

                        HStack(spacing: 8) {
                            ForEach(AppTheme.allCases) { th in
                                let active = (engine.theme == th)
                                Button {
                                    withAnimation(.easeOut(duration: 0.18)) { engine.theme = th }
                                } label: {
                                    HStack(spacing: 7) {
                                        Circle()
                                            .fill(th.accentMain)
                                            .frame(width: 10, height: 10)
                                        Text(th.name(engine.language))
                                            .font(.system(size: 12.5, weight: active ? .semibold : .regular))
                                            .foregroundColor(VergePalette.textPrimary)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 38)
                                    .background(
                                        RoundedRectangle(cornerRadius: 10)
                                            .fill(active ? th.accentDark.opacity(0.32) : VergePalette.controlFill)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 10)
                                                    .strokeBorder(active ? th.accentLight.opacity(0.60) : Color.clear, lineWidth: 1)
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
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(VergePalette.textSecondary)
                            Spacer()
                            Text(l.keyActive)
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundColor(engine.theme.accentLight)
                        }

                        HStack(spacing: 8) {
                            Text(keyRevealed && !engine.activeKey.isEmpty ? engine.activeKey : "VRG-••••-••••-••••")
                                .font(.system(size: 13, weight: .medium, design: .monospaced))
                                .foregroundColor(VergePalette.textPrimary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Button {
                                withAnimation(.easeOut(duration: 0.14)) { keyRevealed.toggle() }
                            } label: {
                                Image(systemName: keyRevealed ? "eye.slash" : "eye")
                                    .font(.system(size: 12.5, weight: .medium))
                                    .foregroundColor(VergePalette.textSecondary)
                                    .frame(width: 28, height: 28)
                                    .background(RoundedRectangle(cornerRadius: 8).fill(VergePalette.controlFill))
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
                                        .foregroundColor(VergePalette.textSecondary)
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
                                .background(RoundedRectangle(cornerRadius: 8).fill(VergePalette.controlFill))
                            }
                            .buttonStyle(TactileScaleStyle())
                            .accessibilityLabel(l.copyKeyHint)
                        }

                        Button {
                            engine.resetKey()
                        } label: {
                            Text(l.changeKeyBtn)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundColor(VergePalette.textPrimary)
                                .frame(maxWidth: .infinity, minHeight: 36)
                                .background(
                                    RoundedRectangle(cornerRadius: 10)
                                        .fill(VergePalette.controlHover)
                                        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(VergePalette.hairline, lineWidth: 1))
                                )
                        }
                        .buttonStyle(TactileScaleStyle())
                    }
                    .padding(16)
                    .background(cardBackground)

                    VStack(alignment: .leading, spacing: 10) {
                        Text(l.shortcutsLabel)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(VergePalette.textSecondary)

                        LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], spacing: 10) {
                            shortcutHint(keys: "⌘K", label: engine.language == .ru ? "Подключить" : "Connect")
                            shortcutHint(keys: "⌘1-5", label: engine.language == .ru ? "Вкладки" : "Switch tabs")
                            shortcutHint(keys: "⌘R", label: engine.language == .ru ? "Обновить пинг" : "Refresh ping")
                            shortcutHint(keys: "⌘Q", label: engine.language == .ru ? "Выход" : "Quit Verge")
                        }
                    }
                    .padding(16)
                    .background(cardBackground)

                    HStack {
                        Spacer()
                        Text("Verge 1.4 · Kestrel v6")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .foregroundColor(VergePalette.textMuted)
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
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundColor(VergePalette.textPrimary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(VergePalette.controlHover)
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(VergePalette.hairlineStrong, lineWidth: 0.8))
                )
            Text(label)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(VergePalette.textSecondary)
                .lineLimit(1)
        }
    }

    private var languageTogglePill: some View {
        HStack(spacing: 3) {
            ForEach(AppLanguage.allCases) { lang in
                Button {
                    withAnimation(.easeOut(duration: 0.14)) { engine.language = lang }
                } label: {
                    Text(lang.rawValue)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(engine.language == lang ? Color(red: 0.06, green: 0.07, blue: 0.08) : VergePalette.textSecondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(engine.language == lang ? Color.white.opacity(0.95) : Color.clear))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            Capsule()
                .fill(VergePalette.controlFill)
                .overlay(Capsule().strokeBorder(VergePalette.hairline, lineWidth: 1))
        )
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 18)
            .fill(VergePalette.surface.opacity(0.90))
            .overlay(
                RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(VergePalette.hairline, lineWidth: 1)
            )
    }
}
