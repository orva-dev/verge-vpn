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
        case .features: return "slider.horizontal.below.rectangle"
        case .settings: return "gearshape"
        }
    }

    var activeIcon: String {
        switch self {
        case .home:     return "house.fill"
        case .speed:    return "gauge.with.dots.needle.67percent"
        case .features: return "slider.horizontal.below.rectangle"
        case .settings: return "gearshape.fill"
        }
    }
}

struct ContentView_iOS: View {
    @EnvironmentObject var engine: VergeIOSEngine
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var activeTab: IOSAppTab
    @State private var keyInput: String = ""
    @State private var keyError: Bool = false
    @State private var shakeOffset: CGFloat = 0
    @State private var confettiStart: Date = Date()
    @State private var shimmerTrigger: Int = 0
    @State private var onboardingEntered: Bool = false
    @State private var keyCopied: Bool = false
    @State private var keyRevealed: Bool = false
    @State private var showLaunchSplash: Bool
    @State private var isDraggingTabBar: Bool = false
    @State private var tabDragNormalizedX: CGFloat? = nil

    init(initialTab: IOSAppTab = .home, skipSplash: Bool = false) {
        _activeTab = State(initialValue: initialTab)
        _showLaunchSplash = State(initialValue: !skipSplash)
    }

    var body: some View {
        ZStack {
            VergePalette.canvas.ignoresSafeArea()

            // Zero-flicker Earth backdrop (Atlantic / Eurasia seamless crossfade, locked to EarthBackdropProjection)
            earthBackdrop

            // Calm neutral scrim for secondary tabs & onboarding (zero GPU blur cost)
            VergePalette.canvas
                .opacity(scrimOpacity)
                .ignoresSafeArea()
                .animation(.easeOut(duration: 0.24), value: activeTab)
                .animation(.easeOut(duration: 0.24), value: engine.isActivated)
                .allowsHitTesting(false)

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

            // Signature launch reveal overlay (~0.84s clean glass V + glint)
            if showLaunchSplash {
                VergeLaunchSplashOverlay(theme: engine.theme, reduceMotion: reduceMotion) {
                    showLaunchSplash = false
                }
                .zIndex(100)
            }
        }
        .overlay(alignment: .bottom) {
            // Quiet auto-dismissing status toast docked above bottom tab bar (tightly hit-tested, never blocks screen!)
            if !showLaunchSplash, let toast = engine.toast {
                toastBanner(toast)
                    .allowsHitTesting(toast.actionTitle != nil)
                    .padding(.horizontal, 16)
                    .padding(.bottom, engine.isActivated ? 76 : 24)
                    .transition(.opacity.combined(with: .offset(y: 8)))
            }
        }
        .animation(.spring(duration: 0.34, bounce: 0), value: engine.isActivated)
        .animation(.spring(duration: 0.34, bounce: 0), value: engine.showCelebration)
        .animation(.spring(duration: 0.26, bounce: 0), value: engine.toast)
        .onChange(of: engine.showCelebration) { _, showing in
            if showing { confettiStart = Date() }
        }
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
        .fullScreenCover(isPresented: $engine.showQRScannerSheet) {
            QRScannerSheet_iOS()
                .environmentObject(engine)
                .preferredColorScheme(.dark)
        }
    }

    private var scrimOpacity: Double {
        if !engine.isActivated { return 0.62 }
        return activeTab == .home ? 0.0 : 0.94
    }

    // MARK: - Portrait Earth Backdrop (Atlantic / Eurasia synced with EarthBackdropProjection)

    private var earthBackdrop: some View {
        let isEurasia = (engine.activeGlobeProjection == .eurasia)
        return GeometryReader { geo in
            let rect = EarthBackdropProjection.imageRect(in: geo.size)
            ZStack(alignment: .bottom) {
                if let atlImg = EarthAssetCache.wideEarth {
                    Image(uiImage: atlImg)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                        .blendMode(.lighten)
                        .opacity(isEurasia ? 0.0 : 0.94)
                }

                if let asiaImg = EarthAssetCache.asiaEarth {
                    Image(uiImage: asiaImg)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: rect.width, height: rect.height)
                        .position(x: rect.midX, y: rect.midY)
                        .blendMode(.lighten)
                        .opacity(isEurasia ? 0.94 : 0.0)
                }

                // Seamless top blend from deep obsidian space covering image top edge completely
                LinearGradient(
                    colors: [VergePalette.canvas, VergePalette.canvas.opacity(0.75), .clear],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: max(geo.size.height * 0.48, rect.minY + rect.height * 0.34))
                .frame(maxHeight: .infinity, alignment: .top)

                // Soft bottom vignette under location card & tab bar (never a harsh black strip)
                LinearGradient(
                    colors: [.clear, VergePalette.canvas.opacity(0.55), VergePalette.canvas],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: max(156, geo.size.height * 0.22))
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.45), value: engine.activeGlobeProjection)
        }
        .ignoresSafeArea(.all)
        .allowsHitTesting(false)
    }

    // MARK: - Onboarding (Key or 1-Click verge:// Link Activation)

    private var onboardingView: some View {
        let l = engine.l10n
        return ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                HStack {
                    Text("v\(engine.appVersionShort)")
                        .font(.system(size: 12, weight: .medium, design: .monospaced))
                        .foregroundColor(VergePalette.textMuted)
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
                                .frame(width: 84, height: 84)
                                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                                )
                                .shadow(color: .black.opacity(0.45), radius: 16, y: 6)
                        } else {
                            Image(systemName: "checkmark.shield.fill")
                                .font(.system(size: 44, weight: .semibold))
                                .foregroundStyle(
                                    LinearGradient(colors: [engine.theme.accentLight, engine.theme.accentMain],
                                                   startPoint: .top, endPoint: .bottom)
                                )
                        }
                    }
                    .opacity(onboardingEntered || reduceMotion ? 1 : 0.01)
                    .offset(y: onboardingEntered || reduceMotion ? 0 : 6)
                    .animation(.easeOut(duration: 0.24), value: onboardingEntered)

                    VStack(spacing: 8) {
                        Text(l.welcomeTitle)
                            .font(.system(size: 23, weight: .semibold, design: .rounded))
                            .foregroundColor(VergePalette.textPrimary)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .minimumScaleFactor(0.84)
                            .fixedSize(horizontal: false, vertical: true)

                        Text(l.welcomeSubtitle)
                            .font(.system(size: 14))
                            .foregroundColor(VergePalette.textSecondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .opacity(onboardingEntered || reduceMotion ? 1 : 0.01)
                    .offset(y: onboardingEntered || reduceMotion ? 0 : 6)
                    .animation(.easeOut(duration: 0.24).delay(0.03), value: onboardingEntered)

                    VStack(spacing: 12) {
                        HStack(spacing: 8) {
                            Image(systemName: "key")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(VergePalette.textMuted)

                            // Preserve exact case so base64url verge:// links never get corrupted
                            TextField(l.keyPlaceholder, text: $keyInput)
                                .font(.system(size: 14, weight: .medium, design: .monospaced))
                                .foregroundColor(VergePalette.textPrimary)
                                .keyboardType(.asciiCapable)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .submitLabel(.go)
                                .onSubmit { tryActivateKey() }

                            Button {
                                engine.hapticSelection()
                                engine.showQRScannerSheet = true
                            } label: {
                                Image(systemName: "qrcode.viewfinder")
                                    .font(.system(size: 16, weight: .semibold))
                                    .foregroundColor(engine.theme.accentLight)
                                    .frame(width: 36, height: 36)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(VergePalette.controlHover)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                    .strokeBorder(VergePalette.hairline, lineWidth: 1)
                                            )
                                    )
                            }
                            .buttonStyle(TactileScaleStyle())
                            .accessibilityLabel(l.qrTitle)

                            Button {
                                if let clip = UIPasteboard.general.string {
                                    engine.hapticSelection()
                                    keyInput = clip.trimmingCharacters(in: .whitespacesAndNewlines)
                                    keyError = false
                                }
                            } label: {
                                Text(l.pasteKeyBtn)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundColor(VergePalette.textPrimary)
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 36)
                                    .background(
                                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            .fill(VergePalette.controlHover)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                    .strokeBorder(VergePalette.hairline, lineWidth: 1)
                                            )
                                    )
                            }
                            .buttonStyle(TactileScaleStyle())
                        }
                        .padding(.leading, 14)
                        .padding(.trailing, 8)
                        .frame(height: 52)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(VergePalette.controlFill)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(
                                            keyError ? VergePalette.danger.opacity(0.80) : VergePalette.hairlineStrong,
                                            lineWidth: 1
                                        )
                                )
                        )
                        .offset(x: shakeOffset)

                        if keyError {
                            Text(l.invalidKey)
                                .font(.system(size: 12.5))
                                .foregroundColor(VergePalette.danger)
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                                .transition(.opacity)
                        }

                        Button {
                            tryActivateKey()
                        } label: {
                            Text(l.activateBtn)
                                .font(.system(size: 15.5, weight: .semibold))
                                .foregroundColor(engine.theme.buttonForeground)
                                .frame(maxWidth: .infinity)
                                .frame(height: 52)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(
                                            LinearGradient(
                                                colors: [engine.theme.buttonTop, engine.theme.buttonBottom],
                                                startPoint: .top, endPoint: .bottom
                                            )
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                                        )
                                )
                                .shadow(color: .black.opacity(0.38), radius: 12, y: 6)
                        }
                        .buttonStyle(TactileScaleStyle())
                    }
                    .padding(.top, 4)
                    .opacity(onboardingEntered || reduceMotion ? 1 : 0.01)
                    .offset(y: onboardingEntered || reduceMotion ? 0 : 6)
                    .animation(.easeOut(duration: 0.24).delay(0.06), value: onboardingEntered)
                }
                .padding(20)
                .background(
                    RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .fill(VergePalette.surface.opacity(0.94))
                        .overlay(
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .strokeBorder(VergePalette.hairlineStrong, lineWidth: 1)
                        )
                )
                .shadow(color: .black.opacity(0.50), radius: 24, y: 12)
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

    // MARK: - Celebration Screen (AnimatedCheckmarkSeal + reduceMotion Confetti)

    private var celebrationView: some View {
        let l = engine.l10n
        return ZStack {
            ConfettiBurstView(accent: engine.theme.accentMain, startDate: confettiStart, reduceMotion: reduceMotion)

            VStack(spacing: 16) {
                AnimatedCheckmarkSeal(theme: engine.theme, reduceMotion: reduceMotion)

                VStack(spacing: 8) {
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
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundColor(engine.theme.buttonForeground)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .background(
                            Capsule()
                                .fill(LinearGradient(colors: [engine.theme.buttonTop, engine.theme.buttonBottom],
                                                     startPoint: .top, endPoint: .bottom))
                                .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
                        )
                        .shadow(color: .black.opacity(0.38), radius: 12, y: 6)
                }
                .buttonStyle(TactileScaleStyle())
                .padding(.top, 8)
            }
            .padding(24)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(VergePalette.surface.opacity(0.95))
                    .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
                        .strokeBorder(engine.theme.accentLight.opacity(0.28), lineWidth: 1))
            )
            .shadow(color: .black.opacity(0.55), radius: 28, y: 12)
            .padding(.horizontal, 20)
        }
    }

    // MARK: - Main App Scaffold (4-Tab Floating Liquid Glass Navigation)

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

    // MARK: - Tab 1: Home (Layout Shift = 0: Timer & Badges Stay Locked, CTA Never Moves Under Finger)

    private var homeTab: some View {
        let l = engine.l10n
        return GeometryReader { geo in
            let compact = geo.size.height < 760
            VStack(spacing: 0) {
                // Fixed-height top status + interactive badges slot (64pt -> zero vertical jump!)
                ZStack {
                    VStack(spacing: 8) {
                        HStack(spacing: 8) {
                            LiveStatusDot(
                                color: statusDotColor,
                                pulsing: engine.state != .disconnected,
                                reduceMotion: reduceMotion
                            )
                            Text(statusTitle)
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(VergePalette.textPrimary)
                                .contentTransition(.opacity)
                        }
                        .frame(height: 22)

                        // Fixed-height badge rail (never pushes timer or Connect button!)
                        HStack(spacing: 6) {
                        if engine.state == .connected {
                            Button {
                                engine.hapticSelection()
                                engine.showLocationSheet = true
                            } label: {
                                statusPill(
                                    icon: "shield.lefthalf.filled",
                                    text: l.badgeAllApps,
                                    highlighted: false
                                )
                            }
                            .buttonStyle(TactileScaleStyle())
                            .transition(.opacity.combined(with: .scale(scale: 0.94)))
                        }

                        if engine.customProxyEnabled && engine.hasValidCustomProxy {
                            Button {
                                engine.hapticSelection()
                                engine.showProxySheet = true
                            } label: {
                                statusPill(
                                    icon: "network.badge.shield.half.filled",
                                    text: l.proxyBadge,
                                    highlighted: true
                                )
                            }
                            .buttonStyle(TactileScaleStyle())
                            .transition(.opacity.combined(with: .scale(scale: 0.94)))
                        }
                    }
                    .frame(height: 28)
                    }

                    HStack {
                        Spacer()
                        Button {
                            engine.hapticSelection()
                            engine.showQRScannerSheet = true
                        } label: {
                            Image(systemName: "qrcode.viewfinder")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundColor(VergePalette.textSecondary)
                                .frame(width: 40, height: 40)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(VergePalette.controlFill)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(VergePalette.hairline, lineWidth: 1)
                                        )
                                )
                        }
                        .buttonStyle(TactileScaleStyle())
                        .accessibilityLabel(l.qrTitle)
                    }
                    .padding(.horizontal, 16)
                }
                .frame(height: 58, alignment: .top)
                .padding(.top, compact ? 12 : 16)
                .animation(.spring(duration: 0.28, bounce: 0), value: engine.state)

                // Always-mounted tabular Timer (quietly dimmed when disconnected -> Layout Shift = 0!)
                Text(engine.formattedTimer)
                    .font(.system(size: compact ? 34 : 38, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .tracking(1.0)
                    .foregroundColor(engine.state == .connected ? VergePalette.textPrimary : Color.white.opacity(0.14))
                    .contentTransition(.numericText())
                    .frame(height: compact ? 40 : 44)
                    .padding(.top, compact ? 4 : 8)
                    .animation(.easeOut(duration: 0.24), value: engine.state)

                // Upload | Download telemetry row (localized units, fixed 44pt height)
                speedTelemetryRow
                    .frame(height: 44)
                    .padding(.top, compact ? 6 : 8)

                // Unified channel & active SNI status pill (replaces confusing manual Wi-Fi / Mobile switcher)
                channelStatusPill
                    .padding(.horizontal, 16)
                    .padding(.top, compact ? 12 : 16)

                // Locked vertical spacing to CTA (keeps heroConnectButton dead-still in optical center!)
                Spacer(minLength: compact ? 12 : 20)

                heroConnectButton

                Spacer(minLength: compact ? 16 : 24)

                // Interactive Location Card above Tab Bar (opens server + live channel diagnostics)
                locationHeroPill
                    .padding(.horizontal, 16)
                    .padding(.bottom, 80)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }

    private var channelStatusPill: some View {
        let l = engine.l10n
        let netIcon = engine.detectedNetwork == .cellular ? "antenna.radiowaves.left.and.right" : "wifi"
        let netLabel: String = {
            if !engine.activeBindInterface.isEmpty {
                return interfacePrettyName(engine.activeBindInterface)
            }
            return engine.detectedNetwork == .cellular ? "5G/LTE" : "Wi-Fi"
        }()
        let sniTag: String? = (engine.state == .connected && !engine.activeTunnelSni.isEmpty) ? engine.activeTunnelSni : nil

        return Button {
            engine.hapticSelection()
            engine.showLocationSheet = true
        } label: {
            HStack(spacing: 7) {
                Image(systemName: netIcon)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundColor(engine.state == .connected ? engine.theme.accentLight : VergePalette.textSecondary)

                Text(netLabel)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(VergePalette.textPrimary)
                    .fixedSize(horizontal: true, vertical: false)

                Circle()
                    .fill(VergePalette.textMuted)
                    .frame(width: 3, height: 3)

                if let sniTag {
                    Text(sniTag)
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(engine.theme.accentLight)
                        .lineLimit(1)
                        .minimumScaleFactor(0.80)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Capsule().fill(engine.theme.accentMain.opacity(0.16)))
                    Text("mapdns")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(VergePalette.textSecondary)
                        .fixedSize(horizontal: true, vertical: false)
                } else {
                    Text(l.whitelistReadyBanner)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(VergePalette.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.84)
                }

                Spacer(minLength: 4)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(VergePalette.textMuted)
            }
            .padding(.horizontal, 13)
            .frame(height: 44)
            .background(
                Capsule()
                    .fill(VergePalette.surface.opacity(0.95))
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                engine.state == .connected
                                    ? engine.theme.accentLight.opacity(0.32)
                                    : VergePalette.hairlineStrong,
                                lineWidth: 1
                            )
                    )
            )
            .frame(maxWidth: 344)
        }
        .buttonStyle(TactileScaleStyle())
        .accessibilityLabel(l.diagTitle)
    }

    private func interfacePrettyName(_ raw: String) -> String {
        if raw == "en0" { return "Wi-Fi" }
        if raw.hasPrefix("pdp_ip") { return "5G/LTE" }
        return raw
    }

    private func statusPill(icon: String, text: String, highlighted: Bool) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundColor(engine.theme.accentLight)
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(highlighted ? VergePalette.textPrimary : VergePalette.textSecondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 11)
        .frame(height: 28)
        .background(
            Capsule()
                .fill(highlighted ? engine.theme.accentDark.opacity(0.28) : VergePalette.surface.opacity(0.90))
                .overlay(
                    Capsule().strokeBorder(
                        highlighted ? engine.theme.accentLight.opacity(0.40) : VergePalette.hairline,
                        lineWidth: 1
                    )
                )
        )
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
                .padding(.horizontal, 20)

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
                .font(.system(size: 13.5, weight: .medium))
                .foregroundColor(engine.state == .connected ? VergePalette.textSecondary : VergePalette.textMuted)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 11, weight: .regular))
                    .foregroundColor(VergePalette.textMuted)

                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text("\(value)")
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(engine.state == .connected ? VergePalette.textPrimary : VergePalette.textSecondary)
                        .contentTransition(.numericText())
                    Text(unit)
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(VergePalette.textMuted)
                }
            }

            if engine.state == .connected {
                MiniSparkline(values: series, tint: tint)
                    .frame(width: 40, height: 20)
                    .transition(.opacity.combined(with: .scale(scale: 0.88)))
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
                // Concentric outer bezel (inner 56 + 8pt pad each side => outer 72)
                Capsule()
                    .fill(
                        engine.state == .connected
                        ? engine.theme.accentDark.opacity(0.18)
                        : Color.white.opacity(0.05)
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                engine.state == .connected
                                    ? engine.theme.accentLight.opacity(0.32)
                                    : VergePalette.hairlineStrong,
                                lineWidth: 1
                            )
                    )
                    .frame(width: 224, height: 72)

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
                            .frame(width: 223, height: 71)
                    }
                }

                // Calibrated WCAG >= 5:1 inner capsule (neutral shadow, zero colored neon glow)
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
                            LinearGradient(colors: [Color.white.opacity(0.34), Color.white.opacity(0.06)],
                                           startPoint: .top, endPoint: .bottom),
                            lineWidth: 1
                        )
                }
                .frame(width: 208, height: 56)
                .shadow(color: .black.opacity(0.44), radius: 12, y: 6)

                HStack(spacing: 8) {
                    ZStack {
                        Image(systemName: "power")
                            .font(.system(size: 14.5, weight: .bold))
                            .scaleEffect(engine.state == .disconnected ? 1.0 : 0.25)
                            .opacity(engine.state == .disconnected ? 1.0 : 0.0)
                            .blur(radius: engine.state == .disconnected ? 0 : 4)

                        Image(systemName: "bolt.fill")
                            .font(.system(size: 14, weight: .bold))
                            .scaleEffect(engine.state == .connecting ? 1.0 : 0.25)
                            .opacity(engine.state == .connecting ? 1.0 : 0.0)
                            .blur(radius: engine.state == .connecting ? 0 : 4)

                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 15, weight: .semibold))
                            .scaleEffect(engine.state == .connected ? 1.0 : 0.25)
                            .opacity(engine.state == .connected ? 1.0 : 0.0)
                            .blur(radius: engine.state == .connected ? 0 : 4)
                    }
                    .frame(width: 18, height: 18)
                    .animation(.spring(duration: 0.30, bounce: 0), value: engine.state)

                    Text(label)
                        .font(.system(size: 16, weight: .semibold))
                        .contentTransition(.opacity)
                }
                .foregroundColor(engine.theme.buttonForeground)
            }
        }
        .buttonStyle(TactileScaleStyle())
        .onChange(of: engine.state) { _, st in
            if st == .connected { shimmerTrigger += 1 }
        }
    }

    private var locationHeroPill: some View {
        let node = engine.selectedNode
        let l = engine.l10n
        return Button {
            engine.hapticSelection()
            engine.showLocationSheet = true
        } label: {
            HStack(spacing: 12) {
                CircularFlagView(code: node.code, size: 36)

                VStack(alignment: .leading, spacing: 2) {
                    Text(node.country(engine.language))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(VergePalette.textPrimary)
                        .lineLimit(1)
                    Text(node.city(engine.language))
                        .font(.system(size: 12.5))
                        .foregroundColor(VergePalette.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 8)

                HStack(spacing: 8) {
                    SignalBarsView(bars: node.bars, accent: engine.theme.accentLight)
                    Text("\(node.pingMs) \(l.unitMs)")
                        .font(.system(size: 13, weight: .medium))
                        .monospacedDigit()
                        .foregroundColor(VergePalette.textPrimary)
                        .contentTransition(.numericText())
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(VergePalette.textMuted)
                }
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity)
            .frame(height: 60)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(VergePalette.surfaceElevated.opacity(0.92))
                    .overlay(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(VergePalette.hairlineStrong, lineWidth: 1)
                    )
            )
            .shadow(color: .black.opacity(0.42), radius: 14, y: 6)
        }
        .buttonStyle(TactileScaleStyle())
    }

    // MARK: - Tab 3: Features (3-Tier Rhythm Hierarchy + Themed VergeToggleStyle, synced with macOS v1.4.0)

    private var featuresTab: some View {
        let l = engine.l10n
        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(l.featuresTitle)
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .foregroundColor(VergePalette.textPrimary)
                    Text(l.featuresSub)
                        .font(.system(size: 13))
                        .foregroundColor(VergePalette.textSecondary)
                }
                .padding(.top, 16)

                // Live Tunnel Telemetry Strip (compact instrumental stats when connected)
                if engine.state == .connected {
                    HStack(spacing: 0) {
                        statColumn(label: l.liveStatsAds, value: "\(engine.blockedAdsCount)", tint: engine.theme.accentLight)
                        dividerLine
                        statColumn(label: l.liveStatsVpn, value: "\(engine.vpnConnsCount)", tint: VergePalette.textPrimary)
                        dividerLine
                        statColumn(label: l.liveStatsDirect, value: "\(engine.directConnsCount)", tint: VergePalette.textSecondary)
                        if engine.extensionMemoryMB > 0.1 {
                            dividerLine
                            statColumn(label: l.liveStatsRam,
                                       value: String(format: "%.1f %@", engine.extensionMemoryMB, engine.language == .ru ? "МБ" : "MB"),
                                       tint: engine.theme.accentLight)
                        }
                    }
                    .padding(.vertical, 12)
                    .background(cardBackground)
                    .transition(.opacity)
                }

                // Tier 1: Live Tunnel Switches Panel (only real runtime switches, hairline-separated)
                VStack(spacing: 0) {
                    systemSwitchRow(
                        icon: "wand.and.stars",
                        title: l.smartModeTitle,
                        desc: l.smartModeDesc,
                        badge: nil,
                        isOn: $engine.smartRouting
                    )

                    Rectangle()
                        .fill(VergePalette.hairline)
                        .frame(height: 1)
                        .padding(.horizontal, 16)

                    systemSwitchRow(
                        icon: "nosign",
                        title: l.adBlockTitle,
                        desc: l.adBlockDesc,
                        badge: (engine.state == .connected && engine.blockedAdsCount > 0) ? "\(engine.blockedAdsCount)" : nil,
                        isOn: $engine.adBlock
                    )
                }
                .background(cardBackground)

                // Tier 2: Custom Residential SOCKS5 Proxy over VPN
                let proxyFailing = engine.customProxyEnabled && engine.hasValidCustomProxy && engine.customProxyFailCount >= 2
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        featureIcon("network.badge.shield.half.filled", active: engine.customProxyEnabled && engine.hasValidCustomProxy)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 7) {
                                Text(l.proxyCardTitle)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(VergePalette.textPrimary)
                                    .lineLimit(1)
                                    .fixedSize(horizontal: true, vertical: false)
                                if proxyFailing {
                                    Text(l.proxyUnreachableTag)
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundColor(VergePalette.warning)
                                        .lineLimit(1)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(VergePalette.warning.opacity(0.16)))
                                } else {
                                    Text("SOCKS5")
                                        .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                        .foregroundColor(VergePalette.textSecondary)
                                        .lineLimit(1)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(VergePalette.controlFill))
                                }
                            }
                            Text(engine.customProxyShortSummary)
                                .font(.system(size: 12.5))
                                .foregroundColor(proxyFailing
                                                 ? VergePalette.warning
                                                 : (engine.customProxyEnabled && engine.hasValidCustomProxy
                                                    ? engine.theme.accentLight
                                                    : VergePalette.textSecondary))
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
                        .toggleStyle(VergeToggleStyle(theme: engine.theme))
                    }

                    Button {
                        engine.hapticSelection()
                        engine.showProxySheet = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 12.5, weight: .medium))
                            Text(l.proxyConfigure)
                                .font(.system(size: 13.5, weight: .semibold))
                        }
                        .foregroundColor(VergePalette.textPrimary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(VergePalette.controlHover)
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(VergePalette.hairline, lineWidth: 1))
                        )
                    }
                    .buttonStyle(TactileScaleStyle())
                }
                .padding(16)
                .background(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .fill(VergePalette.surface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 20, style: .continuous)
                                .strokeBorder(
                                    proxyFailing
                                        ? VergePalette.warning.opacity(0.45)
                                        : (engine.customProxyEnabled && engine.hasValidCustomProxy
                                           ? engine.theme.accentLight.opacity(0.36)
                                           : VergePalette.hairline),
                                    lineWidth: 1
                                )
                        )
                )

                // Tier 3: Unified Kestrel v6 Transport & DNS/IPv6 Protection (single authoritative module)
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        featureIcon("shield.lefthalf.filled.badge.checkmark", active: true)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(l.mobileBypassFeatureTitle)
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundColor(VergePalette.textPrimary)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.84)
                                if engine.state == .connected && !engine.activeTunnelSni.isEmpty {
                                    Text(engine.activeTunnelSni)
                                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                        .foregroundColor(engine.theme.accentLight)
                                        .lineLimit(1)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Capsule().fill(engine.theme.accentMain.opacity(0.18)))
                                }
                            }
                            Text(l.mobileBypassFeatureDesc)
                                .font(.system(size: 12.5))
                                .foregroundColor(VergePalette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                    }

                    Button {
                        engine.hapticSelection()
                        engine.showLocationSheet = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "waveform.path.ecg")
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundColor(engine.theme.accentLight)
                            Text(l.channelDiagnosticsBtn)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundColor(VergePalette.textPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.86)
                            Spacer(minLength: 4)
                            Text("mapdns · IPv6")
                                .font(.system(size: 11, weight: .medium, design: .monospaced))
                                .foregroundColor(VergePalette.textSecondary)
                                .fixedSize(horizontal: true, vertical: false)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundColor(VergePalette.textMuted)
                        }
                        .padding(.horizontal, 14)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(VergePalette.controlHover)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(VergePalette.hairline, lineWidth: 1)
                                )
                        )
                    }
                    .buttonStyle(TactileScaleStyle())
                }
                .padding(16)
                .background(cardBackground)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 96)
        }
    }

    private var dividerLine: some View {
        Rectangle()
            .fill(VergePalette.hairline)
            .frame(width: 1, height: 28)
    }

    private func statColumn(label: String, value: String, tint: Color) -> some View {
        VStack(spacing: 3) {
            Text(value)
                .font(.system(size: 16, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundColor(tint)
                .contentTransition(.numericText())
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(VergePalette.textMuted)
        }
        .frame(maxWidth: .infinity)
    }

    private func systemSwitchRow(icon: String, title: String, desc: String, badge: String?, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(isOn.wrappedValue ? engine.theme.accentLight : VergePalette.textSecondary)
                .frame(width: 24)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(title)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundColor(VergePalette.textPrimary)
                    if let badge {
                        Text(badge)
                            .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundColor(engine.theme.accentLight)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(engine.theme.accentMain.opacity(0.16)))
                    }
                }
                Text(desc)
                    .font(.system(size: 12))
                    .foregroundColor(VergePalette.textSecondary)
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
            .toggleStyle(VergeToggleStyle(theme: engine.theme))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }

    // MARK: - Tab 4: Settings (Language, Theme & Clean Icon, Key, Profile - Region Auto-Detected by IP)

    private var settingsTab: some View {
        let l = engine.l10n
        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(l.settingsTitle)
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .foregroundColor(VergePalette.textPrimary)
                    Text(l.settingsSub)
                        .font(.system(size: 13))
                        .foregroundColor(VergePalette.textSecondary)
                }
                .padding(.top, 16)

                // Language
                VStack(alignment: .leading, spacing: 10) {
                    Text(l.languageLabel)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(VergePalette.textSecondary)

                    HStack(spacing: 8) {
                        ForEach(AppLanguage.allCases) { lang in
                            let active = (engine.language == lang)
                            Button {
                                engine.hapticSelection()
                                withAnimation(.easeOut(duration: 0.16)) { engine.language = lang }
                            } label: {
                                Text(lang.displayName)
                                    .font(.system(size: 14, weight: active ? .semibold : .regular))
                                    .foregroundColor(active ? Color(red: 0.06, green: 0.07, blue: 0.08) : VergePalette.textPrimary)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 44)
                                    .background(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(active ? Color.white.opacity(0.95) : VergePalette.controlFill)
                                    )
                            }
                            .buttonStyle(TactileScaleStyle())
                        }
                    }
                }
                .padding(16)
                .background(cardBackground)

                // Theme + Clean Liquid Glass Home Screen Icon
                VStack(alignment: .leading, spacing: 12) {
                    Text(l.themeLabel)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(VergePalette.textSecondary)

                    HStack(spacing: 10) {
                        ForEach(AppTheme.allCases) { th in
                            let active = (engine.theme == th)
                            Button {
                                engine.hapticSelection()
                                withAnimation(.easeOut(duration: 0.18)) { engine.theme = th }
                            } label: {
                                VStack(spacing: 8) {
                                    if let img = EarthAssetCache.icon(for: th) {
                                        Image(uiImage: img)
                                            .resizable()
                                            .aspectRatio(contentMode: .fit)
                                            .frame(width: 44, height: 44)
                                            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                                            )
                                    } else {
                                        Circle()
                                            .fill(th.accentMain)
                                            .frame(width: 32, height: 32)
                                    }
                                    Text(th.name(engine.language))
                                        .font(.system(size: 12.5, weight: active ? .semibold : .medium))
                                        .foregroundColor(VergePalette.textPrimary)
                                }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(active ? th.accentDark.opacity(0.32) : VergePalette.controlFill)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(active ? th.accentLight.opacity(0.60) : Color.clear, lineWidth: 1.2)
                                        )
                                )
                            }
                            .buttonStyle(TactileScaleStyle())
                        }
                    }
                }
                .padding(16)
                .background(cardBackground)

                // Android TV QR Pairing
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Image(systemName: "tv")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundColor(engine.theme.accentLight)
                            .frame(width: 34, height: 34)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(engine.theme.accentDark.opacity(0.30))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(engine.theme.accentLight.opacity(0.32), lineWidth: 1)
                                    )
                            )

                        VStack(alignment: .leading, spacing: 2) {
                            Text(l.tvCardTitle)
                                .font(.system(size: 14.5, weight: .semibold))
                                .foregroundColor(VergePalette.textPrimary)
                            Text(l.tvCardDesc)
                                .font(.system(size: 12.5))
                                .foregroundColor(VergePalette.textSecondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Button {
                        engine.hapticImpact(.light)
                        engine.showQRScannerSheet = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: "qrcode.viewfinder")
                                .font(.system(size: 15, weight: .semibold))
                            Text(l.tvScanBtn)
                                .font(.system(size: 14.5, weight: .semibold))
                        }
                        .foregroundColor(engine.theme.buttonForeground)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [engine.theme.buttonTop, engine.theme.buttonBottom],
                                        startPoint: .top, endPoint: .bottom
                                    )
                                )
                        )
                    }
                    .buttonStyle(TactileScaleStyle())
                }
                .padding(16)
                .background(cardBackground)

                // Access Key
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(l.accessKeyLabel)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(VergePalette.textSecondary)
                        Spacer()
                        Text(l.keyActive)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(engine.theme.accentLight)
                    }

                    HStack(spacing: 8) {
                        Text(keyRevealed && !engine.activeKey.isEmpty ? engine.activeKey : "VRG-••••-••••-••••")
                            .font(.system(size: 13.5, weight: .medium, design: .monospaced))
                            .foregroundColor(VergePalette.textPrimary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Spacer()

                        Button {
                            engine.hapticSelection()
                            withAnimation(.easeOut(duration: 0.14)) { keyRevealed.toggle() }
                        } label: {
                            Image(systemName: keyRevealed ? "eye.slash" : "eye")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(VergePalette.textSecondary)
                                .frame(width: 44, height: 44)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(VergePalette.controlFill))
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
                            ZStack {
                                Image(systemName: "doc.on.doc")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundColor(VergePalette.textSecondary)
                                    .scaleEffect(keyCopied ? 0.25 : 1.0)
                                    .opacity(keyCopied ? 0.0 : 1.0)
                                    .blur(radius: keyCopied ? 4 : 0)
                                Image(systemName: "checkmark")
                                    .font(.system(size: 14, weight: .bold))
                                    .foregroundColor(engine.theme.accentLight)
                                    .scaleEffect(keyCopied ? 1.0 : 0.25)
                                    .opacity(keyCopied ? 1.0 : 0.0)
                                    .blur(radius: keyCopied ? 0 : 4)
                            }
                            .frame(width: 44, height: 44)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(VergePalette.controlFill))
                        }
                        .buttonStyle(TactileScaleStyle())
                        .accessibilityLabel(l.copyKeyHint)
                    }

                    Button {
                        engine.hapticImpact(.light)
                        engine.resetKey()
                    } label: {
                        Text(l.changeKeyBtn)
                            .font(.system(size: 14, weight: .medium))
                            .foregroundColor(VergePalette.textPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(VergePalette.controlHover)
                                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(VergePalette.hairline, lineWidth: 1))
                            )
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
                            .font(.system(size: 14, weight: .medium))
                        Text(l.reinstallProfileBtn)
                            .font(.system(size: 14, weight: .medium))
                    }
                    .foregroundColor(VergePalette.textPrimary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 48)
                    .background(cardBackground)
                }
                .buttonStyle(TactileScaleStyle())

                HStack {
                    Spacer()
                    Text("Verge \(engine.appVersionShort) iOS · Kestrel v6")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .foregroundColor(VergePalette.textMuted)
                    Spacer()
                }
                .padding(.top, 4)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 96)
        }
    }

    // MARK: - Interactive Draggable Liquid Glass 4-Tab Pill Bar (Concentric, Clamped Lens)

    private var floatingTabBar: some View {
        let l = engine.l10n
        let tabs = IOSAppTab.allCases
        let count = CGFloat(tabs.count)

        return GeometryReader { geo in
            let innerPad: CGFloat = 4
            let innerW = max(1, geo.size.width - innerPad * 2)
            let slotW = innerW / count
            let lensW = max(1, slotW - 2)
            let activeIdx = CGFloat(activeTab.rawValue)
            let halfClamped = lensW * 0.5 + (isDraggingTabBar ? 2 : 0)
            let lensCenterX: CGFloat = {
                if let dragX = tabDragNormalizedX {
                    let clamped = min(max(dragX, halfClamped), innerW - halfClamped)
                    return innerPad + clamped
                }
                return innerPad + slotW * (activeIdx + 0.5)
            }()

            ZStack(alignment: .leading) {
                // Neutral Translucent Liquid Glass pill body (outer 60, inner 52, pad 4 => concentric!)
                Capsule()
                    .fill(.ultraThinMaterial)
                    .environment(\.colorScheme, .dark)
                    .overlay(
                        Capsule()
                            .fill(VergePalette.surfaceElevated.opacity(0.62))
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(VergePalette.hairlineStrong, lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.46), radius: 18, y: 8)

                // Sliding Liquid Glass active lens (clamped smoothly inside pill bounds)
                Capsule()
                    .fill(Color.white.opacity(isDraggingTabBar ? 0.98 : 0.95))
                    .frame(width: lensW, height: 52)
                    .scaleEffect(isDraggingTabBar ? 1.03 : 1.0)
                    .position(x: lensCenterX, y: geo.size.height * 0.5)
                    .animation(.spring(duration: isDraggingTabBar ? 0.14 : 0.28, bounce: 0), value: lensCenterX)
                    .animation(.spring(duration: 0.20, bounce: 0), value: isDraggingTabBar)

                // Tab icons & labels (16pt uniform icon scale, outline idle / fill active)
                HStack(spacing: 0) {
                    ForEach(tabs) { tab in
                        let isActive = (activeTab == tab)
                        VStack(spacing: 3) {
                            Image(systemName: isActive ? tab.activeIcon : tab.icon)
                                .font(.system(size: 16, weight: isActive ? .semibold : .regular))
                            Text(tab.title(l))
                                .font(.system(size: 10.5, weight: isActive ? .semibold : .medium))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .foregroundColor(isActive ? Color(red: 0.06, green: 0.07, blue: 0.08) : VergePalette.textSecondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .contentShape(Rectangle())
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(tab.title(l))
                        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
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
                            withAnimation(.spring(duration: 0.24, bounce: 0)) {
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
                            withAnimation(.spring(duration: 0.26, bounce: 0)) {
                                activeTab = target
                            }
                        }
                        withAnimation(.spring(duration: 0.24, bounce: 0)) {
                            isDraggingTabBar = false
                            tabDragNormalizedX = nil
                        }
                    }
            )
        }
        .frame(height: 60)
    }

    // MARK: - Shared UI Helpers

    private func featureIcon(_ name: String, active: Bool = true) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(active ? engine.theme.accentMain.opacity(0.14) : VergePalette.controlFill)
                .frame(width: 36, height: 36)
            Image(systemName: name)
                .font(.system(size: 15, weight: .medium))
                .foregroundColor(active ? engine.theme.accentLight : VergePalette.textSecondary)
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
                        .foregroundColor(engine.language == lang ? Color(red: 0.06, green: 0.07, blue: 0.08) : VergePalette.textSecondary)
                        .frame(minWidth: 40, minHeight: 34)
                        .background(Capsule().fill(engine.language == lang ? Color.white.opacity(0.95) : Color.clear))
                }
            }
        }
        .padding(4)
        .background(
            Capsule()
                .fill(VergePalette.surfaceElevated.opacity(0.90))
                .overlay(Capsule().strokeBorder(VergePalette.hairline, lineWidth: 1))
        )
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
        let hasAction = (toast.actionTitle != nil && toast.actionId != nil)
        let cornerRadius: CGFloat = hasAction ? 16 : 24
        return HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(accent)
            Text(toast.message)
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(VergePalette.textPrimary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            if let actionTitle = toast.actionTitle, let actionId = toast.actionId {
                Spacer(minLength: 4)
                Button {
                    engine.handleToastAction(actionId)
                } label: {
                    Text(actionTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundColor(engine.theme.buttonForeground)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 34)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(LinearGradient(colors: [engine.theme.buttonTop, engine.theme.buttonBottom], startPoint: .top, endPoint: .bottom))
                        )
                }
                .buttonStyle(TactileScaleStyle())
                .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, hasAction ? 10 : 11)
        .background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(VergePalette.surfaceElevated.opacity(0.97))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(accent.opacity(0.36), lineWidth: 1)
                )
        )
        .shadow(color: .black.opacity(0.48), radius: 16, y: 6)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(VergePalette.surface)
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(VergePalette.hairline, lineWidth: 1)
            )
    }
}
