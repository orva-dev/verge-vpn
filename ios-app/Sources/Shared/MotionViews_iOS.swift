import SwiftUI

/// Isolated 120fps Animatable Earth Connection Arc (uses shared EarthBackdropProjection so markers match real continents)
private struct EarthRouteArcCanvas: View, Animatable {
    let originPoint: CGPoint
    var destX: CGFloat
    var destY: CGFloat
    var arcProgress: CGFloat
    var connectedGlow: CGFloat
    let state: TunnelState
    let theme: AppTheme
    let time: Double

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(AnimatablePair(arcProgress, connectedGlow), AnimatablePair(destX, destY)) }
        set {
            arcProgress = newValue.first.first
            connectedGlow = newValue.first.second
            destX = newValue.second.first
            destY = newValue.second.second
        }
    }

    var body: some View {
        Canvas { ctx, sz in
            let p0 = EarthBackdropProjection.screenPoint(for: originPoint, in: sz)
            let p2 = EarthBackdropProjection.screenPoint(for: CGPoint(x: destX, y: destY), in: sz)

            if connectedGlow > 0.01 {
                let glowCenter = CGPoint(x: sz.width * 0.5, y: sz.height * 0.86)
                let grad = Gradient(colors: [
                    theme.accentMain.opacity(0.14 * Double(connectedGlow)),
                    theme.accentDark.opacity(0.04 * Double(connectedGlow)),
                    Color.clear
                ])
                ctx.fill(
                    Path(CGRect(origin: .zero, size: sz)),
                    with: .radialGradient(grad, center: glowCenter, startRadius: 36, endRadius: sz.width * 0.68)
                )
            }

            drawOriginBeacon(ctx: &ctx, pt: p0, active: state != .disconnected, t: time)

            guard arcProgress > 0.005 else { return }

            let dx = abs(p2.x - p0.x)
            let archLift = max(48.0, min(116.0, dx * 0.38))
            let ctrl = CGPoint(x: (p0.x + p2.x) * 0.5, y: min(p0.y, p2.y) - archLift)

            var fullArc = Path()
            fullArc.move(to: p0)
            fullArc.addQuadCurve(to: p2, control: ctrl)

            let prog = min(1.0, max(0.005, arcProgress))
            let shown = fullArc.trimmedPath(from: 0, to: prog)

            ctx.stroke(
                shown,
                with: .color(theme.accentMain.opacity(0.14 * Double(prog))),
                style: StrokeStyle(lineWidth: 9, lineCap: .round)
            )
            ctx.stroke(
                shown,
                with: .color(theme.accentLight.opacity(0.28 * Double(prog))),
                style: StrokeStyle(lineWidth: 3.6, lineCap: .round)
            )
            ctx.stroke(
                shown,
                with: .linearGradient(
                    Gradient(colors: [.white.opacity(0.84), theme.accentLight, .white]),
                    startPoint: p0,
                    endPoint: p2
                ),
                style: StrokeStyle(
                    lineWidth: 1.8,
                    lineCap: .round,
                    dash: state == .connected ? [5.5, 5.5] : [3, 6],
                    dashPhase: -CGFloat(time * 34)
                )
            )

            if prog < 0.98 {
                let tip = quadPt(p0, ctrl, p2, prog)
                ctx.fill(
                    Path(ellipseIn: CGRect(x: tip.x - 5.5, y: tip.y - 5.5, width: 11, height: 11)),
                    with: .color(theme.accentLight.opacity(0.40))
                )
                ctx.fill(
                    Path(ellipseIn: CGRect(x: tip.x - 2.8, y: tip.y - 2.8, width: 5.6, height: 5.6)),
                    with: .color(.white)
                )
            }

            if state == .connected && prog > 0.92 {
                let packets: [(Double, Double, Color, CGFloat)] = [
                    (0.36, 0.00, theme.accentLight, 3.2),
                    (0.36, 0.50, Color.white, 2.4),
                    (-0.28, 0.25, Color.white.opacity(0.86), 2.1)
                ]
                for (speed, offset, col, r) in packets {
                    var u = (time * speed + offset).truncatingRemainder(dividingBy: 1.0)
                    if u < 0 { u += 1.0 }
                    let dir: Double = speed > 0 ? -1.0 : 1.0
                    for step in 1...4 {
                        let tu = u + dir * Double(step) * 0.024
                        if tu >= 0.0 && tu <= 1.0 {
                            let tp = quadPt(p0, ctrl, p2, CGFloat(tu))
                            let tr = r * CGFloat(1.0 - Double(step) * 0.18)
                            let alpha = 0.32 * (1.0 - Double(step) * 0.22)
                            ctx.fill(
                                Path(ellipseIn: CGRect(x: tp.x - tr, y: tp.y - tr, width: tr * 2, height: tr * 2)),
                                with: .color(col.opacity(alpha))
                            )
                        }
                    }
                    let pt = quadPt(p0, ctrl, p2, CGFloat(u))
                    let halo = CGRect(x: pt.x - r * 2.4, y: pt.y - r * 2.4, width: r * 4.8, height: r * 4.8)
                    ctx.fill(Path(ellipseIn: halo), with: .color(col.opacity(0.28)))
                    let core = CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)
                    ctx.fill(Path(ellipseIn: core), with: .color(col))
                }
                drawDestBeacon(ctx: &ctx, pt: p2, t: time)
            }
        }
    }

    private func drawOriginBeacon(ctx: inout GraphicsContext, pt: CGPoint, active: Bool, t: Double) {
        let haloR: CGFloat = active ? 8.5 : 6.0
        ctx.fill(
            Path(ellipseIn: CGRect(x: pt.x - haloR, y: pt.y - haloR, width: haloR * 2, height: haloR * 2)),
            with: .color(Color.white.opacity(active ? 0.24 : 0.14))
        )
        let coreR: CGFloat = 3.0
        ctx.fill(
            Path(ellipseIn: CGRect(x: pt.x - coreR, y: pt.y - coreR, width: coreR * 2, height: coreR * 2)),
            with: .color(.white.opacity(active ? 0.96 : 0.72))
        )
        if active {
            let ph = CGFloat((t * 0.42).truncatingRemainder(dividingBy: 1.0))
            let rx = 6 + ph * 15
            let ry = rx * 0.50
            ctx.stroke(
                Path(ellipseIn: CGRect(x: pt.x - rx, y: pt.y - ry, width: rx * 2, height: ry * 2)),
                with: .color(Color.white.opacity(Double(1.0 - ph) * 0.42)),
                lineWidth: 1.0
            )
        }
    }

    private func drawDestBeacon(ctx: inout GraphicsContext, pt: CGPoint, t: Double) {
        for offset in [0.0, 0.5] {
            let ph = CGFloat((t * 0.52 + offset).truncatingRemainder(dividingBy: 1.0))
            let rx = 6 + ph * 24
            let ry = rx * 0.48
            ctx.stroke(
                Path(ellipseIn: CGRect(x: pt.x - rx, y: pt.y - ry, width: rx * 2, height: ry * 2)),
                with: .color(theme.accentLight.opacity(Double(1.0 - ph) * 0.58)),
                lineWidth: 1.15
            )
        }
        ctx.fill(
            Path(ellipseIn: CGRect(x: pt.x - 8.5, y: pt.y - 8.5, width: 17, height: 17)),
            with: .color(theme.accentLight.opacity(0.32))
        )
        ctx.fill(
            Path(ellipseIn: CGRect(x: pt.x - 3.4, y: pt.y - 3.4, width: 6.8, height: 6.8)),
            with: .color(.white)
        )
    }

    private func quadPt(_ p0: CGPoint, _ p1: CGPoint, _ p2: CGPoint, _ t: CGFloat) -> CGPoint {
        let mt = 1 - t
        return CGPoint(
            x: mt * mt * p0.x + 2 * mt * t * p1.x + t * t * p2.x,
            y: mt * mt * p0.y + 2 * mt * t * p1.y + t * t * p2.y
        )
    }
}

public struct EarthRouteArcView: View {
    public let originPoint: CGPoint
    public let destPoint: CGPoint
    public let originLabel: String
    public let destLabel: String
    public let state: TunnelState
    public let theme: AppTheme
    public let reduceMotion: Bool
    public let isVisible: Bool

    @State private var arcProgress: CGFloat = 0.0
    @State private var connectedGlow: CGFloat = 0.0

    public init(originPoint: CGPoint, destPoint: CGPoint, originLabel: String, destLabel: String,
                state: TunnelState, theme: AppTheme, reduceMotion: Bool, isVisible: Bool = true) {
        self.originPoint = originPoint
        self.destPoint = destPoint
        self.originLabel = originLabel
        self.destLabel = destLabel
        self.state = state
        self.theme = theme
        self.reduceMotion = reduceMotion
        self.isVisible = isVisible
    }

    public var body: some View {
        ZStack {
            TimelineView(.animation(paused: !isVisible || reduceMotion || state == .disconnected)) { tl in
                EarthRouteArcCanvas(
                    originPoint: originPoint,
                    destX: destPoint.x,
                    destY: destPoint.y,
                    arcProgress: arcProgress,
                    connectedGlow: connectedGlow,
                    state: state,
                    theme: theme,
                    time: tl.date.timeIntervalSinceReferenceDate
                )
                .animation(.spring(duration: 0.52, bounce: 0), value: destPoint)
            }

            GeometryReader { geo in
                let p0 = EarthBackdropProjection.screenPoint(for: originPoint, in: geo.size)
                let p2 = EarthBackdropProjection.screenPoint(for: destPoint, in: geo.size)
                let pinsOverlap = state != .disconnected && hypot(p2.x - p0.x, p2.y - p0.y) < 76
                let originY = pinsOverlap ? (p0.y - 20) : (p0.y + 18)
                let destY   = p2.y + 18

                mapPinTag(originLabel, isDest: false)
                    .position(x: clampX(p0.x, in: geo.size.width), y: clampY(originY, in: geo.size.height))

                if state != .disconnected {
                    mapPinTag(destLabel, isDest: true)
                        .position(x: clampX(p2.x, in: geo.size.width), y: clampY(destY, in: geo.size.height))
                        .animation(.spring(duration: 0.52, bounce: 0), value: destPoint)
                        .transition(.opacity.combined(with: .scale(scale: 0.90)))
                }
            }
        }
        .opacity(isVisible ? 1 : 0)
        .animation(.easeOut(duration: 0.22), value: isVisible)
        .allowsHitTesting(false)
        .onAppear {
            arcProgress = (state == .connected) ? 1.0 : (state == .connecting ? 0.65 : 0.0)
            connectedGlow = (state == .connected) ? 1.0 : 0.0
        }
        .onChange(of: state) { _, st in
            if st == .connecting {
                arcProgress = 0
                withAnimation(.easeOut(duration: 0.72)) { arcProgress = 0.65 }
                withAnimation(.easeOut(duration: 0.35)) { connectedGlow = 0.35 }
            } else if st == .connected {
                withAnimation(.spring(duration: 0.52, bounce: 0)) { arcProgress = 1.0 }
                withAnimation(.easeOut(duration: 0.55)) { connectedGlow = 1.0 }
            } else {
                withAnimation(.easeOut(duration: 0.28)) {
                    arcProgress = 0.0
                    connectedGlow = 0.0
                }
            }
        }
    }

    private func clampX(_ x: CGFloat, in width: CGFloat) -> CGFloat {
        min(max(x, 60), width - 60)
    }

    private func clampY(_ y: CGFloat, in height: CGFloat) -> CGFloat {
        min(max(y, height * 0.50), height * 0.78)
    }

    private func mapPinTag(_ text: String, isDest: Bool) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundColor(isDest ? VergePalette.textPrimary : VergePalette.textSecondary)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(
                Capsule()
                    .fill(VergePalette.canvas.opacity(0.76))
                    .overlay(
                        Capsule().strokeBorder(
                            isDest ? theme.accentLight.opacity(0.48) : VergePalette.hairlineStrong,
                            lineWidth: 0.9
                        )
                    )
            )
            .shadow(color: .black.opacity(0.42), radius: 6, y: 2)
    }
}

public struct SpecularSweepOverlay: View {
    public let trigger: Int
    public let reduceMotion: Bool
    @State private var offsetX: CGFloat = -1.35
    @State private var visible: Bool = false

    public init(trigger: Int, reduceMotion: Bool) {
        self.trigger = trigger
        self.reduceMotion = reduceMotion
    }

    public var body: some View {
        GeometryReader { geo in
            if visible && !reduceMotion {
                LinearGradient(
                    colors: [.clear, Color.white.opacity(0.30), .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: geo.size.width * 0.45, height: geo.size.height * 2.2)
                .rotationEffect(.degrees(22))
                .offset(x: offsetX * geo.size.width)
                .allowsHitTesting(false)
            }
        }
        .clipShape(Capsule())
        .allowsHitTesting(false)
        .onChange(of: trigger) { _, _ in
            guard !reduceMotion else { return }
            offsetX = -1.35
            visible = true
            withAnimation(.easeOut(duration: 0.62)) {
                offsetX = 1.45
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.66) {
                visible = false
            }
        }
    }
}

public struct ConfettiBurstView: View {
    public let accent: Color
    public let startDate: Date
    public var reduceMotion: Bool

    private struct Piece {
        let angle: Double
        let speed: Double
        let spin: Double
        let size: CGSize
        let colorIndex: Int
        let wobble: Double
    }

    private let pieces: [Piece] = (0..<72).map { i in
        Piece(
            angle: -Double.pi * 0.5 + Double.random(in: -1.18...1.18),
            speed: Double.random(in: 220...560),
            spin: Double.random(in: -9...9),
            size: CGSize(width: CGFloat.random(in: 5...9), height: CGFloat.random(in: 4...7)),
            colorIndex: i % 5,
            wobble: Double.random(in: 0...6.28)
        )
    }

    @State private var burstFinished: Bool = false
    @State private var appearedAt: Date? = nil

    public init(accent: Color, startDate: Date, reduceMotion: Bool = false) {
        self.accent = accent
        self.startDate = startDate
        self.reduceMotion = reduceMotion
    }

    public var body: some View {
        TimelineView(.animation(paused: burstFinished || reduceMotion)) { tl in
            let t0 = appearedAt ?? startDate
            let dt = reduceMotion ? 99.0 : max(0, tl.date.timeIntervalSince(t0))
            Canvas { ctx, sz in
                guard dt < 3.6 else { return }
                let origin = CGPoint(x: sz.width * 0.5, y: sz.height * 0.42)
                let palette: [Color] = [
                    accent,
                    .white,
                    Color(red: 0.98, green: 0.80, blue: 0.28),
                    Color(red: 0.38, green: 0.82, blue: 0.99),
                    Color(red: 0.46, green: 0.95, blue: 0.68)
                ]
                let gravity = 520.0
                let fade = dt > 2.4 ? max(0, 1.0 - (dt - 2.4) / 1.2) : 1.0

                for p in pieces {
                    let drag = 1.0 - exp(-dt * 1.65)
                    let vx = cos(p.angle) * p.speed * 0.56
                    let vy = sin(p.angle) * p.speed * 0.56
                    let x = origin.x + vx * drag + sin(dt * 5 + p.wobble) * 14 * dt
                    let y = origin.y + vy * drag + 0.5 * gravity * dt * dt * 0.62

                    var sub = ctx
                    sub.translateBy(x: x, y: y)
                    sub.rotate(by: .radians(dt * p.spin))
                    let rect = CGRect(x: -p.size.width / 2, y: -p.size.height / 2, width: p.size.width, height: p.size.height)
                    sub.fill(
                        Path(roundedRect: rect, cornerRadius: 1.5),
                        with: .color(palette[p.colorIndex].opacity(fade))
                    )
                }
            }
        }
        .allowsHitTesting(false)
        .onAppear {
            appearedAt = Date()
            burstFinished = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.8) {
                burstFinished = true
            }
        }
    }
}

public struct PingHistoryChart: View {
    public let samples: [Int]
    public let tint: Color

    public init(samples: [Int], tint: Color) {
        self.samples = samples
        self.tint = tint
    }

    public var body: some View {
        Canvas { ctx, sz in
            for frac in [0.22, 0.52, 0.82] as [CGFloat] {
                var grid = Path()
                let y = sz.height * frac
                grid.move(to: CGPoint(x: 0, y: y))
                grid.addLine(to: CGPoint(x: sz.width, y: y))
                ctx.stroke(grid, with: .color(Color.white.opacity(0.06)),
                           style: StrokeStyle(lineWidth: 1, dash: [3, 4]))
            }

            guard !samples.isEmpty else { return }
            let pts: [Int] = samples.count == 1 ? [samples[0], samples[0]] : samples
            let minVal = Double(pts.min() ?? 100)
            let maxVal = Double(pts.max() ?? 160)
            let span = max(18.0, (maxVal - minVal) * 1.6)
            let mid = (minVal + maxVal) * 0.5
            let lo = mid - span * 0.5
            let padY: CGFloat = 10
            let usableH = max(1, sz.height - padY * 2)
            let stepX = (sz.width - 10) / CGFloat(max(1, pts.count - 1))

            var line = Path()
            var lastPt = CGPoint.zero
            for (i, v) in pts.enumerated() {
                let norm = max(0.08, min(0.92, (Double(v) - lo) / span))
                let x = 4 + CGFloat(i) * stepX
                let y = padY + usableH * (1.0 - CGFloat(norm))
                let pt = CGPoint(x: x, y: y)
                if i == 0 {
                    line.move(to: pt)
                } else {
                    let prevNorm = max(0.08, min(0.92, (Double(pts[i - 1]) - lo) / span))
                    let prevX = 4 + CGFloat(i - 1) * stepX
                    let prevY = padY + usableH * (1.0 - CGFloat(prevNorm))
                    let midX = (prevX + x) * 0.5
                    line.addCurve(to: pt,
                                  control1: CGPoint(x: midX, y: prevY),
                                  control2: CGPoint(x: midX, y: y))
                }
                lastPt = pt
            }

            var fillPath = line
            fillPath.addLine(to: CGPoint(x: lastPt.x, y: sz.height))
            fillPath.addLine(to: CGPoint(x: 4, y: sz.height))
            fillPath.closeSubpath()
            ctx.fill(
                fillPath,
                with: .linearGradient(
                    Gradient(colors: [tint.opacity(0.20), tint.opacity(0.0)]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: 0, y: sz.height)
                )
            )
            ctx.stroke(line, with: .color(tint.opacity(0.92)),
                       style: StrokeStyle(lineWidth: 2.0, lineCap: .round, lineJoin: .round))

            ctx.fill(
                Path(ellipseIn: CGRect(x: lastPt.x - 4.5, y: lastPt.y - 4.5, width: 9, height: 9)),
                with: .color(tint.opacity(0.32))
            )
            ctx.fill(
                Path(ellipseIn: CGRect(x: lastPt.x - 2.2, y: lastPt.y - 2.2, width: 4.4, height: 4.4)),
                with: .color(.white)
            )
        }
    }
}

public struct MiniSparkline: View {
    public let values: [Double]
    public let tint: Color

    public init(values: [Double], tint: Color) {
        self.values = values
        self.tint = tint
    }

    public var body: some View {
        Canvas { ctx, sz in
            guard values.count > 1 else { return }
            let padY: CGFloat = 2.5
            let usableH = max(1, sz.height - padY * 2)
            let stepX = (sz.width - 4) / CGFloat(values.count - 1)

            var line = Path()
            var lastPt = CGPoint.zero
            for (i, v) in values.enumerated() {
                let x = CGFloat(i) * stepX + 1
                let y = padY + usableH * (1.0 - CGFloat(max(0.06, min(0.96, v))))
                let pt = CGPoint(x: x, y: y)
                if i == 0 {
                    line.move(to: pt)
                } else {
                    let prevX = CGFloat(i - 1) * stepX + 1
                    let prevY = padY + usableH * (1.0 - CGFloat(max(0.06, min(0.96, values[i - 1]))))
                    let midX = (prevX + x) * 0.5
                    line.addCurve(to: pt,
                                  control1: CGPoint(x: midX, y: prevY),
                                  control2: CGPoint(x: midX, y: y))
                }
                lastPt = pt
            }

            var fillPath = line
            fillPath.addLine(to: CGPoint(x: lastPt.x, y: sz.height))
            fillPath.addLine(to: CGPoint(x: 1, y: sz.height))
            fillPath.closeSubpath()
            ctx.fill(
                fillPath,
                with: .linearGradient(
                    Gradient(colors: [tint.opacity(0.24), tint.opacity(0.0)]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: 0, y: sz.height)
                )
            )

            ctx.stroke(line, with: .color(tint.opacity(0.90)),
                       style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))

            ctx.fill(
                Path(ellipseIn: CGRect(x: lastPt.x - 3.5, y: lastPt.y - 3.5, width: 7, height: 7)),
                with: .color(tint.opacity(0.32))
            )
            ctx.fill(
                Path(ellipseIn: CGRect(x: lastPt.x - 1.8, y: lastPt.y - 1.8, width: 3.6, height: 3.6)),
                with: .color(.white)
            )
        }
    }
}

public struct TactileScaleStyle: ButtonStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.96 : 1.0)
            .animation(.spring(duration: 0.20, bounce: 0), value: configuration.isPressed)
    }
}

/// Unified concentric iOS toggle switch matching macOS VergeToggleStyle (>= 44x44 pt hit area, active theme color)
public struct VergeToggleStyle: ToggleStyle {
    public let theme: AppTheme

    public init(theme: AppTheme) {
        self.theme = theme
    }

    public func makeBody(configuration: Configuration) -> some View {
        let trackW: CGFloat = 46
        let trackH: CGFloat = 26
        let thumbD: CGFloat = 22
        let travel: CGFloat = (trackW - thumbD) * 0.5 - 2.0

        Button {
            withAnimation(.spring(duration: 0.22, bounce: 0)) {
                configuration.isOn.toggle()
            }
        } label: {
            ZStack {
                Capsule()
                    .fill(configuration.isOn ? theme.accentMain : Color.white.opacity(0.14))
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                configuration.isOn ? theme.accentLight.opacity(0.38) : VergePalette.hairline,
                                lineWidth: 0.8
                            )
                    )
                    .frame(width: trackW, height: trackH)

                Circle()
                    .fill(Color.white)
                    .frame(width: thumbD, height: thumbD)
                    .shadow(color: Color.black.opacity(0.28), radius: 2.5, y: 1)
                    .offset(x: configuration.isOn ? travel : -travel)
            }
            .frame(minWidth: 48, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

private struct SpeedGaugeCanvas: View, Animatable {
    var progress: Double
    let phase: SpeedTestPhase
    let theme: AppTheme
    let time: Double

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        Canvas { ctx, sz in
            let center = CGPoint(x: sz.width * 0.5, y: sz.height * 0.54)
            let radius = min(sz.width, sz.height) * 0.42
            let startDeg = 145.0
            let sweepDeg = 250.0
            let endDeg   = startDeg + sweepDeg
            let prog = min(1.0, max(0.0, progress))

            for i in 0...36 {
                let frac = Double(i) / 36.0
                let deg = startDeg + sweepDeg * frac
                let rad = deg * .pi / 180.0
                let isMajor = (i % 6 == 0)
                let rIn  = radius - (isMajor ? 16.5 : 12.0)
                let rOut = radius - 7.5
                var tick = Path()
                tick.move(to: CGPoint(x: center.x + cos(rad) * rIn, y: center.y + sin(rad) * rIn))
                tick.addLine(to: CGPoint(x: center.x + cos(rad) * rOut, y: center.y + sin(rad) * rOut))
                let lit = frac <= prog && prog > 0.01
                ctx.stroke(
                    tick,
                    with: .color(lit ? theme.accentLight.opacity(isMajor ? 0.92 : 0.50)
                                     : Color.white.opacity(isMajor ? 0.20 : 0.09)),
                    style: StrokeStyle(lineWidth: isMajor ? 1.6 : 1.0, lineCap: .round)
                )
            }

            var track = Path()
            track.addArc(center: center, radius: radius,
                         startAngle: .degrees(startDeg), endAngle: .degrees(endDeg), clockwise: false)
            ctx.stroke(
                track,
                with: .color(Color.white.opacity(0.085)),
                style: StrokeStyle(lineWidth: 10, lineCap: .round)
            )

            if prog > 0.005 {
                let curEnd = startDeg + sweepDeg * prog
                var active = Path()
                active.addArc(center: center, radius: radius,
                              startAngle: .degrees(startDeg), endAngle: .degrees(curEnd), clockwise: false)

                ctx.stroke(
                    active,
                    with: .color(theme.accentMain.opacity(0.20)),
                    style: StrokeStyle(lineWidth: 20, lineCap: .round)
                )

                ctx.stroke(
                    active,
                    with: .linearGradient(
                        Gradient(colors: [theme.accentDark, theme.accentMain, theme.accentLight, .white]),
                        startPoint: CGPoint(x: center.x - radius, y: center.y + radius * 0.4),
                        endPoint: CGPoint(x: center.x + radius, y: center.y - radius * 0.4)
                    ),
                    style: StrokeStyle(lineWidth: 10, lineCap: .round)
                )

                let tipRad = curEnd * .pi / 180.0
                let tipPt = CGPoint(x: center.x + cos(tipRad) * radius, y: center.y + sin(tipRad) * radius)
                let pulse = phase.isRunning ? (1.0 + 0.16 * sin(time * 5.8)) : 1.0
                let haloR = 11.5 * pulse
                ctx.fill(
                    Path(ellipseIn: CGRect(x: tipPt.x - haloR, y: tipPt.y - haloR, width: haloR * 2, height: haloR * 2)),
                    with: .color(theme.accentLight.opacity(0.36))
                )
                ctx.fill(
                    Path(ellipseIn: CGRect(x: tipPt.x - 4.5, y: tipPt.y - 4.5, width: 9, height: 9)),
                    with: .color(.white)
                )
            } else if phase == .ping {
                let scanFrac = 0.5 + 0.42 * sin(time * 3.8)
                let rad = (startDeg + sweepDeg * scanFrac) * .pi / 180.0
                let pt = CGPoint(x: center.x + cos(rad) * radius, y: center.y + sin(rad) * radius)
                ctx.fill(
                    Path(ellipseIn: CGRect(x: pt.x - 5, y: pt.y - 5, width: 10, height: 10)),
                    with: .color(theme.accentLight.opacity(0.88))
                )
            }
        }
    }
}

public struct SpeedGaugeView: View {
    public let mbps: Double
    public let phase: SpeedTestPhase
    public let pingMs: Int?
    public let theme: AppTheme
    public let unitMbps: String
    public let unitMs: String
    public let phaseCaption: String
    public let reduceMotion: Bool

    public init(mbps: Double, phase: SpeedTestPhase, pingMs: Int?, theme: AppTheme,
                unitMbps: String, unitMs: String, phaseCaption: String, reduceMotion: Bool) {
        self.mbps = mbps
        self.phase = phase
        self.pingMs = pingMs
        self.theme = theme
        self.unitMbps = unitMbps
        self.unitMs = unitMs
        self.phaseCaption = phaseCaption
        self.reduceMotion = reduceMotion
    }

    private var targetProgress: Double {
        if phase == .ping {
            guard let p = pingMs else { return 0.0 }
            return min(0.92, max(0.18, 1.0 - Double(min(p, 250)) / 280.0))
        }
        guard mbps > 0 else { return 0 }
        let logVal = log10(1.0 + mbps * 0.22) / log10(1.0 + 420.0 * 0.22)
        return min(1.0, max(0.02, logVal))
    }

    public var body: some View {
        ZStack {
            TimelineView(.animation(paused: reduceMotion || !phase.isRunning)) { tl in
                SpeedGaugeCanvas(
                    progress: targetProgress,
                    phase: phase,
                    theme: theme,
                    time: tl.date.timeIntervalSinceReferenceDate
                )
                .animation(.spring(duration: 0.34, bounce: 0), value: targetProgress)
            }

            VStack(spacing: 4) {
                if phase == .ping {
                    Text(pingMs.map { "\($0)" } ?? "--")
                        .font(.system(size: 44, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(VergePalette.textPrimary)
                        .contentTransition(.numericText())
                    Text(unitMs)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(theme.accentLight)
                } else {
                    Text(formatSpeed(mbps))
                        .font(.system(size: 44, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(VergePalette.textPrimary)
                        .contentTransition(.numericText())
                    Text(unitMbps)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(mbps > 0 ? theme.accentLight : VergePalette.textMuted)
                }

                Text(phaseCaption)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(VergePalette.textSecondary)
                    .contentTransition(.opacity)
                    .padding(.top, 4)
            }
            .offset(y: 10)
        }
    }

    private func formatSpeed(_ v: Double) -> String {
        if v <= 0.01 { return "0" }
        if v >= 100 { return String(format: "%.0f", v) }
        return String(format: "%.1f", v)
    }
}

public struct LiveStatusDot: View {
    public let color: Color
    public let pulsing: Bool
    public let reduceMotion: Bool

    @State private var pulseExpanded: Bool = false

    public init(color: Color, pulsing: Bool, reduceMotion: Bool) {
        self.color = color
        self.pulsing = pulsing
        self.reduceMotion = reduceMotion
    }

    public var body: some View {
        ZStack {
            if pulsing && !reduceMotion {
                Circle()
                    .fill(color.opacity(pulseExpanded ? 0.0 : 0.45))
                    .frame(width: 8, height: 8)
                    .scaleEffect(pulseExpanded ? 2.4 : 1.0)
                    .animation(.easeOut(duration: 1.5).repeatForever(autoreverses: false), value: pulseExpanded)
            }
            Circle()
                .fill(color)
                .frame(width: 8, height: 8)
        }
        .frame(width: 14, height: 14)
        .onAppear {
            if pulsing { pulseExpanded = true }
        }
        .onChange(of: pulsing) { _, p in
            pulseExpanded = p
        }
    }
}

/// Bespoke animated Checkmark Seal for key activation screen (deterministic TimelineView + Canvas, auto-pauses at 0.95s)
public struct AnimatedCheckmarkSeal: View {
    public let theme: AppTheme
    public let reduceMotion: Bool

    @State private var startDate: Date = Date()
    @State private var animDone: Bool = false

    public init(theme: AppTheme, reduceMotion: Bool) {
        self.theme = theme
        self.reduceMotion = reduceMotion
    }

    public var body: some View {
        TimelineView(.animation(paused: animDone || reduceMotion)) { tl in
            let dt = (reduceMotion || animDone) ? 1.0 : max(0.0, tl.date.timeIntervalSince(startDate))

            // Smooth spring-like scale (0.76 -> 1.04 -> 1.00 over 0.36s)
            let scale: CGFloat = {
                if dt >= 0.36 { return 1.0 }
                let u = dt / 0.36
                let c1 = 1.70158
                let c3 = c1 + 1.0
                let eased = 1.0 + c3 * pow(u - 1.0, 3) + c1 * pow(u - 1.0, 2)
                return 0.76 + 0.24 * CGFloat(eased)
            }()

            // Concentric pulse ring (0.04s .. 0.80s)
            let ringU = min(1.0, max(0.0, (dt - 0.04) / 0.76))
            let ringEase = 1.0 - pow(1.0 - ringU, 3)
            let ringScale: CGFloat = 0.88 + 0.56 * CGFloat(ringEase)
            let ringOpacity: Double = (dt < 0.80) ? (0.68 * (1.0 - ringEase)) : 0.0

            // Self-drawing vector checkmark (0.12s .. 0.46s, guaranteed 1.0 afterwards)
            let checkU = min(1.0, max(0.0, (dt - 0.12) / 0.34))
            let checkProgress = CGFloat(1.0 - pow(1.0 - checkU, 3))

            ZStack {
                if ringOpacity > 0.01 {
                    Circle()
                        .stroke(theme.accentLight.opacity(ringOpacity), lineWidth: 1.8)
                        .frame(width: 96, height: 96)
                        .scaleEffect(ringScale)
                }

                // Outer concentric bezel (inner 76 + 10pt padding => 96)
                Circle()
                    .fill(theme.accentDark.opacity(0.24))
                    .overlay(
                        Circle()
                            .strokeBorder(
                                LinearGradient(
                                    colors: [theme.accentLight.opacity(0.60), theme.accentMain.opacity(0.18)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.2
                            )
                    )
                    .frame(width: 96, height: 96)

                // Inner calibrated medallion (WCAG contrast ink matches active theme)
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [theme.buttonTop, theme.buttonBottom],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        Circle()
                            .strokeBorder(Color.white.opacity(0.32), lineWidth: 1)
                    )
                    .frame(width: 76, height: 76)
                    .shadow(color: Color.black.opacity(0.42), radius: 14, y: 6)

                // Crisp self-drawing vector checkmark
                Canvas { ctx, sz in
                    guard checkProgress > 0.005 else { return }
                    var path = Path()
                    path.move(to: CGPoint(x: sz.width * 0.06, y: sz.height * 0.54))
                    path.addLine(to: CGPoint(x: sz.width * 0.38, y: sz.height * 0.94))
                    path.addLine(to: CGPoint(x: sz.width * 0.96, y: sz.height * 0.08))
                    let shown = path.trimmedPath(from: 0, to: checkProgress)
                    ctx.stroke(
                        shown,
                        with: .color(theme.buttonForeground),
                        style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round)
                    )
                }
                .frame(width: 34, height: 26)
            }
            .scaleEffect(scale)
        }
        .onAppear {
            startDate = Date()
            if reduceMotion {
                animDone = true
            } else {
                animDone = false
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.95) {
                    animDone = true
                }
            }
        }
    }
}

/// Crisp ~0.8s iOS Launch Reveal Overlay (clean glass V + specular glint -> smooth fade into Home, zero layout/blur stutter)
public struct VergeLaunchSplashOverlay: View {
    public let theme: AppTheme
    public let reduceMotion: Bool
    public let onFinished: () -> Void

    @State private var logoScale: CGFloat = 0.84
    @State private var logoOpacity: Double = 0.0
    @State private var wordmarkOpacity: Double = 0.0
    @State private var glintOffset: CGFloat = -1.3
    @State private var glintVisible: Bool = false
    @State private var overlayOpacity: Double = 1.0

    public init(theme: AppTheme, reduceMotion: Bool, onFinished: @escaping () -> Void) {
        self.theme = theme
        self.reduceMotion = reduceMotion
        self.onFinished = onFinished
    }

    public var body: some View {
        ZStack {
            VergePalette.canvas
                .ignoresSafeArea()

            VStack(spacing: 16) {
                ZStack {
                    if let iconImg = EarthAssetCache.icon(for: theme) {
                        Image(uiImage: iconImg)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 96, height: 96)
                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                            .overlay {
                                if glintVisible && !reduceMotion {
                                    LinearGradient(
                                        colors: [.clear, Color.white.opacity(0.42), .clear],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                    .frame(width: 42, height: 160)
                                    .rotationEffect(.degrees(24))
                                    .offset(x: glintOffset * 96)
                                    .mask {
                                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                                            .frame(width: 96, height: 96)
                                    }
                                }
                            }
                            .overlay(
                                RoundedRectangle(cornerRadius: 22, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.10), lineWidth: 1)
                            )
                            .shadow(color: Color.black.opacity(0.48), radius: 20, y: 8)
                    } else {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 50, weight: .semibold))
                            .foregroundStyle(LinearGradient(colors: [theme.accentLight, theme.accentMain], startPoint: .top, endPoint: .bottom))
                    }
                }
                .scaleEffect(logoScale)
                .opacity(logoOpacity)

                Text("VERGE")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .tracking(6.0)
                    .foregroundColor(VergePalette.textPrimary)
                    .opacity(wordmarkOpacity)
            }
        }
        .opacity(overlayOpacity)
        .allowsHitTesting(overlayOpacity > 0.08)
        .onAppear {
            if reduceMotion {
                onFinished()
                return
            }
            withAnimation(.spring(duration: 0.38, bounce: 0.12)) {
                logoScale = 1.0
                logoOpacity = 1.0
            }
            withAnimation(.easeOut(duration: 0.28).delay(0.08)) {
                wordmarkOpacity = 1.0
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) {
                glintOffset = -1.3
                glintVisible = true
                withAnimation(.easeOut(duration: 0.44)) {
                    glintOffset = 1.35
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.56) {
                withAnimation(.easeInOut(duration: 0.26)) {
                    logoScale = 1.05
                    overlayOpacity = 0.0
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.84) {
                glintVisible = false
                onFinished()
            }
        }
    }
}
