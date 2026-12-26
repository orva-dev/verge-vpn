import SwiftUI

/// Isolated 120fps Animatable Earth Connection Arc (tuned for iPhone portrait geometry)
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
            let p0 = CGPoint(x: originPoint.x * sz.width, y: originPoint.y * sz.height)
            let p2 = CGPoint(x: destX * sz.width, y: destY * sz.height)

            if connectedGlow > 0.01 {
                let glowCenter = CGPoint(x: sz.width * 0.5, y: sz.height * 0.90)
                let grad = Gradient(colors: [
                    theme.accentMain.opacity(0.18 * Double(connectedGlow)),
                    theme.accentDark.opacity(0.05 * Double(connectedGlow)),
                    Color.clear
                ])
                ctx.fill(
                    Path(CGRect(origin: .zero, size: sz)),
                    with: .radialGradient(grad, center: glowCenter, startRadius: 40, endRadius: sz.width * 0.72)
                )
            }

            drawOriginBeacon(ctx: &ctx, pt: p0, active: state != .disconnected, t: time)

            guard arcProgress > 0.005 else { return }

            let dx = abs(p2.x - p0.x)
            let archLift = max(56.0, min(128.0, dx * 0.42))
            let ctrl = CGPoint(x: (p0.x + p2.x) * 0.5, y: min(p0.y, p2.y) - archLift)

            var fullArc = Path()
            fullArc.move(to: p0)
            fullArc.addQuadCurve(to: p2, control: ctrl)

            let prog = min(1.0, max(0.005, arcProgress))
            let shown = fullArc.trimmedPath(from: 0, to: prog)

            ctx.stroke(
                shown,
                with: .color(theme.accentMain.opacity(0.16 * Double(prog))),
                style: StrokeStyle(lineWidth: 10, lineCap: .round)
            )
            ctx.stroke(
                shown,
                with: .color(theme.accentLight.opacity(0.30 * Double(prog))),
                style: StrokeStyle(lineWidth: 4.0, lineCap: .round)
            )
            ctx.stroke(
                shown,
                with: .linearGradient(
                    Gradient(colors: [.white.opacity(0.84), theme.accentLight, .white]),
                    startPoint: p0,
                    endPoint: p2
                ),
                style: StrokeStyle(
                    lineWidth: 1.9,
                    lineCap: .round,
                    dash: state == .connected ? [5.5, 5.5] : [3, 6],
                    dashPhase: -CGFloat(time * 36)
                )
            )

            if prog < 0.98 {
                let tip = quadPt(p0, ctrl, p2, prog)
                ctx.fill(
                    Path(ellipseIn: CGRect(x: tip.x - 6, y: tip.y - 6, width: 12, height: 12)),
                    with: .color(theme.accentLight.opacity(0.42))
                )
                ctx.fill(
                    Path(ellipseIn: CGRect(x: tip.x - 3, y: tip.y - 3, width: 6, height: 6)),
                    with: .color(.white)
                )
            }

            if state == .connected && prog > 0.92 {
                let packets: [(Double, Double, Color, CGFloat)] = [
                    (0.38, 0.00, theme.accentLight, 3.4),
                    (0.38, 0.50, Color.white, 2.5),
                    (-0.30, 0.25, Color.white.opacity(0.88), 2.2)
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
                            let alpha = 0.34 * (1.0 - Double(step) * 0.22)
                            ctx.fill(
                                Path(ellipseIn: CGRect(x: tp.x - tr, y: tp.y - tr, width: tr * 2, height: tr * 2)),
                                with: .color(col.opacity(alpha))
                            )
                        }
                    }
                    let pt = quadPt(p0, ctrl, p2, CGFloat(u))
                    let halo = CGRect(x: pt.x - r * 2.5, y: pt.y - r * 2.5, width: r * 5.0, height: r * 5.0)
                    ctx.fill(Path(ellipseIn: halo), with: .color(col.opacity(0.30)))
                    let core = CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)
                    ctx.fill(Path(ellipseIn: core), with: .color(col))
                }
                drawDestBeacon(ctx: &ctx, pt: p2, t: time)
            }
        }
    }

    private func drawOriginBeacon(ctx: inout GraphicsContext, pt: CGPoint, active: Bool, t: Double) {
        let haloR: CGFloat = active ? 9 : 6.5
        ctx.fill(
            Path(ellipseIn: CGRect(x: pt.x - haloR, y: pt.y - haloR, width: haloR * 2, height: haloR * 2)),
            with: .color(Color.white.opacity(active ? 0.26 : 0.14))
        )
        let coreR: CGFloat = 3.2
        ctx.fill(
            Path(ellipseIn: CGRect(x: pt.x - coreR, y: pt.y - coreR, width: coreR * 2, height: coreR * 2)),
            with: .color(.white.opacity(active ? 0.96 : 0.72))
        )
        if active {
            let ph = CGFloat((t * 0.42).truncatingRemainder(dividingBy: 1.0))
            let rx = 6 + ph * 16
            let ry = rx * 0.50
            ctx.stroke(
                Path(ellipseIn: CGRect(x: pt.x - rx, y: pt.y - ry, width: rx * 2, height: ry * 2)),
                with: .color(Color.white.opacity(Double(1.0 - ph) * 0.44)),
                lineWidth: 1.0
            )
        }
    }

    private func drawDestBeacon(ctx: inout GraphicsContext, pt: CGPoint, t: Double) {
        for offset in [0.0, 0.5] {
            let ph = CGFloat((t * 0.52 + offset).truncatingRemainder(dividingBy: 1.0))
            let rx = 6 + ph * 26
            let ry = rx * 0.48
            ctx.stroke(
                Path(ellipseIn: CGRect(x: pt.x - rx, y: pt.y - ry, width: rx * 2, height: ry * 2)),
                with: .color(theme.accentLight.opacity(Double(1.0 - ph) * 0.62)),
                lineWidth: 1.2
            )
        }
        ctx.fill(
            Path(ellipseIn: CGRect(x: pt.x - 9, y: pt.y - 9, width: 18, height: 18)),
            with: .color(theme.accentLight.opacity(0.34))
        )
        ctx.fill(
            Path(ellipseIn: CGRect(x: pt.x - 3.6, y: pt.y - 3.6, width: 7.2, height: 7.2)),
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

    @State private var arcProgress: CGFloat = 0.0
    @State private var connectedGlow: CGFloat = 0.0

    public init(originPoint: CGPoint, destPoint: CGPoint, originLabel: String, destLabel: String,
                state: TunnelState, theme: AppTheme, reduceMotion: Bool) {
        self.originPoint = originPoint
        self.destPoint = destPoint
        self.originLabel = originLabel
        self.destLabel = destLabel
        self.state = state
        self.theme = theme
        self.reduceMotion = reduceMotion
    }

    public var body: some View {
        ZStack {
            TimelineView(.animation(paused: reduceMotion || state == .disconnected)) { tl in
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
                .animation(.spring(duration: 0.55, bounce: 0), value: destPoint)
            }

            GeometryReader { geo in
                let p0 = CGPoint(x: originPoint.x * geo.size.width, y: originPoint.y * geo.size.height)
                let p2 = CGPoint(x: destPoint.x   * geo.size.width, y: destPoint.y   * geo.size.height)

                mapPinTag(originLabel, isDest: false)
                    .position(x: clampX(p0.x, in: geo.size.width), y: p0.y + 18)

                if state != .disconnected {
                    mapPinTag(destLabel, isDest: true)
                        .position(x: clampX(p2.x, in: geo.size.width), y: p2.y + 18)
                        .animation(.spring(duration: 0.55, bounce: 0), value: destPoint)
                        .transition(.opacity.combined(with: .scale(scale: 0.88)))
                }
            }
        }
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
        min(max(x, 54), width - 54)
    }

    private func mapPinTag(_ text: String, isDest: Bool) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundColor(isDest ? .white : .white.opacity(0.84))
            .padding(.horizontal, 8.5)
            .padding(.vertical, 3.5)
            .background(
                Capsule()
                    .fill(Color.black.opacity(0.68))
                    .overlay(
                        Capsule().strokeBorder(
                            isDest ? theme.accentLight.opacity(0.55) : Color.white.opacity(0.18),
                            lineWidth: 0.8
                        )
                    )
            )
            .shadow(color: .black.opacity(0.45), radius: 6, y: 2)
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
                    colors: [.clear, Color.white.opacity(0.32), .clear],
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

    public init(accent: Color, startDate: Date) {
        self.accent = accent
        self.startDate = startDate
    }

    public var body: some View {
        TimelineView(.animation(paused: burstFinished)) { tl in
            let dt = max(0, tl.date.timeIntervalSince(startDate))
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
                    Gradient(colors: [tint.opacity(0.22), tint.opacity(0.0)]),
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
                    Gradient(colors: [tint.opacity(0.26), tint.opacity(0.0)]),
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
                    with: .color(theme.accentMain.opacity(0.22)),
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
                    Text(pingMs.map { "\($0)" } ?? "—")
                        .font(.system(size: 46, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(.white)
                        .contentTransition(.numericText())
                    Text(unitMs)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(theme.accentLight)
                } else {
                    Text(formatSpeed(mbps))
                        .font(.system(size: 46, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundColor(.white)
                        .contentTransition(.numericText())
                    Text(unitMbps)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(mbps > 0 ? theme.accentLight : .white.opacity(0.45))
                }

                Text(phaseCaption)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(.white.opacity(0.56))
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

/// Bespoke animated Liquid Glass Checkmark Seal for key activation screen (replaces full app icon)
public struct AnimatedCheckmarkSeal: View {
    public let theme: AppTheme
    public let reduceMotion: Bool

    @State private var circleScale: CGFloat = 0.72
    @State private var checkProgress: CGFloat = 0.0
    @State private var ringScale: CGFloat = 0.85
    @State private var ringOpacity: Double = 0.75

    public init(theme: AppTheme, reduceMotion: Bool) {
        self.theme = theme
        self.reduceMotion = reduceMotion
    }

    public var body: some View {
        ZStack {
            // Subtle expanding confirmation pulse ring
            Circle()
                .stroke(theme.accentLight.opacity(ringOpacity), lineWidth: 2)
                .frame(width: 96, height: 96)
                .scaleEffect(ringScale)

            // Outer glass bezel
            Circle()
                .fill(theme.accentDark.opacity(0.28))
                .overlay(
                    Circle()
                        .strokeBorder(
                            LinearGradient(
                                colors: [theme.accentLight.opacity(0.65), theme.accentMain.opacity(0.18)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.5
                        )
                )
                .frame(width: 96, height: 96)

            // Inner gradient medallion
            Circle()
                .fill(
                    LinearGradient(
                        colors: [theme.accentLight, theme.accentDark],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .overlay(
                    Circle()
                        .strokeBorder(Color.white.opacity(0.45), lineWidth: 1)
                )
                .frame(width: 76, height: 76)
                .shadow(color: theme.accentMain.opacity(0.48), radius: 20, y: 6)

            // Self-drawing crisp vector checkmark
            CheckmarkVectorShape()
                .trim(from: 0, to: checkProgress)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
                .frame(width: 34, height: 26)
        }
        .scaleEffect(circleScale)
        .onAppear {
            if reduceMotion {
                circleScale = 1.0
                checkProgress = 1.0
                ringOpacity = 0.0
            } else {
                withAnimation(.spring(duration: 0.48, bounce: 0.25)) {
                    circleScale = 1.0
                }
                withAnimation(.easeOut(duration: 0.42).delay(0.18)) {
                    checkProgress = 1.0
                }
                withAnimation(.easeOut(duration: 0.95).delay(0.12)) {
                    ringScale = 1.48
                    ringOpacity = 0.0
                }
            }
        }
    }
}

private struct CheckmarkVectorShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + rect.width * 0.06, y: rect.minY + rect.height * 0.54))
        p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.38, y: rect.maxY - rect.height * 0.06))
        p.addLine(to: CGPoint(x: rect.maxX - rect.width * 0.04, y: rect.minY + rect.height * 0.08))
        return p
    }
}

/// Signature 0.85s Apple-Keynote Launch Splash Reveal (clean glass V + glint -> fades into Home)
public struct VergeLaunchSplashOverlay: View {
    public let theme: AppTheme
    public let reduceMotion: Bool
    public let onFinished: () -> Void

    @State private var logoScale: CGFloat = 0.82
    @State private var logoOpacity: Double = 0.0
    @State private var logoBlur: CGFloat = 8.0
    @State private var wordmarkOpacity: Double = 0.0
    @State private var shimmerTrigger: Int = 0
    @State private var overlayOpacity: Double = 1.0

    public init(theme: AppTheme, reduceMotion: Bool, onFinished: @escaping () -> Void) {
        self.theme = theme
        self.reduceMotion = reduceMotion
        self.onFinished = onFinished
    }

    public var body: some View {
        ZStack {
            Color(red: 0.014, green: 0.018, blue: 0.016)
                .ignoresSafeArea()

            // Soft theme aura glow behind the V
            RadialGradient(
                colors: [theme.accentMain.opacity(0.24), theme.accentDark.opacity(0.06), .clear],
                center: .center,
                startRadius: 12,
                endRadius: 210
            )
            .ignoresSafeArea()
            .opacity(logoOpacity)

            VStack(spacing: 18) {
                ZStack {
                    if let iconImg = EarthAssetCache.icon(for: theme) {
                        Image(uiImage: iconImg)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 96, height: 96)
                            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                            .overlay(
                                SpecularSweepOverlay(trigger: shimmerTrigger, reduceMotion: reduceMotion)
                                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                            )
                            .shadow(color: theme.accentMain.opacity(0.45), radius: 26, y: 8)
                    } else {
                        Image(systemName: "checkmark.shield.fill")
                            .font(.system(size: 52, weight: .semibold))
                            .foregroundStyle(LinearGradient(colors: [theme.accentLight, theme.accentMain], startPoint: .top, endPoint: .bottom))
                    }
                }
                .scaleEffect(logoScale)
                .opacity(logoOpacity)
                .blur(radius: logoBlur)

                Text("VERGE")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .tracking(6.0)
                    .foregroundColor(.white.opacity(0.86))
                    .opacity(wordmarkOpacity)
            }
        }
        .opacity(overlayOpacity)
        .allowsHitTesting(overlayOpacity > 0.1)
        .onAppear {
            if reduceMotion {
                onFinished()
                return
            }
            withAnimation(.spring(duration: 0.48, bounce: 0.15)) {
                logoScale = 1.0
                logoOpacity = 1.0
                logoBlur = 0.0
            }
            withAnimation(.easeOut(duration: 0.34).delay(0.14)) {
                wordmarkOpacity = 1.0
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
                shimmerTrigger += 1
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.72) {
                withAnimation(.easeInOut(duration: 0.30)) {
                    logoScale = 1.06
                    overlayOpacity = 0.0
                }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.05) {
                onFinished()
            }
        }
    }
}

