import SwiftUI
import WidgetKit
import ActivityKit
import AppIntents
import NetworkExtension

private func resolveVergeManager() async -> NETunnelProviderManager? {
    let managers = (try? await NETunnelProviderManager.loadAllFromPreferences()) ?? []
    if let exact = managers.first(where: {
        (($0.protocolConfiguration as? NETunnelProviderProtocol)?.providerBundleIdentifier ?? "")
            .hasSuffix(VergeSharedConstants.packetTunnelExtensionSuffix)
    }) {
        return exact
    }
    if let byName = managers.first(where: { $0.localizedDescription == "Verge" }) {
        return byName
    }
    return managers.first
}

private func reloadAllWidgetSurfaces() {
    WidgetCenter.shared.reloadAllTimelines()
    if #available(iOS 18.0, *) {
        ControlCenter.shared.reloadAllControls()
    }
}

// MARK: - 1-Tap AppIntent (Works from Home/Lock Screen Widget, Dynamic Island & Control Center!)

@available(iOS 17.0, *)
struct ToggleVergeIntent: AppIntent {
    static var title: LocalizedStringResource = "Переключить Verge VPN"
    static var description = IntentDescription("Включает или отключает защищённый туннель Verge")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        guard let manager = await resolveVergeManager() else { return .result() }
        let status = manager.connection.status
        if status == .connected || status == .connecting || status == .reasserting {
            manager.connection.stopVPNTunnel()
            var snap = VergeWidgetSnapshot.load()
            snap.isConnected = false
            snap.save()
        } else {
            try? manager.connection.startVPNTunnel()
            var snap = VergeWidgetSnapshot.load()
            snap.isConnected = true
            snap.connectedSince = Date().timeIntervalSince1970
            snap.save()
        }
        reloadAllWidgetSurfaces()
        return .result()
    }
}

@available(iOS 17.0, *)
struct DisconnectVergeIntent: AppIntent {
    static var title: LocalizedStringResource = "Отключить Verge"
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        if let manager = await resolveVergeManager() {
            manager.connection.stopVPNTunnel()
        }
        var snap = VergeWidgetSnapshot.load()
        snap.isConnected = false
        snap.save()
        reloadAllWidgetSurfaces()
        return .result()
    }
}

// MARK: - Home Screen & Lock Screen Widget

struct VergeWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: VergeWidgetSnapshot
}

struct VergeWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> VergeWidgetEntry {
        VergeWidgetEntry(date: Date(), snapshot: .load())
    }

    func getSnapshot(in context: Context, completion: @escaping (VergeWidgetEntry) -> Void) {
        completion(VergeWidgetEntry(date: Date(), snapshot: .load()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<VergeWidgetEntry>) -> Void) {
        Task {
            var snap = VergeWidgetSnapshot.load()
            if let manager = await resolveVergeManager() {
                let st = manager.connection.status
                snap.isConnected = (st == .connected || st == .connecting || st == .reasserting)
                if let since = manager.connection.connectedDate {
                    snap.connectedSince = since.timeIntervalSince1970
                }
            }
            let entry = VergeWidgetEntry(date: Date(), snapshot: snap)
            let next = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date().addingTimeInterval(900)
            completion(Timeline(entries: [entry], policy: .after(next)))
        }
    }
}

struct VergeStatusWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: VergeWidgetEntry

    private var theme: AppTheme {
        AppTheme(rawValue: entry.snapshot.themeRaw) ?? .emerald
    }

    private var lang: AppLanguage {
        entry.snapshot.langRaw == "EN" ? .en : .ru
    }

    private var l10n: L10n { L10n(lang: lang) }

    var body: some View {
        switch family {
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: entry.snapshot.isConnected ? "checkmark.shield.fill" : "shield")
                    .font(.system(size: 22, weight: .semibold))
            }
        case .accessoryRectangular:
            HStack(spacing: 8) {
                Image(systemName: entry.snapshot.isConnected ? "checkmark.shield.fill" : "shield")
                    .font(.system(size: 20, weight: .semibold))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Verge")
                        .font(.system(size: 13, weight: .semibold))
                    Text(entry.snapshot.isConnected
                         ? "\(entry.snapshot.serverCountry) · \(entry.snapshot.pingMs) \(l10n.unitMs)"
                         : l10n.notConnected)
                        .font(.system(size: 11))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
        case .systemMedium:
            mediumWidgetBody
        default:
            smallWidgetBody
        }
    }

    private var smallWidgetBody: some View {
        let connected = entry.snapshot.isConnected
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    Circle()
                        .fill(connected ? theme.accentLight : Color.white.opacity(0.32))
                        .frame(width: 8, height: 8)
                    Text("Verge")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .foregroundColor(VergePalette.textPrimary)
                }
                Spacer()
                Text("\(entry.snapshot.pingMs) \(l10n.unitMs)")
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .monospacedDigit()
                    .foregroundColor(VergePalette.textSecondary)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(connected ? l10n.connected : l10n.notConnected)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(VergePalette.textPrimary)
                    .lineLimit(1)
                Text("\(entry.snapshot.serverCountry), \(entry.snapshot.serverCity)")
                    .font(.system(size: 12))
                    .foregroundColor(VergePalette.textSecondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            widgetActionButton(connected: connected)
        }
        .padding(14)
        .containerBackground(for: .widget) {
            VergePalette.surface
        }
    }

    private var mediumWidgetBody: some View {
        let connected = entry.snapshot.isConnected
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(connected ? theme.accentLight : Color.white.opacity(0.32))
                        .frame(width: 8, height: 8)
                    Text("Verge")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundColor(VergePalette.textPrimary)
                    if connected && !entry.snapshot.activeSni.isEmpty {
                        Text(entry.snapshot.activeSni)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundColor(theme.accentLight)
                            .lineLimit(1)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(theme.accentMain.opacity(0.18)))
                    }
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(connected ? l10n.connected : l10n.notConnected)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(VergePalette.textPrimary)
                        .lineLimit(1)
                    Text("\(entry.snapshot.serverCountry), \(entry.snapshot.serverCity)")
                        .font(.system(size: 12.5))
                        .foregroundColor(VergePalette.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                HStack(spacing: 6) {
                    Text("\(entry.snapshot.pingMs) \(l10n.unitMs)")
                        .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundColor(VergePalette.textSecondary)
                    if entry.snapshot.customProxyActive {
                        Text("· \(l10n.proxyBadge)")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundColor(theme.accentLight)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack {
                Spacer(minLength: 0)
                widgetActionButton(connected: connected)
                    .frame(width: 124)
            }
        }
        .padding(16)
        .containerBackground(for: .widget) {
            VergePalette.surface
        }
    }

    private func widgetActionButton(connected: Bool) -> some View {
        Button(intent: ToggleVergeIntent()) {
            HStack(spacing: 6) {
                Image(systemName: connected ? "checkmark.shield.fill" : "power")
                    .font(.system(size: 12, weight: .semibold))
                Text(connected ? l10n.btnDisconnect : l10n.btnConnect)
                    .font(.system(size: 12.5, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundColor(connected ? VergePalette.textPrimary : theme.buttonForeground)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .background(
                Capsule()
                    .fill(connected
                          ? LinearGradient(colors: [Color.white.opacity(0.14), Color.white.opacity(0.08)], startPoint: .top, endPoint: .bottom)
                          : LinearGradient(colors: [theme.buttonTop, theme.buttonBottom], startPoint: .top, endPoint: .bottom))
                    .overlay(
                        Capsule().strokeBorder(
                            connected ? VergePalette.hairlineStrong : Color.white.opacity(0.22),
                            lineWidth: 1
                        )
                    )
            )
        }
        .buttonStyle(.plain)
    }
}

struct VergeStatusWidget: Widget {
    let kind: String = "VergeStatusWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: VergeWidgetProvider()) { entry in
            VergeStatusWidgetView(entry: entry)
        }
        .configurationDisplayName("Verge VPN")
        .description("Статус защиты и быстрое подключение в одно касание")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

// MARK: - Dynamic Island & Lock Screen Live Activity

@available(iOS 17.0, *)
struct VergeLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: VergeTunnelActivityAttributes.self) { context in
            let theme = AppTheme(rawValue: context.attributes.themeRaw) ?? .emerald
            let l10n = L10n(lang: context.attributes.langRaw == "EN" ? .en : .ru)

            HStack(spacing: 12) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundColor(theme.accentLight)
                    .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("Verge")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundColor(VergePalette.textPrimary)
                        if let proxy = context.state.customProxyLabel {
                            Text(proxy)
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundColor(theme.accentLight)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(theme.accentMain.opacity(0.18)))
                        } else if context.state.mobileBypassActive && !context.state.activeSni.isEmpty {
                            Text(context.state.activeSni)
                                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                .foregroundColor(theme.accentLight)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(theme.accentMain.opacity(0.18)))
                        }
                    }
                    Text("\(context.attributes.serverCountry), \(context.attributes.serverCity) · \(context.state.pingMs) \(l10n.unitMs)")
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundColor(VergePalette.textSecondary)
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 3) {
                    Text(context.state.connectedSince, style: .timer)
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(theme.accentLight)
                        .frame(minWidth: 56, alignment: .trailing)
                    Text("↓ \(context.state.downloadText)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundColor(VergePalette.textMuted)
                }
            }
            .padding(14)
            .activityBackgroundTint(VergePalette.surface)
            .activitySystemActionForegroundColor(VergePalette.textPrimary)
        } dynamicIsland: { context in
            let theme = AppTheme(rawValue: context.attributes.themeRaw) ?? .emerald
            let l10n = L10n(lang: context.attributes.langRaw == "EN" ? .en : .ru)

            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.shield.fill")
                            .foregroundColor(theme.accentLight)
                        Text("Verge")
                            .font(.system(size: 14, weight: .semibold, design: .rounded))
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.connectedSince, style: .timer)
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(theme.accentLight)
                        .frame(maxWidth: 64, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(context.attributes.serverCountry), \(context.attributes.serverCity)")
                                .font(.system(size: 13, weight: .semibold))
                            HStack(spacing: 6) {
                                Text("\(context.state.pingMs) \(l10n.unitMs)")
                                    .monospacedDigit()
                                if let proxy = context.state.customProxyLabel {
                                    Text("· \(proxy)")
                                        .foregroundColor(theme.accentLight)
                                } else if context.state.mobileBypassActive && !context.state.activeSni.isEmpty {
                                    Text("· \(context.state.activeSni)")
                                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                                        .foregroundColor(theme.accentLight)
                                }
                            }
                            .font(.system(size: 11.5))
                            .foregroundColor(VergePalette.textSecondary)
                        }
                        Spacer()
                        Button(intent: DisconnectVergeIntent()) {
                            Text(l10n.btnDisconnect)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(VergePalette.textPrimary)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule()
                                        .fill(VergePalette.controlHover)
                                        .overlay(Capsule().strokeBorder(VergePalette.hairline, lineWidth: 1))
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            } compactLeading: {
                HStack(spacing: 4) {
                    Text("V")
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundColor(VergePalette.textPrimary)
                    Circle()
                        .fill(theme.accentLight)
                        .frame(width: 6, height: 6)
                }
            } compactTrailing: {
                Text(context.state.connectedSince, style: .timer)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundColor(theme.accentLight)
                    .frame(maxWidth: 46, alignment: .trailing)
            } minimal: {
                Image(systemName: "checkmark.shield.fill")
                    .foregroundColor(theme.accentLight)
            }
        }
    }
}

// MARK: - Control Center Toggle (iOS 18+)

@available(iOS 18.0, *)
struct ToggleVergeControlIntent: SetValueIntent {
    static var title: LocalizedStringResource = "Verge VPN"
    @Parameter(title: "Защита") var value: Bool

    func perform() async throws -> some IntentResult {
        if let manager = await resolveVergeManager() {
            if value {
                try? manager.connection.startVPNTunnel()
            } else {
                manager.connection.stopVPNTunnel()
            }
            var snap = VergeWidgetSnapshot.load()
            snap.isConnected = value
            if value { snap.connectedSince = Date().timeIntervalSince1970 }
            snap.save()
        }
        reloadAllWidgetSurfaces()
        return .result()
    }
}

@available(iOS 18.0, *)
struct VergeControlValueProvider: ControlValueProvider {
    var previewValue: Bool { false }

    func currentValue() async throws -> Bool {
        if let manager = await resolveVergeManager() {
            let st = manager.connection.status
            return st == .connected || st == .connecting || st == .reasserting
        }
        return VergeWidgetSnapshot.load().isConnected
    }
}

@available(iOS 18.0, *)
struct VergeControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(
            kind: "io.verge.kestrel.control.vpn",
            provider: VergeControlValueProvider()
        ) { isOn in
            ControlWidgetToggle(
                "Verge VPN",
                isOn: isOn,
                action: ToggleVergeControlIntent()
            ) { on in
                Label(on ? "Защита активна" : "Verge",
                      systemImage: on ? "checkmark.shield.fill" : "shield")
            }
        }
        .displayName("Verge VPN")
        .description("Быстрое включение и отключение Verge в Пункте управления")
    }
}

// MARK: - Widget Extension Entry Point

@main
struct VergeWidgetsBundle: WidgetBundle {
    var body: some Widget {
        VergeStatusWidget()
        VergeLiveActivityWidget()
        if #available(iOS 18.0, *) {
            VergeControlWidget()
        }
    }
}
