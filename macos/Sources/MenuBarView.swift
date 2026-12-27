import SwiftUI
import AppKit

/// Compact macOS Menu Bar Popover (top-right status item).
/// Built on the same neutral graphite ramp & concentric 4pt grid as the main app.
struct MenuBarPopoverView: View {
    @EnvironmentObject var engine: KestrelEngine
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let onOpenMainWindow: () -> Void
    let onOpenTab: (AppTab) -> Void
    let onQuit: () -> Void

    var body: some View {
        let l = engine.l10n
        VStack(alignment: .leading, spacing: 12) {
            // 1. Header: clean glass V icon, live connection status, timer & pop-out button
            HStack(spacing: 10) {
                if let iconImg = EarthAssetCache.icon(for: engine.theme) {
                    Image(nsImage: iconImg)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 28, height: 28)
                }

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        LiveStatusDot(
                            color: statusDotColor,
                            pulsing: engine.state != .disconnected,
                            reduceMotion: reduceMotion
                        )
                        Text(statusTitle)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundColor(VergePalette.textPrimary)
                    }
                    if engine.state == .connected {
                        let sniSuffix = engine.activeTunnelSni.isEmpty ? "" : " · \(engine.activeTunnelSni)"
                        Text("\(engine.formattedTimer) · \(engine.tunActive ? l.badgeTun : l.badgeProxyOnly)\(sniSuffix)")
                            .font(.system(size: 11, weight: .medium, design: .monospaced))
                            .monospacedDigit()
                            .foregroundColor(VergePalette.textSecondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.88)
                    } else {
                        Text("Verge · Kestrel v6")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundColor(VergePalette.textMuted)
                    }
                }

                Spacer(minLength: 4)

                Button {
                    onOpenMainWindow()
                } label: {
                    Image(systemName: "arrow.up.forward.square")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundColor(VergePalette.textSecondary)
                        .frame(width: 30, height: 30)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(VergePalette.controlFill)
                                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(VergePalette.hairline, lineWidth: 1))
                        )
                }
                .buttonStyle(TactileScaleStyle())
                .help(l.menuOpenWindow)
            }

            if !engine.isActivated {
                VStack(alignment: .leading, spacing: 10) {
                    Text(l.menuNeedKey)
                        .font(.system(size: 12.5))
                        .foregroundColor(VergePalette.textSecondary)

                    Button {
                        onOpenMainWindow()
                    } label: {
                        Text(l.menuOpenWindow)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundColor(engine.theme.buttonForeground)
                            .frame(maxWidth: .infinity, minHeight: 38)
                            .background(
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(LinearGradient(colors: [engine.theme.buttonTop, engine.theme.buttonBottom], startPoint: .top, endPoint: .bottom))
                            )
                    }
                    .buttonStyle(TactileScaleStyle())
                }
                .padding(12)
                .background(sectionBackground)
            } else {
                // 2. Primary Connect / Disconnect action
                Button {
                    engine.toggleConnection()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: engine.state == .connected ? "checkmark.shield.fill" : (engine.state == .connecting ? "bolt.fill" : "power"))
                            .font(.system(size: 13, weight: .semibold))
                        Text(connectButtonTitle)
                            .font(.system(size: 13.5, weight: .semibold))
                    }
                    .foregroundColor(engine.state == .connected ? VergePalette.textPrimary : engine.theme.buttonForeground)
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .fill(
                                engine.state == .connected
                                ? LinearGradient(colors: [Color.white.opacity(0.11), Color.white.opacity(0.07)], startPoint: .top, endPoint: .bottom)
                                : LinearGradient(colors: [engine.theme.buttonTop, engine.theme.buttonBottom], startPoint: .top, endPoint: .bottom)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 12)
                                    .strokeBorder(
                                        engine.state == .connected ? VergePalette.hairlineStrong : Color.white.opacity(0.22),
                                        lineWidth: 1
                                    )
                            )
                    )
                }
                .buttonStyle(TactileScaleStyle())

                // 3. Live throughput strip (only when connected)
                if engine.state == .connected {
                    HStack(spacing: 0) {
                        miniTelemetryCell(icon: "arrow.up", value: "\(engine.uploadVal) \(engine.uploadUnit)", label: l.upload)
                        Divider().frame(height: 22).background(VergePalette.hairline)
                        miniTelemetryCell(icon: "arrow.down", value: "\(engine.downloadVal) \(engine.downloadUnit)", label: l.download)
                        Divider().frame(height: 22).background(VergePalette.hairline)
                        miniTelemetryCell(icon: "nosign", value: "\(engine.blockedAdsCount)", label: l.liveStatsAds)
                    }
                    .padding(.vertical, 8)
                    .background(sectionBackground)
                }

                // 4. Current server (+ instant country chips in Promo multi-node mode)
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        CircularFlagView(code: engine.selectedNode.code, size: 28)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(engine.selectedNode.country(engine.language))
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(VergePalette.textPrimary)
                            Text(engine.selectedNode.city(engine.language))
                                .font(.system(size: 11))
                                .foregroundColor(VergePalette.textSecondary)
                        }
                        Spacer()
                        HStack(spacing: 6) {
                            SignalBarsView(bars: engine.selectedNode.bars, accent: engine.theme.accentLight)
                            Text("\(engine.selectedNode.pingMs) \(l.unitMs)")
                                .font(.system(size: 11.5, weight: .medium))
                                .monospacedDigit()
                                .foregroundColor(VergePalette.textSecondary)
                        }
                    }

                    if engine.nodes.count > 1 {
                        HStack(spacing: 6) {
                            ForEach(Array(engine.nodes.enumerated()), id: \.element.id) { idx, node in
                                let active = (idx == engine.selectedNodeIndex)
                                Button {
                                    engine.selectNode(index: idx)
                                } label: {
                                    HStack(spacing: 4) {
                                        CircularFlagView(code: node.code, size: 14)
                                        Text(node.code.rawValue)
                                            .font(.system(size: 10.5, weight: active ? .semibold : .medium, design: .monospaced))
                                            .foregroundColor(active ? VergePalette.textPrimary : VergePalette.textSecondary)
                                    }
                                    .frame(maxWidth: .infinity, minHeight: 26)
                                    .background(
                                        RoundedRectangle(cornerRadius: 7)
                                            .fill(active ? engine.theme.accentMain.opacity(0.22) : VergePalette.controlFill)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 7)
                                                    .strokeBorder(active ? engine.theme.accentLight.opacity(0.45) : Color.clear, lineWidth: 0.9)
                                            )
                                    )
                                }
                                .buttonStyle(TactileScaleStyle())
                            }
                        }
                    }
                }
                .padding(12)
                .background(sectionBackground)

                // 5. Quick mode toggles directly from macOS menu bar
                VStack(spacing: 0) {
                    quickToggleRow(
                        icon: "antenna.radiowaves.left.and.right",
                        title: engine.language == .ru ? "SNI-каскад" : "SNI Cascade",
                        badge: (engine.state == .connected && !engine.activeTunnelSni.isEmpty) ? engine.activeTunnelSni : (engine.whitelistBypass ? "Auto" : nil),
                        isOn: $engine.whitelistBypass
                    )
                    Divider().background(VergePalette.hairline).padding(.horizontal, 12)
                    quickToggleRow(
                        icon: "wand.and.stars",
                        title: engine.language == .ru ? "Умный режим РФ" : "Smart Split Mode",
                        badge: nil,
                        isOn: $engine.smartRouting
                    )
                    Divider().background(VergePalette.hairline).padding(.horizontal, 12)
                    quickToggleRow(
                        icon: "macbook.and.iphone",
                        title: engine.language == .ru ? "Все приложения" : "All Apps",
                        badge: engine.state == .connected ? (engine.tunActive ? "TUN" : l.badgeProxyOnly) : "TUN",
                        isOn: Binding(
                            get: { engine.tunMode },
                            set: { on in
                                if on && !engine.isPromoBuild && !engine.tunServiceInstalled {
                                    engine.showTunInstallPrompt = true
                                    onOpenMainWindow()
                                } else {
                                    engine.tunMode = on
                                }
                            }
                        )
                    )
                }
                .background(sectionBackground)
            }

            // 6. Quiet footer navigation & quit
            HStack(spacing: 8) {
                if engine.isActivated {
                    footerButton(icon: "gauge.with.dots.needle.67percent", title: l.tabSpeed) {
                        onOpenTab(.speed)
                    }
                    footerButton(icon: "gearshape", title: l.tabSettings) {
                        onOpenTab(.settings)
                    }
                }
                Spacer(minLength: 4)
                Button {
                    onQuit()
                } label: {
                    Text(engine.language == .ru ? "Выйти" : "Quit")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundColor(VergePalette.textSecondary)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 10)
                        .frame(height: 28)
                        .background(
                            RoundedRectangle(cornerRadius: 8)
                                .fill(VergePalette.controlFill)
                        )
                }
                .buttonStyle(TactileScaleStyle())
            }
        }
        .padding(14)
        .frame(width: 364)
        .background(VergePalette.canvas)
        .preferredColorScheme(.dark)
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

    private var connectButtonTitle: String {
        let l = engine.l10n
        switch engine.state {
        case .disconnected: return l.btnConnect
        case .connecting:   return l.btnConnecting
        case .connected:    return l.btnDisconnect
        }
    }

    private var sectionBackground: some View {
        RoundedRectangle(cornerRadius: 12)
            .fill(VergePalette.surface)
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(VergePalette.hairline, lineWidth: 1))
    }

    private func miniTelemetryCell(icon: String, value: String, label: String) -> some View {
        VStack(spacing: 2) {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundColor(VergePalette.textMuted)
                Text(value)
                    .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(VergePalette.textPrimary)
            }
            Text(label)
                .font(.system(size: 10))
                .foregroundColor(VergePalette.textMuted)
        }
        .frame(maxWidth: .infinity)
    }

    private func quickToggleRow(icon: String, title: String, badge: String?, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(isOn.wrappedValue ? engine.theme.accentLight : VergePalette.textSecondary)
                .frame(width: 18)

            Text(title)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundColor(VergePalette.textPrimary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            if let badge {
                Text(badge)
                    .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                    .foregroundColor(engine.theme.accentLight)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(engine.theme.accentMain.opacity(0.18)))
            }

            Spacer(minLength: 4)

            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(VergeToggleStyle(theme: engine.theme, compact: true))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func footerButton(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .medium))
                Text(title)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundColor(VergePalette.textSecondary)
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 8)
                    .fill(VergePalette.controlFill)
            )
        }
        .buttonStyle(TactileScaleStyle())
    }
}
