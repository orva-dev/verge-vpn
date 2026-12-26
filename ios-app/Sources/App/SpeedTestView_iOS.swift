import SwiftUI

struct SpeedTestView_iOS: View {
    @EnvironmentObject var engine: VergeIOSEngine
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let cardFill = Color(red: 0.058, green: 0.078, blue: 0.068).opacity(0.90)

    var body: some View {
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

        return ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .center) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(l.speedTitle)
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                            .foregroundColor(.white)
                        HStack(spacing: 6) {
                            LiveStatusDot(
                                color: viaVerge ? engine.theme.accentLight : Color.white.opacity(0.38),
                                pulsing: viaVerge || engine.speedPhase.isRunning,
                                reduceMotion: reduceMotion
                            )
                            Text(routeText)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.white.opacity(0.84))
                        }
                    }
                    Spacer()
                }
                .padding(.top, 16)

                // Main Radial Gauge Card
                VStack(spacing: 12) {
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
                    .frame(width: 256, height: 232)

                    Button {
                        engine.toggleSpeedTest()
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: engine.speedPhase.isRunning ? "stop.fill" : (engine.speedPhase == .done ? "arrow.clockwise" : "play.fill"))
                                .font(.system(size: 13, weight: .bold))
                            Text(btnTitle)
                                .font(.system(size: 15.5, weight: .semibold))
                                .contentTransition(.opacity)
                        }
                        .foregroundColor(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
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
                        .shadow(color: engine.speedPhase.isRunning ? .clear : engine.theme.accentMain.opacity(0.28), radius: 14, y: 5)
                    }
                    .buttonStyle(TactileScaleStyle())
                }
                .padding(20)
                .frame(maxWidth: .infinity)
                .background(cardBackground)

                // 3 Metric Cards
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

                // Human-readable verdict
                HStack(spacing: 10) {
                    Image(systemName: engine.speedPhase == .done ? "checkmark.circle.fill" : "sparkles")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundColor(engine.speedPhase == .done ? engine.theme.accentLight : .white.opacity(0.45))
                    Text(speedVerdictText)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(.white.opacity(engine.speedPhase == .done ? 0.90 : 0.54))
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                }
                .padding(16)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(engine.speedPhase == .done ? engine.theme.accentDark.opacity(0.26) : Color.white.opacity(0.05))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(engine.speedPhase == .done ? engine.theme.accentLight.opacity(0.36) : Color.white.opacity(0.08), lineWidth: 1)
                        )
                )
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 108)
        }
    }

    private func formatMbpsValue(_ v: Double?) -> String {
        guard let v else { return "—" }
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
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(isActive ? engine.theme.accentMain.opacity(0.24) : Color.white.opacity(0.06))
                    .frame(width: 44, height: 44)
                Image(systemName: icon)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(isActive ? engine.theme.accentLight : .white.opacity(0.76))
            }

            VStack(alignment: .leading, spacing: 2) {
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
                    .frame(width: 84, height: 28)
                    .transition(.opacity)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(isActive ? engine.theme.accentDark.opacity(0.28) : cardFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(
                            isActive ? engine.theme.accentLight.opacity(0.62) : Color.white.opacity(0.09),
                            lineWidth: isActive ? 1.3 : 1.0
                        )
                )
        )
        .animation(.easeOut(duration: 0.2), value: isActive)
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
    }
}
