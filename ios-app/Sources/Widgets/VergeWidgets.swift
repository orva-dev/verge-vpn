import SwiftUI
import WidgetKit
import ActivityKit
import AppIntents
import NetworkExtension

// MARK: - 1-Tap AppIntent (Works from Home/Lock Screen Widget, Dynamic Island & Control Center!)

@available(iOS 17.0, *)
struct ToggleVergeIntent: AppIntent {
    static var title: LocalizedStringResource = "Переключить Verge VPN"
    static var description = IntentDescription("Включает или отключает защищённый туннель Verge")
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        let managers = (try? await NETunnelProviderManager.loadAllFromPreferences()) ?? []
        guard let manager = managers.first else { return .result() }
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
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

@available(iOS 17.0, *)
struct DisconnectVergeIntent: AppIntent {
    static var title: LocalizedStringResource = "Отключить Verge"
    static var openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult {
        let managers = (try? await NETunnelProviderManager.loadAllFromPreferences()) ?? []
        managers.first?.connection.stopVPNTunnel()
        var snap = VergeWidgetSnapshot.load()
        snap.isConnected = false
        snap.save()
        WidgetCenter.shared.reloadAllTimelines()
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
        let entry = VergeWidgetEntry(date: Date(), snapshot: .load())
        let next = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date().addingTimeInterval(900)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }
}

struct VergeStatusWidgetView: View {
    @Environment(\.widgetFamily) var family
    let entry: VergeWidgetEntry

    private var theme: AppTheme {
        AppTheme(rawValue: entry.snapshot.themeRaw) ?? .emerald
    }

    private var isRu: Bool {
        entry.snapshot.langRaw != "EN"
    }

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
                        .font(.system(size: 13, weight: .bold))
                    Text(entry.snapshot.isConnected
                         ? "\(entry.snapshot.serverCountry) · \(entry.snapshot.pingMs) ms"
                         : (isRu ? "Не подключён" : "Not Connected"))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        default:
            systemWidgetBody
        }
    }

    private var systemWidgetBody: some View {
        let connected = entry.snapshot.isConnected
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                HStack(spacing: 6) {
                    Circle()
                        .fill(connected ? theme.accentLight : Color.white.opacity(0.32))
                        .frame(width: 8, height: 8)
                    Text("Verge")
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .foregroundColor(.white)
                }
                Spacer()
                Text("\(entry.snapshot.pingMs) ms")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white.opacity(0.58))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(connected ? (isRu ? "Защита активна" : "Protected") : (isRu ? "Не подключён" : "Disconnected"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(.white)
                Text("\(entry.snapshot.serverCountry), \(entry.snapshot.serverCity)")
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.58))
                    .lineLimit(1)
            }

            Spacer(minLength: 0)

            Button(intent: ToggleVergeIntent()) {
                HStack(spacing: 6) {
                    Image(systemName: connected ? "checkmark.shield.fill" : "power")
                        .font(.system(size: 12, weight: .bold))
                    Text(connected ? (isRu ? "Отключить" : "Disconnect") : (isRu ? "Подключить" : "Connect"))
                        .font(.system(size: 12.5, weight: .semibold))
                }
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .frame(height: 36)
                .background(
                    Capsule()
                        .fill(connected
                              ? LinearGradient(colors: [Color.white.opacity(0.16), Color.white.opacity(0.10)], startPoint: .top, endPoint: .bottom)
                              : LinearGradient(colors: [theme.accentLight, theme.accentDark], startPoint: .top, endPoint: .bottom))
                )
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .containerBackground(for: .widget) {
            Color(red: 0.035, green: 0.050, blue: 0.043)
        }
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
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(theme.accentMain.opacity(0.22))
                        .frame(width: 40, height: 40)
                    Image(systemName: "checkmark.shield.fill")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundColor(theme.accentLight)
                }

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("Verge")
                            .font(.system(size: 15, weight: .bold, design: .rounded))
                            .foregroundColor(.white)
                        if let proxy = context.state.customProxyLabel {
                            Text(proxy)
                                .font(.system(size: 10, weight: .bold))
                                .foregroundColor(theme.accentLight)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(theme.accentMain.opacity(0.22)))
                        }
                    }
                    Text("\(context.attributes.serverCountry), \(context.attributes.serverCity) · \(context.state.pingMs) ms")
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.65))
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 3) {
                    Text(context.state.connectedSince, style: .timer)
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(theme.accentLight)
                        .frame(minWidth: 56, alignment: .trailing)
                    Text("↓ \(context.state.downloadText)")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundColor(.white.opacity(0.55))
                }
            }
            .padding(14)
            .activityBackgroundTint(Color(red: 0.04, green: 0.055, blue: 0.048))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let theme = AppTheme(rawValue: context.attributes.themeRaw) ?? .emerald
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.shield.fill")
                            .foregroundColor(theme.accentLight)
                        Text("Verge")
                            .font(.system(size: 14, weight: .bold, design: .rounded))
                    }
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.connectedSince, style: .timer)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(theme.accentLight)
                        .frame(maxWidth: 64, alignment: .trailing)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(context.attributes.serverCountry), \(context.attributes.serverCity)")
                                .font(.system(size: 13, weight: .semibold))
                            HStack(spacing: 8) {
                                Text("\(context.state.pingMs) ms")
                                if let proxy = context.state.customProxyLabel {
                                    Text("· \(proxy)")
                                        .foregroundColor(theme.accentLight)
                                }
                            }
                            .font(.system(size: 11.5))
                            .foregroundColor(.white.opacity(0.65))
                        }
                        Spacer()
                        Button(intent: DisconnectVergeIntent()) {
                            Text("Отключить")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(Capsule().fill(Color.white.opacity(0.16)))
                        }
                        .buttonStyle(.plain)
                    }
                }
            } compactLeading: {
                HStack(spacing: 4) {
                    Text("V")
                        .font(.system(size: 13, weight: .black, design: .rounded))
                        .foregroundColor(.white)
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
        let managers = (try? await NETunnelProviderManager.loadAllFromPreferences()) ?? []
        if let manager = managers.first {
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
        WidgetCenter.shared.reloadAllTimelines()
        return .result()
    }
}

@available(iOS 18.0, *)
struct VergeControlWidget: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "io.verge.kestrel.control.vpn") {
            ControlWidgetToggle(
                "Verge VPN",
                isOn: VergeWidgetSnapshot.load().isConnected,
                action: ToggleVergeControlIntent()
            ) { isOn in
                Label(isOn ? "Защита активна" : "Verge",
                      systemImage: isOn ? "checkmark.shield.fill" : "shield")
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
