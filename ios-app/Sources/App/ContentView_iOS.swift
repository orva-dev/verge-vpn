import SwiftUI
import UIKit

enum IOSAppTab: Int, CaseIterable, Identifiable {
    case home     = 0
    case speed    = 1
    case features = 2
    case settings = 3

    var id: Int { rawValue }

    func title(_ l: L10n) -> String {
        switch self {
        case .home:     return l.tabHome
        case .speed:    return l.tabSpeed
        case .features: return l.tabFeatures
        case .settings: return l.tabSettings
        }
    }

    var icon: String {
        switch self {
        case .home:     return "house"
        case .speed:    return "gauge.with.dots.needle.67percent"
        case .features: return "sparkles"
        case .settings: return "slider.horizontal.3"
        }
    }

    var activeIcon: String {
        switch self {
        case .home:     return "house.fill"
        case .speed:    return "gauge.with.dots.needle.67percent"
        case .features: return "sparkles"
        case .settings: return "slider.horizontal.3"
        }
    }
}

struct ContentView_iOS: View {
    @EnvironmentObject var engine: VergeIOSEngine
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var activeTab: IOSAppTab = .home
    @State private var keyInput: String = ""
    @State private var keyError: Bool = false
    @State private var shakeOffset: CGFloat = 0
    @State private var confettiStart: Date = Date()
    @State private var shimmerTrigger: Int = 0
    @State private var onboardingEntered: Bool = false
    @State private var keyCopied: Bool = false
    @State private var keyRevealed: Bool = false
    @State private var showLaunchSplash: Bool = true
    @State private var isDraggingTabBar: Bool = false
    @State private var tabDragNormalizedX: CGFloat? = nil

    @Namespace private var tabNS
    @Namespace private var netModeNS

    private let obsidian = Color(red: 0.014, green: 0.018, blue: 0.016)
    private let cardFill = Color(red: 0.058, green: 0.078, blue: 0.068).opacity(0.90)

    var body: some View {
        ZStack {
            obsidian.ignoresSafeArea()

            // Zero-flicker static Earth backdrop scaled cleanly for iPhone portrait
            earthBackdrop

            // Smooth dark scrim for secondary tabs & onboarding (zero GPU blur cost)
            obsidian
                .opacity(scrimOpacity)
                .ignoresSafeArea()
                .animation(.easeOut(duration: 0.25), value: activeTab)
                .animation(.easeOut(duration: 0.25), value: engine.isActivated)
                .allowsHitTesting(false)

            // Isolated 120fps Earth Route Arc on Home tab
            if engine.isActivated && activeTab == .home {
                EarthRouteArcView(
                    originPoint: engine.originRegion.mapPoint,
                    destPoint: engine.selectedNode.mapPoint,
                    originLabel: "\(engine.l10n.originPrefix) · \(engine.originRegion.title(engine.language))",
                    destLabel: engine.selectedNode.country(engine.language),
                    state: engine.state,
                    theme: engine.theme,
                    reduceMotion: reduceMotion
                )
                .ignoresSafeArea()
                .transition(.opacity)
            }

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

            // Quiet auto-dismissing status toast (top-center safe area)
            if let toast = engine.toast {
                VStack {
                    toastBanner(toast)
                        .padding(.top, 8)
                        .padding(.horizontal, 16)
                    Spacer()
                }
                .transition(.opacity.combined(with: .offset(y: -10)))
                .zIndex(80)
                .allowsHitTesting(false)
            }

            // Signature launch reveal animation (0.85s clean glass V + glint)
            if showLaunchSplash {
                VergeLaunchSplashOverlay(theme: engine.theme, reduceMotion: reduceMotion) {
                    showLaunchSplash = false
                }
                .zIndex(100)
            }
        }
        .animation(.spring(duration: 0.35, bounce: 0), value: engine.isActivated)
        .animation(.spring(duration: 0.35, bounce: 0), value: engine.showCelebration)
        .animation(.spring(duration: 0.26, bounce: 0), value: engine.toast)
        .sheet(isPresented: $engine.showProxySheet) {
            CustomProxySheet_iOS()
                .environmentObject(engine)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $engine.showLocationSheet) {
            LocationDetailSheet_iOS()
                .environmentObject(engine)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .preferredColorScheme(.dark)
        }
    }

    private var scrimOpacity: Double {
        if !engine.isActivated { return 0.56 }
        return activeTab == .home ? 0.0 : 0.84
    }

    // MARK: - Portrait Earth Backdrop (100% edge-to-edge, zero black strip under tab bar)

    private var earthBackdrop: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                if let img = EarthAssetCache.earthImage {
                    Image(uiImage: img)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: geo.size.width * 1.48, height: geo.size.height * 0.68)
                        .position(x: geo.size.width * 0.5, y: geo.size.height * 0.87)
                        .opacity(0.94)
                }

                // Top atmospheric fade so status header stays crystal-clear
                LinearGradient(
                    colors: [obsidian, obsidian.opacity(0.68), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: geo.size.height * 0.45)
                .frame(maxHeight: .infinity, alignment: .top)

                // Ultra-soft translucent bottom depth glaze (never a hard black bar!)
                LinearGradient(
                    colors: [.clear, obsidian.opacity(0.32), obsidian.opacity(0.62)],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 150)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .ignoresSafeArea(.all)
        .allowsHitTesting(false)
    }

    // MARK: - Onboarding (Key Activation)

    private var onboardingView: some View {
        let l = engine.l10n
        return ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                HStack {
                    Text("v1.4.0")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundColor(.white.opacity(0.32))
                    Spacer()
                    languageTogglePill
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 24)

                VStack(spacing: 16) {
                    Group {
                        if let iconImg = EarthAssetCache.icon(for: engine.theme) {
                            Image(uiImage: iconImg)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(width: 88, height: 88)
                                .shadow(color: engine.theme.accentMain.opacity(0.36), radius: 18, y: 6)
                        } else {
                            Image(systemName: "checkmark.shield.fill")
                                .font(.system(size: 44, weight: .semibold))
                                .foregroundStyle(
                                    LinearGradient(colors: [engine.theme.accentLight, engine.theme.accentMain],
                                                   startPoint: .top, endPoint: .bottom)
                                )
                        }
                    }
                    .opacity(onboardingEntered || reduceMotion ? 1 : 0)
                    .offset(y: onboardingEntered || reduceMotion ? 0 : 10)
                    .animation(.spring(duration: 0.45, bounce: 0), value: onboardingEntered)

                    VStack(spacing: 8) {
                        Text(l.welcomeTitle)
                            .font(.system(size: 23, weight: .bold, design: .rounded))
                            .foregroundColor(.white)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(0.82)
                            .fixedSize(horizontal: false, vertical: true)

                        Text(l.welcomeSubtitle)
                            .font(.system(size: 14))
                            .foregroundColor(.white.opacity(0.64))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .opacity(onboardingEntered || reduceMotion ? 1 : 0)
                    .offset(y: onboardingEntered || reduceMotion ? 0 : 10)
                    .animation(.spring(duration: 0.45, bounce: 0).delay(0.06), value: onboardingEntered)

                    VStack(spacing: 12) {
                        HStack(spacing: 8) {
                            Image(systemName: "key.fill")
                                .font(.system(size: 14))
                                .foregroundColor(.white.opacity(0.45))

                            TextField(l.keyPlaceholder, text: $keyInput)
                                .font(.system(size: 14, weight: .medium, design: .monospaced))
                                .foregroundColor(.white)
                                .keyboardType(.asciiCapable)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                                .submitLabel(.go)
                                .onSubmit { tryActivateKey() }

                            Button {
                                if let clip = UIPasteboard.general.string {
                                    engine.hapticSelection()
                                    keyInput = clip.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                                    keyError = false
                                }
                            } label: {
                                Text(l.pasteKeyBtn)
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundColor(.black)
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 34)
                                    .background(Capsule().fill(engine.theme.accentLight))
                            }
                            .buttonStyle(TactileScaleStyle())
                        }
                        .padding(.leading, 14)
                        .padding(.trailing, 8)
                        .frame(height: 52)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color.white.opacity(0.07))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .strokeBorder(
                                            keyError ? Color.red.opacity(0.75) : Color.white.opacity(0.14),
                                            lineWidth: 1.2
                                        )
                                )
                        )
                        .offset(x: shakeOffset)

                        if keyError {
                            Text(engine.hasLoadedLiveConfigHash ? l.invalidKey : "Ошибка конфигурации ключа в сборке IPA")
                                .font(.system(size: 12.5))
                                .foregroundColor(Color(red: 1.0, green: 0.46, blue: 0.46))
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .transition(.opacity)
                        }

                        Button {
                            tryActivateKey()
                        } label: {
                            Text(l.activateBtn)
                                .font(.system(size: 15.5, weight: .semibold))
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 52)
                                .background(
                                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                                        .fill(
                                            LinearGradient(
                                                colors: [engine.theme.accentLight, engine.theme.accentDark],
                                                startPoint: .top, endPoint: .bottom
                                            )
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                                .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                                        )
                                )
                                .shadow(color: engine.theme.accentMain.opacity(0.28), radius: 14, y: 6)
                        }
                        .buttonStyle(TactileScaleStyle())
                    }
                    .padding(.top, 4)
                    .opacity(onboardingEntered || reduceMotion ? 1 : 0)
                    .offset(y: onboardingEntered || reduceMotion ? 0 : 10)
                    .animation(.spring(duration: 0.45, bounce: 0).delay(0.12), value: onboardingEntered)
                }
                .padding(22)
                .background(
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .fill(Color(red: 0.05, green: 0.07, blue: 0.06).opacity(0.90))
                        .overlay(
                            RoundedRectangle(cornerRadius: 28, style: .continuous)
                                .strokeBorder(
                                    LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.04)],
                                                   startPoint: .top, endPoint: .bottom),
                                    lineWidth: 1
                                )
                        )
                )
                .shadow(color: .black.opacity(0.55), radius: 28, y: 12)
                .padding(.horizontal, 16)
                .onAppear {
                    if !onboardingEntered { onboardingEntered = true }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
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

    // MARK: - Celebration Screen

    private var celebrationView: some View {
        let l = engine.l10n
        return ZStack {
            ConfettiBurstView(accent: engine.theme.accentMain, startDate: confettiStart)

            VStack(spacing: 18) {
                AnimatedCheckmarkSeal(theme: engine.theme, reduceMotion: reduceMotion)

                Text(l.congratsTitle)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundColor(.white)

                Text(l.congratsSub)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(.white.opacity(0.76))
                    .multilineTextAlignment(.center)

                Button {
                    engine.finishCelebration()
                } label: {
                    Text(l.openAppBtn)
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(
                            Capsule()
                                .fill(LinearGradient(colors: [engine.theme.accentLight, engine.theme.accentDark],
                                                     startPoint: .top, endPoint: .bottom))
                        )
                }
                .buttonStyle(TactileScaleStyle())
                .padding(.top, 8)
            }
            .padding(28)
            .background(
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(Color(red: 0.05, green: 0.07, blue: 0.06).opacity(0.92))
                    .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .strokeBorder(engine.theme.accentLight.opacity(0.32), lineWidth: 1))
            )
            .shadow(color: .black.opacity(0.6), radius: 30, y: 14)
            .padding(.horizontal, 20)
        }
    }

    // MARK: - Main App Scaffold (4-Tab Floating Glass Navigation)

    private var mainAppScaffold: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch activeTab {
                case .home:
                    homeTab
                case .speed:
                    SpeedTestView_iOS()
                case .features:
                    featuresTab
                case .settings:
                    settingsTab
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.spring(duration: 0.26, bounce: 0), value: activeTab)

            floatingTabBar
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
        }
    }

    // MARK: - Tab 1: Home

    private var homeTab: some View {
        let l = engine.l10n
        return VStack(spacing: 0) {
            // Top Status + Badges
            VStack(spacing: 8) {
                HStack(spacing: 7) {
                    LiveStatusDot(
                        color: statusDotColor,
                        pulsing: engine.state != .disconnected,
                        reduceMotion: reduceMotion
                    )
                    Text(statusTitle)
                        .font(.system(size: 16.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.96))
                        .contentTransition(.opacity)
                }

                // Live Whitelist Bypass Status Pill (shows automatically on cellular or Mobile mode)
                if engine.isMobileBypassEffective {
                    whitelistBypassBanner
                        .transition(.opacity.combined(with: .scale(scale: 0.94)))
                }

                HStack(spacing: 8) {
                    if engine.state == .connected {
                        statusPill(
                            icon: engine.detectedNetwork == .cellular ? "antenna.radiowaves.left.and.right" : "wifi",
                            text: engine.activeBindInterface.isEmpty
                                ? l.badgeAllApps
                                : "\(l.badgeAllApps) · \(interfacePrettyName(engine.activeBindInterface))",
                            highlighted: false
                        )
                    }
                    if engine.customProxyEnabled && engine.hasValidCustomProxy {
                        Button {
                            engine.hapticSelection()
                            engine.showProxySheet = true
                        } label: {
                            statusPill(
                                icon: "network.badge.shield.half.filled",
                                text: "\(l.proxyBadge) · \(engine.customProxyHost)",
                                highlighted: true
                            )
                        }
                        .buttonStyle(TactileScaleStyle())
                    }
                }
            }
            .padding(.top, 16)
            .animation(.spring(duration: 0.30, bounce: 0), value: engine.isMobileBypassEffective)

            // Tabular Timer when connected
            if engine.state == .connected {
                Text(engine.formattedTimer)
                    .font(.system(size: 36, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .tracking(1.2)
                    .foregroundColor(.white)
                    .contentTransition(.numericText())
                    .padding(.top, 10)
                    .transition(.opacity.combined(with: .offset(y: -6)))
            }

            // Upload | Download telemetry row
            speedTelemetryRow
                .padding(.top, engine.state == .connected ? 10 : 18)

            // Wi-Fi / Auto / Mobile Whitelist Bypass frosted glass switcher
            networkModeSwitcher
                .padding(.horizontal, 16)
                .padding(.top, 14)

            Spacer(minLength: 16)

            // Hero Concentric Connect Button
            heroConnectButton

            Spacer(minLength: 18)

            // Interactive Location Card above Tab Bar (opens detail sheet with Ping chart & RAM)
            locationHeroPill
                .padding(.horizontal, 16)
                .padding(.bottom, 84)
        }
    }

    private var whitelistBypassBanner: some View {
        let l = engine.l10n
        let text = engine.state == .connected ? l.whitelistActiveBanner : l.whitelistReadyBanner
        let sniTag = (engine.state == .connected && !engine.activeTunnelSni.isEmpty) ? engine.activeTunnelSni : nil
        return HStack(spacing: 6) {
            Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(engine.theme.accentLight)
            Text(text)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(.white.opacity(0.92))
                .lineLimit(1)
                .minimumScaleFactor(0.84)
            if let sniTag {
                Text(sniTag)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(engine.theme.accentLight)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(engine.theme.accentMain.opacity(0.20)))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(
            Capsule()
                .fill(engine.theme.accentDark.opacity(0.32))
                .overlay(Capsule().strokeBorder(engine.theme.accentLight.opacity(0.45), lineWidth: 1))
        )
        .padding(.horizontal, 16)
    }

    private var networkModeSwitcher: some View {
        let l = engine.l10n
        return HStack(spacing: 4) {
            ForEach(NetworkTransportMode.allCases) { mode in
                let isSelected = (engine.networkMode == mode)
                let isAutoHighlighted = (mode == .auto && engine.networkMode == .auto)
                Button {
                    if engine.networkMode != mode {
                        engine.hapticSelection()
                        withAnimation(.spring(duration: 0.28, bounce: 0.08)) {
                            engine.networkMode = mode
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: mode.icon)
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(mode.title(engine.language))
                            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                        if isAutoHighlighted {
                            Text(engine.detectedNetwork == .cellular ? "5G" : "Wi-Fi")
                                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                                .foregroundColor(engine.theme.accentDark)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(Capsule().fill(engine.theme.accentLight.opacity(0.30)))
                        }
                    }
                    .foregroundColor(isSelected ? Color(red: 0.05, green: 0.07, blue: 0.06) : .white.opacity(0.72))
                    .frame(maxWidth: .infinity)
                    .frame(height: 36)
                    .background {
                        if isSelected {
                            Capsule()
                                .fill(Color.white.opacity(0.95))
                                .matchedGeometryEffect(id: "netModePill", in: netModeNS)
                                .shadow(color: .black.opacity(0.20), radius: 6, y: 2)
                        }
                    }
                }
                .buttonStyle(TactileScaleStyle())
            }
        }
        .padding(4)
        .background(
            Capsule()
                .fill(.ultraThinMaterial)
                .environment(\.colorScheme, .dark)
                .overlay(
                    Capsule()
                        .fill(Color(red: 0.05, green: 0.07, blue: 0.06).opacity(0.55))
                )
                .overlay(
                    Capsule()
                        .strokeBorder(
                            LinearGradient(colors: [Color.white.opacity(0.22), Color.white.opacity(0.05)],
                                           startPoint: .top, endPoint: .bottom),
                            lineWidth: 1
                        )
                )
        )
        .frame(maxWidth: 330)
        .accessibilityLabel(l.mobileBypassFeatureTitle)
    }

    private func interfacePrettyName(_ raw: String) -> String {
        if raw == "en0" { return "Wi-Fi" }
        if raw.hasPrefix("pdp_ip") { return "5G/LTE" }
        return raw
    }

    private func statusPill(icon: String, text: String, highlighted: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundColor(engine.theme.accentLight)
            Text(text)
                .font(.system(size: 11.5, weight: .semibold))
                .foregroundColor(.white.opacity(0.88))
                .lineLimit(1)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 5)
        .background(
            Capsule()
                .fill(highlighted ? engine.theme.accentDark.opacity(0.36) : Color.white.opacity(0.08))
                .overlay(
                    Capsule().strokeBorder(
                        highlighted ? engine.theme.accentLight.opacity(0.45) : Color.white.opacity(0.14),
                        lineWidth: 0.9
                    )
                )
        )
    }

    private var statusDotColor: Color {
        switch engine.state {
        case .disconnected: return Color.white.opacity(0.34)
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
                .frame(width: 1, height: 32)
                .padding(.horizontal, 18)

            metricUnit(
                arrow: "arrow.down",
                title: l.download,
                value: engine.downloadVal,
                unit: engine.downloadUnit,
                series: engine.downHistory,
                tint: engine.theme.accentMain
            )
        }
        .padding(.horizontal, 16)
    }

    private func metricUnit(arrow: String, title: String, value: Int, unit: String,
                            series: [Double], tint: Color) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: arrow)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(.white.opacity(0.65))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.46))

                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("\(value)")
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(.white)
                        .contentTransition(.numericText())
                    Text(unit)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.55))
                }
            }

            if engine.state == .connected {
                MiniSparkline(values: series, tint: tint)
                    .frame(width: 40, height: 20)
                    .transition(.opacity.combined(with: .scale(scale: 0.85)))
            }
        }
    }

    private var heroConnectButton: some View {
        let l = engine.l10n
        let label: String = {
            switch engine.state {
            case .disconnected: return l.btnConnect
            case .connecting:   return l.btnConnecting
            case .connected:    return l.btnDisconnect
            }
        }()

        return Button {
            shimmerTrigger += 1
            engine.toggleConnection()
        } label: {
            ZStack {
                // Outer concentric glass housing (76 pt tall)
                Capsule()
                    .fill(
                        engine.state == .connected
                        ? engine.theme.accentDark.opacity(0.20)
                        : Color.white.opacity(0.06)
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        engine.state == .connected
                                            ? engine.theme.accentLight.opacity(0.38)
                                            : Color.white.opacity(0.18),
                                        Color.white.opacity(0.04)
                                    ],
                                    startPoint: .top, endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                    )
                    .frame(width: 232, height: 76)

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
                            .frame(width: 231, height: 75)
                    }
                }

                // Inner capsule (56 pt tall, >= 44 pt touch standard)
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
                            LinearGradient(colors: [Color.white.opacity(0.46), Color.white.opacity(0.06)],
                                           startPoint: .top, endPoint: .bottom),
                            lineWidth: 1
                        )
                }
                .frame(width: 210, height: 56)
                .shadow(color: engine.theme.accentMain.opacity(0.30), radius: 16, y: 6)
                .shadow(color: .black.opacity(0.38), radius: 8, y: 4)

                HStack(spacing: 9) {
                    ZStack {
                        Image(systemName: "power")
                            .font(.system(size: 15, weight: .bold))
                            .scaleEffect(engine.state == .disconnected ? 1.0 : 0.25)
                            .opacity(engine.state == .disconnected ? 1.0 : 0.0)
                            .blur(radius: engine.state == .disconnected ? 0 : 4)

                        Image(systemName: "bolt.fill")
                            .font(.system(size: 14.5, weight: .bold))
                            .scaleEffect(engine.state == .connecting ? 1.0 : 0.25)
                            .opacity(engine.state == .connecting ? 1.0 : 0.0)
                            .blur(radius: engine.state == .connecting ? 0 : 4)

                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 15.5, weight: .semibold))
                            .scaleEffect(engine.state == .connected ? 1.0 : 0.25)
                            .opacity(engine.state == .connected ? 1.0 : 0.0)
                            .blur(radius: engine.state == .connected ? 0 : 4)
                    }
                    .frame(width: 18, height: 18)
                    .animation(.spring(duration: 0.30, bounce: 0), value: engine.state)

                    Text(label)
                        .font(.system(size: 16.5, weight: .semibold))
                        .contentTransition(.opacity)
                }
                .foregroundColor(.white)
            }
        }
        .buttonStyle(TactileScaleStyle())
        .onChange(of: engine.state) { _, st in
            if st == .connected { shimmerTrigger += 1 }
        }
    }

    private var locationHeroPill: some View {
        let node = engine.selectedNode
        return Button {
            engine.hapticSelection()
            engine.showLocationSheet = true
        } label: {
            HStack(spacing: 12) {
                CircularFlagView(code: node.code, size: 38)

                VStack(alignment: .leading, spacing: 2) {
                    Text(node.country(engine.language))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                    Text(node.city(engine.language))
                        .font(.system(size: 12.5))
                        .foregroundColor(.white.opacity(0.56))
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    SignalBarsView(bars: node.bars, accent: engine.theme.accentLight)
                    Text("\(node.pingMs) \(engine.l10n.speedUnitMs)")
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                        .foregroundColor(.white.opacity(0.88))
                        .contentTransition(.numericText())
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.45))
                }
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .frame(height: 62)
            .background(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(Color(red: 0.075, green: 0.098, blue: 0.086).opacity(0.92))
                    .overlay(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                    )
            )
            .shadow(color: .black.opacity(0.48), radius: 16, y: 6)
        }
        .buttonStyle(TactileScaleStyle())
    }

    // MARK: - Tab 3: Features (100% Real Engine Controls)

    private var featuresTab: some View {
        let l = engine.l10n
        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(l.featuresTitle)
                        .font(.system(size: 28, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                    Text(l.featuresSub)
                        .font(.system(size: 13.5))
                        .foregroundColor(.white.opacity(0.55))
                }
                .padding(.top, 16)

                // Live Tunnel Counters (shown when connected)
                if engine.state == .connected {
                    HStack(spacing: 0) {
                        statColumn(label: l.liveStatsAds, value: "\(engine.blockedAdsCount)", tint: engine.theme.accentLight)
                        dividerLine
                        statColumn(label: l.liveStatsVpn, value: "\(engine.vpnConnsCount)", tint: .white)
                        dividerLine
                        statColumn(label: l.liveStatsDirect, value: "\(engine.directConnsCount)", tint: .white.opacity(0.75))
                        if engine.extensionMemoryMB > 0.1 {
                            dividerLine
                            statColumn(label: l.liveStatsRam, value: String(format: "%.1fM", engine.extensionMemoryMB), tint: engine.theme.accentLight)
                        }
                    }
                    .padding(.vertical, 12)
                    .background(cardBackground)
                    .transition(.opacity)
                }

                // Custom Residential SOCKS5 Proxy over VPN
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        featureIcon("network.badge.shield.half.filled")
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 7) {
                                Text(l.proxyTitle)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(.white)
                                Text("SOCKS5")
                                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                                    .foregroundColor(engine.theme.accentLight)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Capsule().fill(engine.theme.accentMain.opacity(0.18)))
                            }
                            Text(engine.customProxyShortSummary)
                                .font(.system(size: 12.5))
                                .foregroundColor(engine.customProxyEnabled && engine.hasValidCustomProxy
                                                 ? engine.theme.accentLight.opacity(0.92)
                                                 : .white.opacity(0.56))
                                .lineLimit(2)
                        }
                        Spacer(minLength: 4)
                        Toggle("", isOn: Binding(
                            get: { engine.customProxyEnabled && engine.hasValidCustomProxy },
                            set: { on in
                                engine.hapticSelection()
                                if on && !engine.hasValidCustomProxy {
                                    engine.showProxySheet = true
                                } else {
                                    engine.customProxyEnabled = on
                                }
                            }
                        ))
                        .labelsHidden()
                        .tint(engine.theme.accentMain)
                    }

                    Button {
                        engine.hapticSelection()
                        engine.showProxySheet = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text(l.proxyConfigure)
                                .font(.system(size: 13.5, weight: .semibold))
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(Color.white.opacity(0.09))
                                .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
                        )
                    }
                    .buttonStyle(TactileScaleStyle())
                }
                .padding(16)
                .background(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .fill(engine.customProxyEnabled && engine.hasValidCustomProxy
                              ? engine.theme.accentDark.opacity(0.24)
                              : cardFill)
                        .overlay(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .strokeBorder(
                                    engine.customProxyEnabled && engine.hasValidCustomProxy
                                    ? engine.theme.accentLight.opacity(0.46)
                                    : Color.white.opacity(0.09),
                                    lineWidth: 1
                                )
                        )
                )

                // Smart RU Split
                featureToggleCard(
                    icon: "wand.and.stars",
                    title: l.smartModeTitle,
                    desc: l.smartModeDesc,
                    badge: nil,
                    isOn: $engine.smartRouting
                )

                // AdBlock
                featureToggleCard(
                    icon: "nosign",
                    title: l.adBlockTitle,
                    desc: l.adBlockDesc,
                    badge: (engine.state == .connected && engine.blockedAdsCount > 0) ? "\(engine.blockedAdsCount)" : nil,
                    isOn: $engine.adBlock
                )

                // Clean DNS
                featureToggleCard(
                    icon: "shield.lefthalf.filled",
                    title: l.cleanDnsTitle,
                    desc: l.cleanDnsDesc,
                    badge: nil,
                    isOn: $engine.cleanDns
                )
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 98)
        }
    }

    private var dividerLine: some View {
        Rectangle()
            .fill(Color.white.opacity(0.10))
            .frame(width: 1, height: 28)
    }

    private func statColumn(label: String, value: String, tint: Color) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 16, weight: .bold, design: .monospaced))
                .monospacedDigit()
                .foregroundColor(tint)
                .contentTransition(.numericText())
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.50))
        }
        .frame(maxWidth: .infinity)
    }

    private func featureToggleCard(icon: String, title: String, desc: String, badge: String?, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            featureIcon(icon)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(.white)
                    if let badge {
                        Text(badge)
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(engine.theme.accentLight)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(engine.theme.accentMain.opacity(0.18)))
                    }
                }
                Text(desc)
                    .font(.system(size: 12.5))
                    .foregroundColor(.white.opacity(0.54))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: Binding(
                get: { isOn.wrappedValue },
                set: { newVal in
                    engine.hapticSelection()
                    isOn.wrappedValue = newVal
                }
            ))
            .labelsHidden()
            .tint(engine.theme.accentMain)
        }
        .padding(16)
        .background(cardBackground)
    }

    // MARK: - Tab 4: Settings

    private var settingsTab: some View {
        let l = engine.l10n
        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                Text(l.settingsTitle)
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundColor(.white)
                    .padding(.top, 16)

                // Language
                VStack(alignment: .leading, spacing: 10) {
                    Text(l.languageLabel)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.60))

                    HStack(spacing: 10) {
                        ForEach(AppLanguage.allCases) { lang in
                            let active = (engine.language == lang)
                            Button {
                                engine.hapticSelection()
                                withAnimation(.easeOut(duration: 0.16)) { engine.language = lang }
                            } label: {
                                Text(lang.displayName)
                                    .font(.system(size: 14.5, weight: active ? .semibold : .regular))
                                    .foregroundColor(active ? .black : .white.opacity(0.84))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 44)
                                    .background(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(active ? Color.white : Color.white.opacity(0.07))
                                    )
                            }
                            .buttonStyle(TactileScaleStyle())
                        }
                    }
                }
                .padding(16)
                .background(cardBackground)

                // Theme + Home Screen Alternate Icon
                VStack(alignment: .leading, spacing: 12) {
                    Text(l.themeLabel)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(.white.opacity(0.60))

                    HStack(spacing: 10) {
                        ForEach(AppTheme.allCases) { th in
                            let active = (engine.theme == th)
                            Button {
                                engine.hapticSelection()
                                withAnimation(.easeOut(duration: 0.20)) { engine.theme = th }
                            } label: {
                                VStack(spacing: 8) {
                                    if let img = EarthAssetCache.icon(for: th) {
                                        Image(uiImage: img)
                                            .resizable()
                                            .aspectRatio(contentMode: .fit)
                                            .frame(width: 46, height: 46)
                                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                    } else {
                                        Circle()
                                            .fill(th.accentMain)
                                            .frame(width: 32, height: 32)
                                    }
                                    Text(th.name(engine.language))
                                        .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                                        .foregroundColor(.white)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(active ? th.accentDark.opacity(0.42) : Color.white.opacity(0.06))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                .strokeBorder(active ? th.accentLight.opacity(0.75) : Color.clear, lineWidth: 1.4)
                                        )
                                )
                            }
                            .buttonStyle(TactileScaleStyle())
                        }
                    }
                }
                .padding(16)
                .background(cardBackground)

                // Access Key
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(l.accessKeyLabel)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(.white.opacity(0.60))
                        Spacer()
                        Text(l.keyActive)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(engine.theme.accentLight)
                    }

                    HStack(spacing: 8) {
                        Text(keyRevealed && !engine.activeKey.isEmpty ? engine.activeKey : "VRG-••••-••••-••••")
                            .font(.system(size: 14, weight: .medium, design: .monospaced))
                            .foregroundColor(.white.opacity(0.92))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)

                        Spacer()

                        Button {
                            engine.hapticSelection()
                            withAnimation(.easeOut(duration: 0.14)) { keyRevealed.toggle() }
                        } label: {
                            Image(systemName: keyRevealed ? "eye.slash" : "eye")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(.white.opacity(0.70))
                                .frame(width: 44, height: 44)
                                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.07)))
                        }
                        .buttonStyle(TactileScaleStyle())

                        Button {
                            guard !engine.activeKey.isEmpty else { return }
                            UIPasteboard.general.string = engine.activeKey
                            engine.hapticNotification(.success)
                            engine.showToast(l.toastKeyCopied, kind: .success, duration: 2.2)
                            withAnimation(.spring(duration: 0.28, bounce: 0)) { keyCopied = true }
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) {
                                withAnimation(.spring(duration: 0.28, bounce: 0)) { keyCopied = false }
                            }
                        } label: {
                            Image(systemName: keyCopied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 14, weight: keyCopied ? .bold : .medium))
                                .foregroundColor(keyCopied ? engine.theme.accentLight : .white.opacity(0.76))
                                .frame(width: 44, height: 44)
                                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.07)))
                        }
                        .buttonStyle(TactileScaleStyle())
                    }

                    Button {
                        engine.hapticImpact(.light)
                        engine.resetKey()
                    } label: {
                        Text(l.changeKeyBtn)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.10)))
                    }
                    .buttonStyle(TactileScaleStyle())
                }
                .padding(16)
                .background(cardBackground)

                // Reinstall / Repair iOS VPN Profile
                Button {
                    engine.hapticImpact(.light)
                    Task { await engine.prepareVPNProfile(showToastOnResult: true) }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 14, weight: .semibold))
                        Text(l.reinstallProfileBtn)
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .foregroundColor(.white.opacity(0.88))
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(cardBackground)
                }
                .buttonStyle(TactileScaleStyle())

                HStack {
                    Spacer()
                    Text("Verge 1.4 iOS · Kestrel v6")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundColor(.white.opacity(0.36))
                    Spacer()
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 98)
        }
    }

    // MARK: - Interactive Draggable Liquid Glass 4-Tab Pill Bar (Tap + Thumb Scrubbing!)

    private var floatingTabBar: some View {
        let l = engine.l10n
        let tabs = IOSAppTab.allCases
        let count = CGFloat(tabs.count)

        return GeometryReader { geo in
            let innerPad: CGFloat = 5
            let innerW = max(1, geo.size.width - innerPad * 2)
            let slotW = innerW / count
            let activeIdx = CGFloat(activeTab.rawValue)
            let lensCenterX: CGFloat = {
                if let dragX = tabDragNormalizedX {
                    let clamped = min(max(dragX, slotW * 0.5), innerW - slotW * 0.5)
                    return innerPad + clamped
                }
                return innerPad + slotW * (activeIdx + 0.5)
            }()

            ZStack(alignment: .leading) {
                // Translucent Liquid Glass pill body
                Capsule()
                    .fill(.ultraThinMaterial)
                    .environment(\.colorScheme, .dark)
                    .overlay(
                        Capsule()
                            .fill(Color(red: 0.055, green: 0.075, blue: 0.065).opacity(0.48))
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [Color.white.opacity(0.28), Color.white.opacity(0.06), Color.white.opacity(0.12)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 1
                            )
                    )
                    .shadow(color: .black.opacity(0.45), radius: 20, y: 8)

                // Sliding Liquid Glass active lens (swells & tracks thumb live during drag!)
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [Color.white.opacity(isDraggingTabBar ? 0.98 : 0.96), Color.white.opacity(0.86)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.white.opacity(0.80), lineWidth: 0.8)
                    )
                    .shadow(color: Color.white.opacity(isDraggingTabBar ? 0.25 : 0.10), radius: isDraggingTabBar ? 12 : 6, y: 2)
                    .frame(width: slotW - 2, height: 50)
                    .scaleEffect(isDraggingTabBar ? 1.05 : 1.0)
                    .position(x: lensCenterX, y: geo.size.height * 0.5)
                    .animation(.spring(duration: isDraggingTabBar ? 0.12 : 0.30, bounce: isDraggingTabBar ? 0 : 0.14), value: lensCenterX)
                    .animation(.spring(duration: 0.22, bounce: 0.12), value: isDraggingTabBar)

                // Tab icons & labels
                HStack(spacing: 0) {
                    ForEach(tabs) { tab in
                        let isActive = (activeTab == tab)
                        VStack(spacing: 3) {
                            Image(systemName: isActive ? tab.activeIcon : tab.icon)
                                .font(.system(size: 16, weight: isActive ? .semibold : .regular))
                            Text(tab.title(l))
                                .font(.system(size: 10.5, weight: isActive ? .semibold : .medium))
                                .lineLimit(1)
                        }
                        .foregroundColor(isActive ? Color(red: 0.05, green: 0.07, blue: 0.06) : .white.opacity(0.68))
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .contentShape(Rectangle())
                    }
                }
                .padding(.horizontal, innerPad)
            }
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let xInInner = value.location.x - innerPad
                        if abs(value.translation.width) > 4 {
                            isDraggingTabBar = true
                            tabDragNormalizedX = xInInner
                        }
                        let rawIdx = Int(floor(xInInner / slotW))
                        let clampedIdx = min(max(rawIdx, 0), tabs.count - 1)
                        if let target = IOSAppTab(rawValue: clampedIdx), target != activeTab {
                            engine.hapticSelection()
                            withAnimation(.spring(duration: 0.24, bounce: 0.08)) {
                                activeTab = target
                            }
                        }
                    }
                    .onEnded { value in
                        let xInInner = value.location.x - innerPad
                        let rawIdx = Int(floor(xInInner / slotW))
                        let clampedIdx = min(max(rawIdx, 0), tabs.count - 1)
                        if let target = IOSAppTab(rawValue: clampedIdx), target != activeTab {
                            engine.hapticSelection()
                            withAnimation(.spring(duration: 0.28, bounce: 0.12)) {
                                activeTab = target
                            }
                        }
                        withAnimation(.spring(duration: 0.28, bounce: 0.14)) {
                            isDraggingTabBar = false
                            tabDragNormalizedX = nil
                        }
                    }
            )
        }
        .frame(height: 60)
    }

    // MARK: - Shared UI Helpers

    private func featureIcon(_ name: String) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(engine.theme.accentMain.opacity(0.16))
                .frame(width: 38, height: 38)
            Image(systemName: name)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(engine.theme.accentLight)
        }
    }

    private var languageTogglePill: some View {
        HStack(spacing: 4) {
            ForEach(AppLanguage.allCases) { lang in
                Button {
                    engine.hapticSelection()
                    withAnimation(.easeOut(duration: 0.14)) { engine.language = lang }
                } label: {
                    Text(lang.rawValue)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundColor(engine.language == lang ? .black : .white.opacity(0.68))
                        .frame(minWidth: 38, minHeight: 32)
                        .background(Capsule().fill(engine.language == lang ? Color.white : Color.clear))
                }
            }
        }
        .padding(4)
        .background(Capsule().fill(Color.white.opacity(0.09)))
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
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundColor(accent)
            Text(toast.message)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(.white.opacity(0.95))
                .lineLimit(2)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            Capsule()
                .fill(Color(red: 0.06, green: 0.08, blue: 0.07).opacity(0.96))
                .overlay(Capsule().strokeBorder(accent.opacity(0.40), lineWidth: 1))
        )
        .shadow(color: .black.opacity(0.50), radius: 14, y: 6)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(cardFill)
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(
                        LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0.04)],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 1
                    )
            )
            .shadow(color: .black.opacity(0.28), radius: 12, y: 6)
    }
}
