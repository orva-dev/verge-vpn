import SwiftUI

/// Single-screen zero-scroll iPhone Speed Test view (fits 375x812 Mini to 430x932 Pro Max cleanly)
struct SpeedTestView_iOS: View {
    @EnvironmentObject var engine: VergeIOSEngine
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let cardFill = Color(red: 0.058, green: 0.078, blue: 0.068).opacity(0.88)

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

        return GeometryReader { geo in
            let compact = geo.size.height < 760
            let gaugeSize: CGFloat = compact ? 196 : 226

            VStack(spacing: compact ? 10 : 14) {
                // Header + live route pill
                HStack(alignment: .center, spacing: 10) {
                    Text(l.speedTitle)
                        .font(.system(size: compact ? 24 : 26, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    HStack(spacing: 6) {
                        LiveStatusDot(
                            color: viaVerge ? engine.theme.accentLight : Color.white.opacity(0.38),
                            pulsing: viaVerge || engine.speedPhase.isRunning,
                            reduceMotion: reduceMotion
                        )
                        Text(routeText)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(.white.opacity(0.86))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        Capsule()
                            .fill(Color.white.opacity(0.07))
                            .overlay(Capsule().strokeBorder(
                                viaVerge ? engine.theme.accentLight.opacity(0.38) : Color.white.opacity(0.10),
                                lineWidth: 1
                            ))
                    )
                }
                .padding(.top, compact ? 10 : 14)

                // Centerpiece Radial Gauge Card (no wasted dead space)
                VStack(spacing: compact ? 8 : 12) {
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
                    .frame(width: gaugeSize, height: gaugeSize * 0.90)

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
                        .frame(height: 48)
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
                .padding(.horizontal, 18)
                .padding(.vertical, compact ? 14 : 18)
                .frame(maxWidth: .infinity)
                .background(cardBackground)

                // Compact 3-Column Bento Metrics (Ping | Download | Upload)
                HStack(spacing: 10) {
                    bentoMetricTile(
                        icon: "waveform.path.ecg",
                        title: l.speedPingLabel,
                        valueText: engine.speedPingMs.map { "\($0)" } ?? "—",
                        unit: engine.speedPingMs != nil ? l.speedUnitMs : " ",
                        isActive: engine.speedPhase == .ping,
                        samples: [],
                        tint: engine.theme.accentLight
                    )

                    bentoMetricTile(
                        icon: "arrow.down",
                        title: l.speedDownLabel,
                        valueText: formatMbpsValue(engine.speedDownMbps),
                        unit: engine.speedDownMbps != nil ? l.speedUnitMbps : " ",
                        isActive: engine.speedPhase == .download,
                        samples: engine.speedDownSamples,
                        tint: engine.theme.accentMain
                    )

                    bentoMetricTile(
                        icon: "arrow.up",
                        title: l.speedUpLabel,
                        valueText: formatMbpsValue(engine.speedUpMbps),
                        unit: engine.speedUpMbps != nil ? l.speedUnitMbps : " ",
                        isActive: engine.speedPhase == .upload,
                        samples: engine.speedUpSamples,
                        tint: engine.theme.accentLight
                    )
                }

                // Compact Verdict Pill
                HStack(spacing: 9) {
                    Image(systemName: engine.speedPhase == .done ? "checkmark.circle.fill" : "sparkles")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(engine.speedPhase == .done ? engine.theme.accentLight : .white.opacity(0.45))
                    Text(speedVerdictText)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundColor(.white.opacity(engine.speedPhase == .done ? 0.90 : 0.56))
                        .lineLimit(2)
                        .minimumScaleFactor(0.88)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, compact ? 10 : 12)
                .background(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(engine.speedPhase == .done ? engine.theme.accentDark.opacity(0.26) : Color.white.opacity(0.05))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(engine.speedPhase == .done ? engine.theme.accentLight.opacity(0.36) : Color.white.opacity(0.08), lineWidth: 1)
                        )
                )

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 86)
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

    private func bentoMetricTile(icon: String, title: String, valueText: String, unit: String,
                                 isActive: Bool, samples: [Double], tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundColor(isActive ? engine.theme.accentLight : .white.opacity(0.65))
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(.white.opacity(0.54))
                    .lineLimit(1)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(valueText)
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .contentTransition(.numericText())
                Text(unit)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundColor(.white.opacity(0.48))
            }

            if samples.count > 1 {
                MiniSparkline(values: samples, tint: tint)
                    .frame(height: 18)
            } else {
                Spacer().frame(height: 18)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(isActive ? engine.theme.accentDark.opacity(0.28) : cardFill)
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(
                            isActive ? engine.theme.accentLight.opacity(0.62) : Color.white.opacity(0.09),
                            lineWidth: isActive ? 1.3 : 1.0
                        )
                )
        )
        .animation(.easeOut(duration: 0.2), value: isActive)
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(cardFill)
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(
                        LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0.04)],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 1
                    )
            )
    }
}
