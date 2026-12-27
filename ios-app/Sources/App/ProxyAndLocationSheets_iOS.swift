import SwiftUI
import UIKit

// MARK: - Custom Residential SOCKS5 Proxy Sheet (iPhone Native, VergePalette + Keyboard Done Bar)

struct CustomProxySheet_iOS: View {
    @EnvironmentObject var engine: VergeIOSEngine
    @Environment(\.dismiss) private var dismiss

    private enum Field: Hashable {
        case quick, host, port, user, pass
    }

    @FocusState private var focusedField: Field?
    @State private var draftQuickPaste: String = ""
    @State private var draftHost: String = ""
    @State private var draftPort: String = ""
    @State private var draftUser: String = ""
    @State private var draftPass: String = ""
    @State private var draftMode: CustomProxyMode = .ai
    @State private var draftShowPass: Bool = false
    @State private var draftError: String? = nil

    var body: some View {
        let l = engine.l10n
        return NavigationStack {
            ZStack {
                VergePalette.canvas.ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(l.proxySheetSub)
                            .font(.system(size: 13.5))
                            .foregroundColor(VergePalette.textSecondary)

                        // Quick Paste row with 1-tap Clipboard button
                        VStack(alignment: .leading, spacing: 6) {
                            Text(l.proxyQuickPaste)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(VergePalette.textSecondary)

                            HStack(spacing: 8) {
                                Image(systemName: "doc.on.clipboard")
                                    .font(.system(size: 14, weight: .medium))
                                    .foregroundColor(VergePalette.textMuted)
                                TextField(l.proxyQuickHint, text: $draftQuickPaste)
                                    .font(.system(size: 13, design: .monospaced))
                                    .foregroundColor(VergePalette.textPrimary)
                                    .autocorrectionDisabled()
                                    .textInputAutocapitalization(.never)
                                    .focused($focusedField, equals: .quick)
                                    .onChange(of: draftQuickPaste) { _, val in
                                        applyQuickPaste(val)
                                    }

                                Button {
                                    if let clip = UIPasteboard.general.string {
                                        engine.hapticSelection()
                                        draftQuickPaste = clip.trimmingCharacters(in: .whitespacesAndNewlines)
                                        applyQuickPaste(draftQuickPaste)
                                    }
                                } label: {
                                    Text(l.proxyPasteBtn)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundColor(engine.theme.buttonForeground)
                                        .padding(.horizontal, 12)
                                        .frame(minHeight: 34)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(LinearGradient(colors: [engine.theme.buttonTop, engine.theme.buttonBottom],
                                                                     startPoint: .top, endPoint: .bottom))
                                        )
                                }
                                .buttonStyle(TactileScaleStyle())
                            }
                            .padding(.leading, 12)
                            .padding(.trailing, 7)
                            .frame(height: 48)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(VergePalette.controlFill)
                                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(engine.theme.accentLight.opacity(0.28), lineWidth: 1))
                            )
                        }

                        // Host + Port
                        HStack(spacing: 10) {
                            fieldBox(label: l.proxyHostLabel, placeholder: "203.0.113.42", text: $draftHost, keyboard: .asciiCapable, field: .host)
                            fieldBox(label: l.proxyPortLabel, placeholder: "50101", text: $draftPort, keyboard: .numberPad, field: .port)
                                .frame(width: 108)
                        }

                        // User + Password
                        fieldBox(label: l.proxyUserLabel, placeholder: "username", text: $draftUser, keyboard: .asciiCapable, field: .user)

                        VStack(alignment: .leading, spacing: 6) {
                            Text(l.proxyPassLabel)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(VergePalette.textSecondary)
                            HStack(spacing: 8) {
                                Group {
                                    if draftShowPass {
                                        TextField("••••••••", text: $draftPass)
                                    } else {
                                        SecureField("••••••••", text: $draftPass)
                                    }
                                }
                                .font(.system(size: 14, design: .monospaced))
                                .foregroundColor(VergePalette.textPrimary)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                                .focused($focusedField, equals: .pass)

                                Button {
                                    draftShowPass.toggle()
                                } label: {
                                    Image(systemName: draftShowPass ? "eye.slash" : "eye")
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundColor(VergePalette.textSecondary)
                                        .frame(width: 44, height: 44)
                                }
                            }
                            .padding(.leading, 14)
                            .padding(.trailing, 4)
                            .frame(height: 48)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(VergePalette.controlFill)
                                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(VergePalette.hairline, lineWidth: 1))
                            )
                        }

                        // Routing Scope
                        VStack(alignment: .leading, spacing: 8) {
                            Text(l.proxyModeLabel)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(VergePalette.textSecondary)

                            VStack(spacing: 8) {
                                modeTile(mode: .ai,  icon: "cpu",   title: l.proxyModeAi, desc: l.proxyModeAiDesc)
                                modeTile(mode: .all, icon: "globe", title: l.proxyModeAll, desc: l.proxyModeAllDesc)
                            }
                        }

                        // Test Proxy Button & Live Status
                        VStack(alignment: .leading, spacing: 8) {
                            Button {
                                focusedField = nil
                                engine.hapticImpact(.light)
                                engine.testCustomProxy(host: draftHost, port: draftPort, user: draftUser, pass: draftPass)
                            } label: {
                                HStack(spacing: 8) {
                                    if engine.proxyCheckState == .testing {
                                        ProgressView()
                                            .tint(VergePalette.textPrimary)
                                            .scaleEffect(0.85)
                                    } else {
                                        Image(systemName: "bolt.horizontal")
                                            .font(.system(size: 14, weight: .medium))
                                    }
                                    Text(engine.proxyCheckState == .testing ? l.proxyTesting : l.proxyTestBtn)
                                        .font(.system(size: 14, weight: .semibold))
                                }
                                .foregroundColor(VergePalette.textPrimary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 46)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(VergePalette.controlHover)
                                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(VergePalette.hairlineStrong, lineWidth: 1))
                                )
                            }
                            .buttonStyle(TactileScaleStyle())
                            .disabled(engine.proxyCheckState == .testing)

                            proxyResultView
                        }

                        if let err = draftError {
                            Text(err)
                                .font(.system(size: 12.5))
                                .foregroundColor(VergePalette.danger)
                        }

                        // Save & Clear Actions
                        VStack(spacing: 10) {
                            Button {
                                focusedField = nil
                                let h = draftHost.trimmingCharacters(in: .whitespacesAndNewlines)
                                let p = Int(draftPort.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
                                guard !h.isEmpty && p >= 1 && p <= 65535 else {
                                    draftError = l.proxyInvalidHint
                                    engine.hapticNotification(.error)
                                    return
                                }
                                draftError = nil
                                engine.saveCustomProxy(host: h, port: "\(p)", user: draftUser, pass: draftPass, mode: draftMode, enable: true)
                                dismiss()
                            } label: {
                                Text(l.proxySaveBtn)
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
                            }
                            .buttonStyle(TactileScaleStyle())

                            if engine.hasValidCustomProxy {
                                Button {
                                    focusedField = nil
                                    engine.hapticImpact(.light)
                                    engine.clearCustomProxy()
                                    dismiss()
                                } label: {
                                    Text(l.proxyClearBtn)
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundColor(VergePalette.danger)
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 44)
                                        .background(Capsule().fill(VergePalette.danger.opacity(0.12)))
                                }
                                .buttonStyle(TactileScaleStyle())
                            }
                        }
                        .padding(.top, 4)
                    }
                    .padding(16)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle(l.proxyTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(l.proxyCancelBtn) { dismiss() }
                        .foregroundColor(VergePalette.textSecondary)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button(l.keyboardDoneBtn) {
                        focusedField = nil
                    }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(engine.theme.accentLight)
                }
            }
        }
        .onAppear {
            draftHost = engine.customProxyHost
            draftPort = engine.customProxyPort
            draftUser = engine.customProxyUser
            draftPass = engine.customProxyPass
            draftMode = engine.customProxyMode
            draftError = nil
        }
    }

    private func applyQuickPaste(_ text: String) {
        if let parsed = CustomProxyParser.parse(text) {
            withAnimation(.easeOut(duration: 0.16)) {
                draftHost = parsed.host
                draftPort = parsed.port
                draftUser = parsed.user
                draftPass = parsed.pass
                draftError = nil
            }
        }
    }

    private func fieldBox(label: String, placeholder: String, text: Binding<String>, keyboard: UIKeyboardType, field: Field) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(VergePalette.textSecondary)
            TextField(placeholder, text: text)
                .font(.system(size: 14, design: .monospaced))
                .foregroundColor(VergePalette.textPrimary)
                .keyboardType(keyboard)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($focusedField, equals: field)
                .padding(.horizontal, 14)
                .frame(height: 48)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(VergePalette.controlFill)
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(VergePalette.hairline, lineWidth: 1))
                )
        }
    }

    private func modeTile(mode: CustomProxyMode, icon: String, title: String, desc: String) -> some View {
        let active = (draftMode == mode)
        return Button {
            engine.hapticSelection()
            withAnimation(.easeOut(duration: 0.16)) { draftMode = mode }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(active ? engine.theme.accentLight : VergePalette.textSecondary)
                    .frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(active ? engine.theme.accentMain.opacity(0.16) : VergePalette.controlFill))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(VergePalette.textPrimary)
                    Text(desc)
                        .font(.system(size: 12))
                        .foregroundColor(VergePalette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: active ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18))
                    .foregroundColor(active ? engine.theme.accentLight : VergePalette.textMuted)
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(active ? VergePalette.surfaceElevated : VergePalette.surface)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(active ? engine.theme.accentLight.opacity(0.55) : VergePalette.hairline, lineWidth: 1))
            )
        }
        .buttonStyle(TactileScaleStyle())
    }

    @ViewBuilder
    private var proxyResultView: some View {
        switch engine.proxyCheckState {
        case .idle, .testing:
            EmptyView()
        case .success(let ip, let country, let city, let isp, let pingMs):
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundColor(engine.theme.accentLight)
                Text("\(country)\(city.isEmpty ? "" : ", \(city)") · \(isp) · \(ip) · \(pingMs) \(engine.l10n.unitMs)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(VergePalette.textPrimary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(engine.theme.accentDark.opacity(0.28)))
        case .failed(let msg):
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13.5))
                    .foregroundColor(VergePalette.danger)
                Text(msg)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(VergePalette.danger)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(VergePalette.danger.opacity(0.12)))
        }
    }
}

// MARK: - Server Location & Live Channel Diagnostics Sheet (VergePalette)

struct LocationDetailSheet_iOS: View {
    @EnvironmentObject var engine: VergeIOSEngine
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let l = engine.l10n
        let node = engine.selectedNode
        let samples = engine.pingHistory.isEmpty ? [node.pingMs] : engine.pingHistory
        let minP = samples.min() ?? node.pingMs
        let avgP = samples.reduce(0, +) / max(1, samples.count)

        return NavigationStack {
            ZStack {
                VergePalette.canvas.ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        // Primary Node Card + Ping Stability Chart
                        VStack(spacing: 14) {
                            HStack(spacing: 12) {
                                CircularFlagView(code: node.code, size: 44)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(node.country(engine.language)), \(node.city(engine.language))")
                                        .font(.system(size: 16.5, weight: .semibold))
                                        .foregroundColor(VergePalette.textPrimary)
                                    Text(l.heroEncryptedCh)
                                        .font(.system(size: 12.5))
                                        .foregroundColor(VergePalette.textSecondary)
                                }
                                Spacer()
                                HStack(alignment: .firstTextBaseline, spacing: 3) {
                                    Text("\(node.pingMs)")
                                        .font(.system(size: 24, weight: .semibold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundColor(VergePalette.textPrimary)
                                    Text(l.unitMs)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundColor(VergePalette.textSecondary)
                                }
                            }

                            VStack(alignment: .leading, spacing: 8) {
                                Text(l.heroPingHistory)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundColor(VergePalette.textSecondary)

                                HStack(spacing: 0) {
                                    pingMini(l.heroPingMin, "\(minP) \(l.unitMs)")
                                    Spacer(minLength: 8)
                                    pingMini(l.heroPingAvg, "\(avgP) \(l.unitMs)")
                                    Spacer(minLength: 8)
                                    pingMini(l.heroPingNow, "\(node.pingMs) \(l.unitMs)", highlight: true)
                                }

                                PingHistoryChart(samples: samples, tint: engine.theme.accentLight)
                                    .frame(height: 84)
                            }
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(Color.white.opacity(0.03))
                                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(VergePalette.hairline, lineWidth: 1))
                            )
                        }
                        .padding(16)
                        .background(cardBackground)

                        // Live Channel Diagnostics & Whitelist SNI Selector
                        channelDiagnosticsCard

                        // Active Route Pipeline
                        VStack(alignment: .leading, spacing: 10) {
                            Text(l.heroRouteTitle)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundColor(VergePalette.textSecondary)

                            routeRow(icon: "location", title: engine.originRegion.title(engine.language), sub: l.originPrefix, active: true)
                            routeRow(icon: "lock.shield", title: "\(node.country(engine.language)), \(node.city(engine.language))", sub: l.heroEncryptedCh, active: engine.state == .connected)

                            if engine.customProxyEnabled && engine.hasValidCustomProxy {
                                routeRow(icon: "network.badge.shield.half.filled",
                                         title: engine.customProxyHost,
                                         sub: engine.customProxyMode == .all ? l.proxyModeAll : l.proxyModeAi,
                                         active: true)
                            } else {
                                routeRow(icon: "globe",
                                         title: engine.smartRouting ? l.heroDirectRu : l.heroEncryptedCh,
                                         sub: engine.smartRouting ? "Smart Split RU" : "Direct",
                                         active: engine.smartRouting)
                            }
                        }
                        .padding(16)
                        .background(cardBackground)
                    }
                    .padding(16)
                }
            }
            .navigationTitle(l.locationsTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        engine.hapticSelection()
                        engine.measureRealPings()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "arrow.clockwise")
                            Text(l.refreshPing)
                        }
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundColor(engine.theme.accentLight)
                    }
                    .disabled(engine.isRefreshingPings)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(VergePalette.textSecondary)
                    }
                }
            }
        }
    }

    private var channelDiagnosticsCard: some View {
        let l = engine.l10n
        let ifaceValue: String = {
            if !engine.activeBindInterface.isEmpty {
                let kind = engine.activeBindInterface.hasPrefix("pdp_ip") ? "5G/LTE" : "Wi-Fi"
                return "\(kind) (\(engine.activeBindInterface))"
            }
            return engine.detectedNetwork == .cellular ? "5G/LTE" : "Wi-Fi"
        }()
        let sniValue: String = {
            if engine.state == .connected && !engine.activeTunnelSni.isEmpty {
                return engine.activeTunnelSni
            }
            if engine.isMobileBypassEffective {
                return engine.mobileWhitelistSni.isEmpty ? l.diagSniAuto : engine.mobileWhitelistSni
            }
            return engine.selectedNode.sni
        }()
        let dnsValue = "mapdns · IPv6"
        let ramUnit = engine.language == .ru ? "МБ" : "MB"
        let ramText: String = engine.state == .connected && engine.extensionMemoryMB > 0.1
            ? String(format: "%.1f / 50 %@", engine.extensionMemoryMB, ramUnit)
            : "--"
        let ramFraction = min(1.0, max(0.0, engine.extensionMemoryMB / 50.0))

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(l.diagTitle)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundColor(VergePalette.textSecondary)
                Spacer()
                if engine.state == .connected {
                    Text("\(l.diagPoolReady): \(engine.tunnelPoolReady)/4")
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .monospacedDigit()
                        .foregroundColor(engine.tunnelPoolReady > 0 ? engine.theme.accentLight : VergePalette.warning)
                }
            }

            // 2x2 instrumental readout with hairline dividers
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    diagCell(label: l.diagInterface, value: ifaceValue)
                    Rectangle().fill(VergePalette.hairline).frame(width: 1, height: 40)
                    diagCell(label: l.diagActiveSni, value: sniValue, mono: true, highlight: engine.isMobileBypassEffective)
                }
                Rectangle().fill(VergePalette.hairline).frame(height: 1)
                HStack(spacing: 0) {
                    diagCell(label: l.diagDnsMode, value: dnsValue, mono: true)
                    Rectangle().fill(VergePalette.hairline).frame(width: 1, height: 40)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(l.diagMemory)
                            .font(.system(size: 10.5))
                            .foregroundColor(VergePalette.textMuted)
                        Text(ramText)
                            .font(.system(size: 12.5, weight: .semibold, design: .monospaced))
                            .monospacedDigit()
                            .foregroundColor(VergePalette.textPrimary)
                            .lineLimit(1)
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.white.opacity(0.08))
                                Capsule()
                                    .fill(ramFraction > 0.65 ? VergePalette.warning : engine.theme.accentLight)
                                    .frame(width: g.size.width * CGFloat(ramFraction))
                            }
                        }
                        .frame(height: 3)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white.opacity(0.03))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(VergePalette.hairline, lineWidth: 1))
            )

            // Preferred Whitelist SNI selector (Auto + 6 Russian whitelist domains)
            VStack(alignment: .leading, spacing: 8) {
                Text(l.diagSniPrefTitle)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(VergePalette.textSecondary)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        sniChip(title: l.diagSniAuto, value: "")
                        ForEach(VergeSharedConstants.whitelistSniPresets, id: \.self) { domain in
                            sniChip(title: domain, value: domain)
                        }
                    }
                }
            }

            if engine.state == .connected {
                Button {
                    engine.resetTunnelPool()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 13, weight: .medium))
                        Text(l.diagResetPoolBtn)
                            .font(.system(size: 13.5, weight: .medium))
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
        }
        .padding(16)
        .background(cardBackground)
    }

    private func diagCell(label: String, value: String, mono: Bool = false, highlight: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label)
                .font(.system(size: 10.5))
                .foregroundColor(VergePalette.textMuted)
            Text(value)
                .font(mono ? .system(size: 12.5, weight: .semibold, design: .monospaced) : .system(size: 12.5, weight: .semibold))
                .foregroundColor(highlight ? engine.theme.accentLight : VergePalette.textPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func sniChip(title: String, value: String) -> some View {
        let active = (engine.mobileWhitelistSni == value)
        return Button {
            engine.hapticSelection()
            withAnimation(.easeOut(duration: 0.16)) {
                engine.mobileWhitelistSni = value
            }
        } label: {
            Text(title)
                .font(.system(size: 12, weight: active ? .semibold : .medium, design: value.isEmpty ? .default : .monospaced))
                .foregroundColor(active ? Color(red: 0.06, green: 0.07, blue: 0.08) : VergePalette.textSecondary)
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .background(
                    Capsule()
                        .fill(active ? Color.white.opacity(0.95) : VergePalette.controlFill)
                        .overlay(Capsule().strokeBorder(active ? Color.clear : VergePalette.hairline, lineWidth: 1))
                )
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(TactileScaleStyle())
    }

    private func pingMini(_ label: String, _ val: String, highlight: Bool = false) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(VergePalette.textMuted)
                .lineLimit(1)
            Text(val)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundColor(highlight ? engine.theme.accentLight : VergePalette.textPrimary)
                .lineLimit(1)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func routeRow(icon: String, title: String, sub: String, active: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(active ? engine.theme.accentLight : VergePalette.textSecondary)
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(active ? engine.theme.accentMain.opacity(0.14) : VergePalette.controlFill))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(VergePalette.textPrimary)
                Text(sub)
                    .font(.system(size: 12))
                    .foregroundColor(VergePalette.textSecondary)
            }
            Spacer()
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.white.opacity(0.03))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(VergePalette.hairline, lineWidth: 1))
        )
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .fill(VergePalette.surface)
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(VergePalette.hairline, lineWidth: 1))
    }
}
