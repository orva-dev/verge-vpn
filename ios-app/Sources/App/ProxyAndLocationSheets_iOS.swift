import SwiftUI
import UIKit

// MARK: - Custom Residential SOCKS5 Proxy Sheet (iPhone Native)

struct CustomProxySheet_iOS: View {
    @EnvironmentObject var engine: VergeIOSEngine
    @Environment(\.dismiss) private var dismiss

    @State private var draftQuickPaste: String = ""
    @State private var draftHost: String = ""
    @State private var draftPort: String = ""
    @State private var draftUser: String = ""
    @State private var draftPass: String = ""
    @State private var draftMode: CustomProxyMode = .ai
    @State private var draftShowPass: Bool = false
    @State private var draftError: String? = nil

    private let obsidian = Color(red: 0.018, green: 0.024, blue: 0.021)

    var body: some View {
        let l = engine.l10n
        return NavigationStack {
            ZStack {
                obsidian.ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(l.proxySheetSub)
                            .font(.system(size: 13.5))
                            .foregroundColor(.white.opacity(0.60))

                        // Quick Paste row with 1-tap Clipboard button
                        VStack(alignment: .leading, spacing: 6) {
                            Text(l.proxyQuickPaste)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.white.opacity(0.65))

                            HStack(spacing: 8) {
                                Image(systemName: "doc.on.clipboard")
                                    .font(.system(size: 14))
                                    .foregroundColor(engine.theme.accentLight)
                                TextField(l.proxyQuickHint, text: $draftQuickPaste)
                                    .font(.system(size: 13, design: .monospaced))
                                    .foregroundColor(.white)
                                    .autocorrectionDisabled()
                                    .textInputAutocapitalization(.never)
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
                                        .foregroundColor(.black)
                                        .padding(.horizontal, 12)
                                        .frame(minHeight: 34)
                                        .background(Capsule().fill(engine.theme.accentLight))
                                }
                                .buttonStyle(TactileScaleStyle())
                            }
                            .padding(.leading, 12)
                            .padding(.trailing, 7)
                            .frame(height: 48)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color.white.opacity(0.06))
                                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(engine.theme.accentLight.opacity(0.28), lineWidth: 1))
                            )
                        }

                        // Host + Port
                        HStack(spacing: 10) {
                            fieldBox(label: l.proxyHostLabel, placeholder: "203.0.113.42", text: $draftHost, keyboard: .asciiCapable)
                            fieldBox(label: l.proxyPortLabel, placeholder: "50101", text: $draftPort, keyboard: .numberPad)
                                .frame(width: 108)
                        }

                        // User + Password
                        fieldBox(label: l.proxyUserLabel, placeholder: "username", text: $draftUser, keyboard: .asciiCapable)

                        VStack(alignment: .leading, spacing: 6) {
                            Text(l.proxyPassLabel)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundColor(.white.opacity(0.58))
                            HStack(spacing: 8) {
                                Group {
                                    if draftShowPass {
                                        TextField("••••••••", text: $draftPass)
                                    } else {
                                        SecureField("••••••••", text: $draftPass)
                                    }
                                }
                                .font(.system(size: 14, design: .monospaced))
                                .foregroundColor(.white)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)

                                Button {
                                    draftShowPass.toggle()
                                } label: {
                                    Image(systemName: draftShowPass ? "eye.slash" : "eye")
                                        .font(.system(size: 14))
                                        .foregroundColor(.white.opacity(0.55))
                                        .frame(width: 40, height: 40)
                                }
                            }
                            .padding(.leading, 14)
                            .padding(.trailing, 6)
                            .frame(height: 48)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color.white.opacity(0.06))
                                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.11), lineWidth: 1))
                            )
                        }

                        // Routing Scope
                        VStack(alignment: .leading, spacing: 8) {
                            Text(l.proxyModeLabel)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundColor(.white.opacity(0.65))

                            VStack(spacing: 8) {
                                modeTile(mode: .ai,  icon: "sparkles", title: l.proxyModeAi, desc: l.proxyModeAiDesc)
                                modeTile(mode: .all, icon: "globe",    title: l.proxyModeAll, desc: l.proxyModeAllDesc)
                            }
                        }

                        // Test Proxy Button & Live Status
                        VStack(alignment: .leading, spacing: 8) {
                            Button {
                                engine.hapticImpact(.light)
                                engine.testCustomProxy(host: draftHost, port: draftPort, user: draftUser, pass: draftPass)
                            } label: {
                                HStack(spacing: 8) {
                                    if engine.proxyCheckState == .testing {
                                        ProgressView()
                                            .tint(.white)
                                            .scaleEffect(0.85)
                                    } else {
                                        Image(systemName: "bolt.horizontal.circle.fill")
                                            .font(.system(size: 15))
                                    }
                                    Text(engine.proxyCheckState == .testing ? l.proxyTesting : l.proxyTestBtn)
                                        .font(.system(size: 14, weight: .semibold))
                                }
                                .foregroundColor(.white)
                                .frame(maxWidth: .infinity)
                                .frame(height: 46)
                                .background(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .fill(Color.white.opacity(0.09))
                                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.16), lineWidth: 1))
                                )
                            }
                            .buttonStyle(TactileScaleStyle())
                            .disabled(engine.proxyCheckState == .testing)

                            proxyResultView
                        }

                        if let err = draftError {
                            Text(err)
                                .font(.system(size: 12.5))
                                .foregroundColor(Color(red: 1.0, green: 0.46, blue: 0.46))
                        }

                        // Save & Clear Actions
                        VStack(spacing: 10) {
                            Button {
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
                                    .foregroundColor(.white)
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 52)
                                    .background(
                                        Capsule()
                                            .fill(LinearGradient(colors: [engine.theme.accentLight, engine.theme.accentDark],
                                                                 startPoint: .top, endPoint: .bottom))
                                            .overlay(Capsule().strokeBorder(Color.white.opacity(0.30), lineWidth: 1))
                                    )
                            }
                            .buttonStyle(TactileScaleStyle())

                            if engine.hasValidCustomProxy {
                                Button {
                                    engine.hapticImpact(.light)
                                    engine.clearCustomProxy()
                                    dismiss()
                                } label: {
                                    Text(l.proxyClearBtn)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundColor(Color(red: 1.0, green: 0.48, blue: 0.48))
                                        .frame(maxWidth: .infinity)
                                        .frame(height: 44)
                                        .background(Capsule().fill(Color.red.opacity(0.12)))
                                }
                                .buttonStyle(TactileScaleStyle())
                            }
                        }
                        .padding(.top, 4)
                    }
                    .padding(16)
                }
            }
            .navigationTitle(l.proxyTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(l.proxyCancelBtn) { dismiss() }
                        .foregroundColor(.white.opacity(0.75))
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

    private func fieldBox(label: String, placeholder: String, text: Binding<String>, keyboard: UIKeyboardType) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(.white.opacity(0.58))
            TextField(placeholder, text: text)
                .font(.system(size: 14, design: .monospaced))
                .foregroundColor(.white)
                .keyboardType(keyboard)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .padding(.horizontal, 14)
                .frame(height: 48)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(0.06))
                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.11), lineWidth: 1))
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
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(active ? engine.theme.accentLight : .white.opacity(0.60))
                    .frame(width: 32, height: 32)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(active ? engine.theme.accentMain.opacity(0.18) : Color.white.opacity(0.06)))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(.white)
                    Text(desc)
                        .font(.system(size: 12))
                        .foregroundColor(.white.opacity(0.54))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: active ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18))
                    .foregroundColor(active ? engine.theme.accentLight : .white.opacity(0.24))
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(active ? engine.theme.accentDark.opacity(0.34) : Color.white.opacity(0.05))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(active ? engine.theme.accentLight.opacity(0.65) : Color.white.opacity(0.09), lineWidth: 1.1))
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
                Text("\(country)\(city.isEmpty ? "" : ", \(city)") · \(isp) · \(ip) · \(pingMs) \(engine.l10n.speedUnitMs)")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(.white.opacity(0.90))
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(engine.theme.accentDark.opacity(0.32)))
        case .failed(let msg):
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 13.5))
                    .foregroundColor(Color(red: 1.0, green: 0.48, blue: 0.45))
                Text(msg)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(Color(red: 1.0, green: 0.56, blue: 0.54))
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.red.opacity(0.14)))
        }
    }
}

// MARK: - Server Location & Ping Stability Detail Sheet

struct LocationDetailSheet_iOS: View {
    @EnvironmentObject var engine: VergeIOSEngine
    @Environment(\.dismiss) private var dismiss

    private let obsidian = Color(red: 0.018, green: 0.024, blue: 0.021)
    private let cardFill = Color(red: 0.058, green: 0.078, blue: 0.068).opacity(0.92)

    var body: some View {
        let l = engine.l10n
        let node = engine.selectedNode
        let samples = engine.pingHistory.isEmpty ? [node.pingMs] : engine.pingHistory
        let minP = samples.min() ?? node.pingMs
        let avgP = samples.reduce(0, +) / max(1, samples.count)

        return NavigationStack {
            ZStack {
                obsidian.ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        // Primary Node Card + Ping Chart
                        VStack(spacing: 16) {
                            HStack(spacing: 12) {
                                CircularFlagView(code: node.code, size: 46)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(node.country(engine.language)), \(node.city(engine.language))")
                                        .font(.system(size: 17, weight: .bold))
                                        .foregroundColor(.white)
                                    Text(l.heroEncryptedCh)
                                        .font(.system(size: 12.5))
                                        .foregroundColor(.white.opacity(0.56))
                                }
                                Spacer()
                                HStack(alignment: .firstTextBaseline, spacing: 3) {
                                    Text("\(node.pingMs)")
                                        .font(.system(size: 26, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundColor(.white)
                                    Text(l.speedUnitMs)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(.white.opacity(0.55))
                                }
                            }

                            VStack(alignment: .leading, spacing: 8) {
                                HStack {
                                    Text(l.heroPingHistory)
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundColor(.white.opacity(0.56))
                                    Spacer()
                                    HStack(spacing: 12) {
                                        pingMini(l.heroPingMin, "\(minP)")
                                        pingMini(l.heroPingAvg, "\(avgP)")
                                        pingMini(l.heroPingNow, "\(node.pingMs)", highlight: true)
                                    }
                                }
                                PingHistoryChart(samples: samples, tint: engine.theme.accentLight)
                                    .frame(height: 92)
                            }
                            .padding(14)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color.white.opacity(0.035))
                                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(Color.white.opacity(0.07), lineWidth: 1))
                            )
                        }
                        .padding(18)
                        .background(cardBackground)

                        // Active Route Pipeline
                        VStack(alignment: .leading, spacing: 12) {
                            Text(l.heroRouteTitle)
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundColor(.white.opacity(0.60))

                            routeRow(icon: "location.fill", title: engine.originRegion.title(engine.language), sub: l.originPrefix, active: true)
                            routeRow(icon: "lock.shield.fill", title: "\(node.country(engine.language)), \(node.city(engine.language))", sub: l.heroEncryptedCh, active: engine.state == .connected)

                            if engine.customProxyEnabled && engine.hasValidCustomProxy {
                                routeRow(icon: "network.badge.shield.half.filled",
                                         title: engine.customProxyHost,
                                         sub: engine.customProxyMode == .all ? l.proxyModeAll : l.proxyModeAi,
                                         active: true)
                            } else {
                                routeRow(icon: "globe",
                                         title: engine.smartRouting ? l.heroDirectRu : l.heroEncryptedCh,
                                         sub: engine.smartRouting ? "Smart Split RU" : "Direct US",
                                         active: engine.smartRouting)
                            }
                        }
                        .padding(18)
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
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundColor(engine.theme.accentLight)
                    }
                    .disabled(engine.isRefreshingPings)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundColor(.white.opacity(0.65))
                    }
                }
            }
        }
    }

    private func pingMini(_ label: String, _ val: String, highlight: Bool = false) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(.white.opacity(0.46))
            Text(val)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundColor(highlight ? engine.theme.accentLight : .white.opacity(0.84))
        }
    }

    private func routeRow(icon: String, title: String, sub: String, active: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(active ? engine.theme.accentLight : .white.opacity(0.55))
                .frame(width: 34, height: 34)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(active ? engine.theme.accentMain.opacity(0.16) : Color.white.opacity(0.06)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                Text(sub)
                    .font(.system(size: 12))
                    .foregroundColor(.white.opacity(0.52))
            }
            Spacer()
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.white.opacity(0.04))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
        )
    }

    private var cardBackground: some View {
        RoundedRectangle(cornerRadius: 22, style: .continuous)
            .fill(cardFill)
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 1))
    }
}
