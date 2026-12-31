import SwiftUI
import AVFoundation
import UIKit

/// Full-screen Liquid Glass QR scanner for Verge iOS:
/// 1. Scans `verge-tv://pair?...` from Android TV and sends the active Verge key over local Wi-Fi.
/// 2. Scans `verge://...` or JSON keys to import/activate directly on iPhone.
struct QRScannerSheet_iOS: View {
    @EnvironmentObject var engine: VergeIOSEngine
    @Environment(\.dismiss) private var dismiss

    @State private var cameraAuth: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var torchOn: Bool = false
    @State private var isScanningPaused: Bool = false
    @State private var pendingTVTarget: VergeIOSEngine.TVPairTarget? = nil
    @State private var sendingToTV: Bool = false
    @State private var sentSuccessDevice: String? = nil
    @State private var errorMessage: String? = nil

    var body: some View {
        let l = engine.l10n
        ZStack {
            Color.black.ignoresSafeArea()

            if cameraAuth == .authorized {
                QRCameraPreview(
                    isPaused: $isScanningPaused,
                    torchOn: $torchOn,
                    onCodeDetected: handleScannedCode
                )
                .ignoresSafeArea()

                scannerOverlay(l: l)
            } else if cameraAuth == .denied || cameraAuth == .restricted {
                permissionDeniedView(l: l)
            } else {
                ProgressView()
                    .tint(engine.theme.accentLight)
            }

            // Top chrome bar
            VStack {
                HStack(spacing: 12) {
                    Button {
                        engine.hapticSelection()
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundColor(.white)
                            .frame(width: 44, height: 44)
                            .background(Circle().fill(Color.black.opacity(0.55)))
                            .overlay(Circle().strokeBorder(Color.white.opacity(0.18), lineWidth: 1))
                    }
                    .buttonStyle(TactileScaleStyle())

                    Spacer()

                    Text(l.qrTitle)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundColor(.white)
                        .shadow(color: .black.opacity(0.5), radius: 6)

                    Spacer()

                    if cameraAuth == .authorized {
                        Button {
                            engine.hapticSelection()
                            torchOn.toggle()
                        } label: {
                            Image(systemName: torchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundColor(torchOn ? engine.theme.accentLight : .white)
                                .frame(width: 44, height: 44)
                                .background(Circle().fill(Color.black.opacity(0.55)))
                                .overlay(Circle().strokeBorder(
                                    torchOn ? engine.theme.accentLight.opacity(0.55) : Color.white.opacity(0.18),
                                    lineWidth: 1
                                ))
                        }
                        .buttonStyle(TactileScaleStyle())
                    } else {
                        Color.clear.frame(width: 44, height: 44)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 14)

                Spacer()
            }

            // Confirmation / Success / Error overlays
            if let device = sentSuccessDevice {
                tvSuccessOverlay(deviceName: device, l: l)
                    .transition(.opacity.combined(with: .scale(scale: 0.94)))
            } else if let target = pendingTVTarget {
                tvConfirmOverlay(target: target, l: l)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .animation(.spring(duration: 0.28, bounce: 0), value: pendingTVTarget)
        .animation(.spring(duration: 0.28, bounce: 0), value: sentSuccessDevice)
        .animation(.easeOut(duration: 0.18), value: errorMessage)
        .onAppear {
            requestCameraIfNeeded()
        }
        .onDisappear {
            torchOn = false
        }
    }

    private func scannerOverlay(l: L10n) -> some View {
        GeometryReader { geo in
            let boxSize = min(geo.size.width - 72, 268.0)
            ZStack {
                // Dimmed scrim with transparent center cutout
                Color.black.opacity(0.54)
                    .ignoresSafeArea()
                    .mask(
                        ZStack {
                            Rectangle()
                            RoundedRectangle(cornerRadius: 24, style: .continuous)
                                .frame(width: boxSize, height: boxSize)
                                .blendMode(.destinationOut)
                        }
                        .compositingGroup()
                    )

                // Emerald Liquid Glass viewfinder corners
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [engine.theme.accentLight, engine.theme.accentMain],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 2.5
                    )
                    .frame(width: boxSize, height: boxSize)
                    .shadow(color: engine.theme.accentLight.opacity(0.35), radius: 14)

                VStack {
                    Spacer()
                    VStack(spacing: 10) {
                        if let err = errorMessage {
                            Text(err)
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundColor(VergePalette.danger)
                                .multilineTextAlignment(.center)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 10)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Color.black.opacity(0.76))
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(VergePalette.danger.opacity(0.45), lineWidth: 1)
                                        )
                                )
                        }

                        Text(l.qrHint)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundColor(Color.white.opacity(0.86))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 20)
                            .padding(.vertical, 12)
                            .background(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .fill(Color.black.opacity(0.62))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
                                    )
                            )
                    }
                    .padding(.horizontal, 24)
                    .padding(.bottom, 42)
                }
            }
        }
    }

    private func permissionDeniedView(l: L10n) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "camera.fill")
                .font(.system(size: 38, weight: .semibold))
                .foregroundColor(engine.theme.accentLight)
                .frame(width: 72, height: 72)
                .background(Circle().fill(engine.theme.accentDark.opacity(0.28)))

            Text(l.qrPermissionTitle)
                .font(.system(size: 19, weight: .semibold))
                .foregroundColor(VergePalette.textPrimary)

            Text(l.qrPermissionDesc)
                .font(.system(size: 14))
                .foregroundColor(VergePalette.textSecondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)

            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            } label: {
                Text(l.qrOpenSettingsBtn)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(engine.theme.buttonForeground)
                    .padding(.horizontal, 24)
                    .frame(height: 48)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(LinearGradient(
                                colors: [engine.theme.buttonTop, engine.theme.buttonBottom],
                                startPoint: .top, endPoint: .bottom
                            ))
                    )
            }
            .buttonStyle(TactileScaleStyle())
            .padding(.top, 4)
        }
        .padding(24)
    }

    private func tvConfirmOverlay(target: VergeIOSEngine.TVPairTarget, l: L10n) -> some View {
        ZStack {
            Color.black.opacity(0.64).ignoresSafeArea()
            VStack(spacing: 18) {
                HStack(spacing: 12) {
                    Image(systemName: "tv")
                        .font(.system(size: 22, weight: .semibold))
                        .foregroundColor(engine.theme.accentLight)
                        .frame(width: 48, height: 48)
                        .background(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .fill(engine.theme.accentDark.opacity(0.32))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(engine.theme.accentLight.opacity(0.35), lineWidth: 1)
                                )
                        )

                    VStack(alignment: .leading, spacing: 3) {
                        Text(l.qrConfirmTVTitle)
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundColor(VergePalette.textPrimary)
                        Text("\(target.deviceName) · \(target.host)")
                            .font(.system(size: 13, weight: .medium, design: .monospaced))
                            .foregroundColor(VergePalette.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }

                if let err = errorMessage {
                    Text(err)
                        .font(.system(size: 13))
                        .foregroundColor(VergePalette.danger)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                VStack(spacing: 10) {
                    Button {
                        sendKey(to: target)
                    } label: {
                        HStack(spacing: 8) {
                            if sendingToTV {
                                ProgressView()
                                    .tint(engine.theme.buttonForeground)
                                    .scaleEffect(0.85)
                            }
                            Text(sendingToTV ? l.qrSendingTV : l.qrConfirmTVSend)
                                .font(.system(size: 15.5, weight: .semibold))
                        }
                        .foregroundColor(engine.theme.buttonForeground)
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(LinearGradient(
                                    colors: [engine.theme.buttonTop, engine.theme.buttonBottom],
                                    startPoint: .top, endPoint: .bottom
                                ))
                        )
                    }
                    .disabled(sendingToTV)
                    .buttonStyle(TactileScaleStyle())

                    Button {
                        engine.hapticSelection()
                        pendingTVTarget = nil
                        errorMessage = nil
                        isScanningPaused = false
                    } label: {
                        Text(l.qrConfirmTVCancel)
                            .font(.system(size: 14.5, weight: .medium))
                            .foregroundColor(VergePalette.textPrimary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 44)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(VergePalette.controlHover)
                            )
                    }
                    .disabled(sendingToTV)
                    .buttonStyle(TactileScaleStyle())
                }
            }
            .padding(20)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(VergePalette.surface.opacity(0.96))
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .strokeBorder(VergePalette.hairlineStrong, lineWidth: 1)
                    )
            )
            .shadow(color: .black.opacity(0.55), radius: 28, y: 12)
            .padding(.horizontal, 20)
        }
    }

    private func tvSuccessOverlay(deviceName: String, l: L10n) -> some View {
        ZStack {
            Color.black.opacity(0.72).ignoresSafeArea()
            VStack(spacing: 14) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 52, weight: .semibold))
                    .foregroundColor(engine.theme.accentLight)
                Text(l.qrSentTVSuccess)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundColor(VergePalette.textPrimary)
                Text(deviceName)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(VergePalette.textSecondary)
            }
            .padding(28)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(VergePalette.surface.opacity(0.96))
                    .overlay(
                        RoundedRectangle(cornerRadius: 24, style: .continuous)
                            .strokeBorder(engine.theme.accentLight.opacity(0.35), lineWidth: 1)
                    )
            )
        }
    }

    private func requestCameraIfNeeded() {
        let status = AVCaptureDevice.authorizationStatus(for: .video)
        cameraAuth = status
        if status == .notDetermined {
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async {
                    cameraAuth = granted ? .authorized : .denied
                }
            }
        }
    }

    private func handleScannedCode(_ raw: String) {
        let l = engine.l10n
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        // 1. Android TV pairing QR: verge-tv://pair?host=...&port=...&token=...&name=...
        if let target = VergeIOSEngine.parseTVPairPayload(trimmed) {
            isScanningPaused = true
            engine.hapticImpact(.medium)
            if !VergeIOSEngine.isPrivateLANIPv4(target.host) {
                showTemporaryError(l.qrLocalOnlyError)
                return
            }
            if engine.exportCurrentVergeURI() == nil {
                showTemporaryError(l.qrNoActiveKey)
                return
            }
            errorMessage = nil
            pendingTVTarget = target
            return
        }

        // 2. Verge key QR: verge://... or raw JSON
        if trimmed.lowercased().hasPrefix("verge://") || (trimmed.hasPrefix("{") && trimmed.hasSuffix("}")) {
            isScanningPaused = true
            if engine.activate(key: trimmed) {
                engine.showCelebration = !engine.isActivated
                engine.isActivated = true
                Task { await engine.prepareVPNProfile(showToastOnResult: false) }
                engine.showToast(l.toastConfigImported, kind: .success)
                dismiss()
            } else {
                showTemporaryError(l.invalidKey)
            }
            return
        }

        isScanningPaused = true
        showTemporaryError(l.qrUnknownCode)
    }

    private func showTemporaryError(_ message: String) {
        engine.hapticNotification(.error)
        errorMessage = message
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) {
            if pendingTVTarget == nil && sentSuccessDevice == nil {
                errorMessage = nil
                isScanningPaused = false
            }
        }
    }

    private func sendKey(to target: VergeIOSEngine.TVPairTarget) {
        let l = engine.l10n
        sendingToTV = true
        errorMessage = nil
        Task {
            let result = await engine.sendConfigToTV(target)
            await MainActor.run {
                sendingToTV = false
                switch result {
                case .success(let device):
                    pendingTVTarget = nil
                    sentSuccessDevice = device
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.35) {
                        dismiss()
                    }
                case .failure(let err):
                    engine.hapticNotification(.error)
                    switch err {
                    case .noActiveKey:  errorMessage = l.qrNoActiveKey
                    case .nonLocalHost: errorMessage = l.qrLocalOnlyError
                    case .unreachable:  errorMessage = l.qrTVUnreachable
                    case .rejected:     errorMessage = l.qrTVRejected
                    }
                }
            }
        }
    }
}

// MARK: - AVFoundation Camera Preview

private struct QRCameraPreview: UIViewRepresentable {
    @Binding var isPaused: Bool
    @Binding var torchOn: Bool
    let onCodeDetected: (String) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onCodeDetected: onCodeDetected)
    }

    func makeUIView(context: Context) -> CameraContainerView {
        let view = CameraContainerView()
        context.coordinator.configure(in: view)
        return view
    }

    func updateUIView(_ uiView: CameraContainerView, context: Context) {
        context.coordinator.isPaused = isPaused
        context.coordinator.setTorch(enabled: torchOn)
    }

    static func dismantleUIView(_ uiView: CameraContainerView, coordinator: Coordinator) {
        coordinator.stop()
    }

    final class CameraContainerView: UIView {
        var previewLayer: AVCaptureVideoPreviewLayer?
        override func layoutSubviews() {
            super.layoutSubviews()
            previewLayer?.frame = bounds
        }
    }

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        private let session = AVCaptureSession()
        private let sessionQueue = DispatchQueue(label: "io.verge.qr.camera")
        private var videoDevice: AVCaptureDevice?
        private let onCodeDetected: (String) -> Void
        var isPaused: Bool = false

        init(onCodeDetected: @escaping (String) -> Void) {
            self.onCodeDetected = onCodeDetected
        }

        func configure(in view: CameraContainerView) {
            let preview = AVCaptureVideoPreviewLayer(session: session)
            preview.videoGravity = .resizeAspectFill
            preview.frame = view.bounds
            view.layer.addSublayer(preview)
            view.previewLayer = preview

            sessionQueue.async { [weak self] in
                guard let self else { return }
                self.session.beginConfiguration()
                self.session.sessionPreset = .high
                guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
                      let input = try? AVCaptureDeviceInput(device: device),
                      self.session.canAddInput(input) else {
                    self.session.commitConfiguration()
                    return
                }
                self.videoDevice = device
                self.session.addInput(input)

                let output = AVCaptureMetadataOutput()
                if self.session.canAddOutput(output) {
                    self.session.addOutput(output)
                    output.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
                    output.metadataObjectTypes = [.qr]
                }
                self.session.commitConfiguration()
                self.session.startRunning()
            }
        }

        func setTorch(enabled: Bool) {
            sessionQueue.async { [weak self] in
                guard let device = self?.videoDevice, device.hasTorch else { return }
                do {
                    try device.lockForConfiguration()
                    device.torchMode = enabled ? .on : .off
                    device.unlockForConfiguration()
                } catch {}
            }
        }

        func stop() {
            sessionQueue.async { [weak self] in
                guard let self else { return }
                if let device = self.videoDevice, device.hasTorch, device.torchMode != .off {
                    try? device.lockForConfiguration()
                    device.torchMode = .off
                    device.unlockForConfiguration()
                }
                if self.session.isRunning {
                    self.session.stopRunning()
                }
            }
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput,
                            didOutput metadataObjects: [AVMetadataObject],
                            from connection: AVCaptureConnection) {
            guard !isPaused,
                  let obj = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
                  obj.type == .qr,
                  let value = obj.stringValue,
                  !value.isEmpty else {
                return
            }
            onCodeDetected(value)
        }
    }
}
