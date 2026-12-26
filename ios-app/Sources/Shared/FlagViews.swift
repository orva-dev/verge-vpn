import SwiftUI

public enum CountryCode: String, CaseIterable, Identifiable, Sendable {
    case us = "US"
    case se = "SE"
    case gb = "GB"
    case de = "DE"
    case fi = "FI"
    case jp = "JP"

    public var id: String { rawValue }
}

public struct CircularFlagView: View {
    public let code: CountryCode
    public var size: CGFloat = 36

    public init(code: CountryCode, size: CGFloat = 36) {
        self.code = code
        self.size = size
    }

    public var body: some View {
        Canvas { ctx, sz in
            let rect = CGRect(origin: .zero, size: sz)
            switch code {
            case .us:
                let stripeH = sz.height / 13.0
                for i in 0..<13 {
                    let r = CGRect(x: 0, y: CGFloat(i) * stripeH, width: sz.width, height: stripeH + 0.5)
                    ctx.fill(Path(r), with: .color(i % 2 == 0
                        ? Color(red: 0.78, green: 0.16, blue: 0.21)
                        : Color(red: 0.96, green: 0.97, blue: 0.98)))
                }
                let canton = CGRect(x: 0, y: 0, width: sz.width * 0.50, height: stripeH * 7.0)
                ctx.fill(Path(canton), with: .color(Color(red: 0.11, green: 0.22, blue: 0.48)))
                for row in 0..<4 {
                    for col in 0..<4 {
                        let cx = sz.width * (0.09 + CGFloat(col) * 0.105 + (row % 2 == 1 ? 0.045 : 0))
                        let cy = sz.height * (0.08 + CGFloat(row) * 0.115)
                        let dot = CGRect(x: cx, y: cy, width: sz.width * 0.042, height: sz.width * 0.042)
                        ctx.fill(Path(ellipseIn: dot), with: .color(.white.opacity(0.95)))
                    }
                }

            case .gb:
                ctx.fill(Path(rect), with: .color(Color(red: 0.05, green: 0.16, blue: 0.44)))
                var d1 = Path(); d1.move(to: .zero); d1.addLine(to: CGPoint(x: sz.width, y: sz.height))
                var d2 = Path(); d2.move(to: CGPoint(x: sz.width, y: 0)); d2.addLine(to: CGPoint(x: 0, y: sz.height))
                ctx.stroke(d1, with: .color(.white), lineWidth: sz.width * 0.17)
                ctx.stroke(d2, with: .color(.white), lineWidth: sz.width * 0.17)
                ctx.stroke(d1, with: .color(Color(red: 0.80, green: 0.12, blue: 0.19)), lineWidth: sz.width * 0.08)
                ctx.stroke(d2, with: .color(Color(red: 0.80, green: 0.12, blue: 0.19)), lineWidth: sz.width * 0.08)
                ctx.fill(Path(CGRect(x: 0, y: sz.height * 0.37, width: sz.width, height: sz.height * 0.26)), with: .color(.white))
                ctx.fill(Path(CGRect(x: sz.width * 0.37, y: 0, width: sz.width * 0.26, height: sz.height)), with: .color(.white))
                ctx.fill(Path(CGRect(x: 0, y: sz.height * 0.42, width: sz.width, height: sz.height * 0.16)), with: .color(Color(red: 0.80, green: 0.12, blue: 0.19)))
                ctx.fill(Path(CGRect(x: sz.width * 0.42, y: 0, width: sz.width * 0.16, height: sz.height)), with: .color(Color(red: 0.80, green: 0.12, blue: 0.19)))

            case .se:
                ctx.fill(Path(rect), with: .color(Color(red: 0.02, green: 0.36, blue: 0.67)))
                let yellow = Color(red: 0.99, green: 0.80, blue: 0.08)
                ctx.fill(Path(CGRect(x: 0, y: sz.height * 0.40, width: sz.width, height: sz.height * 0.20)), with: .color(yellow))
                ctx.fill(Path(CGRect(x: sz.width * 0.30, y: 0, width: sz.width * 0.20, height: sz.height)), with: .color(yellow))

            case .de:
                let h = sz.height / 3.0
                ctx.fill(Path(CGRect(x: 0, y: 0, width: sz.width, height: h + 0.5)), with: .color(Color(red: 0.09, green: 0.09, blue: 0.10)))
                ctx.fill(Path(CGRect(x: 0, y: h, width: sz.width, height: h + 0.5)), with: .color(Color(red: 0.82, green: 0.15, blue: 0.16)))
                ctx.fill(Path(CGRect(x: 0, y: h * 2, width: sz.width, height: h + 0.5)), with: .color(Color(red: 0.96, green: 0.78, blue: 0.18)))

            case .fi:
                ctx.fill(Path(rect), with: .color(.white))
                let crossColor = Color(red: 0.05, green: 0.25, blue: 0.56)
                ctx.fill(Path(CGRect(x: 0, y: sz.height * 0.37, width: sz.width, height: sz.height * 0.26)), with: .color(crossColor))
                ctx.fill(Path(CGRect(x: sz.width * 0.28, y: 0, width: sz.width * 0.24, height: sz.height)), with: .color(crossColor))

            case .jp:
                ctx.fill(Path(rect), with: .color(Color(red: 0.97, green: 0.97, blue: 0.98)))
                let r = sz.width * 0.28
                let circle = CGRect(x: (sz.width - r * 2) / 2, y: (sz.height - r * 2) / 2, width: r * 2, height: r * 2)
                ctx.fill(Path(ellipseIn: circle), with: .color(Color(red: 0.78, green: 0.10, blue: 0.20)))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(
            Circle()
                .fill(
                    LinearGradient(
                        colors: [Color.white.opacity(0.18), Color.clear, Color.black.opacity(0.16)],
                        startPoint: .top, endPoint: .bottom
                    )
                )
        )
        .overlay(Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 1))
        .shadow(color: .black.opacity(0.32), radius: 4, y: 2)
    }
}

public struct SignalBarsView: View {
    public let bars: Int
    public let accent: Color

    public init(bars: Int, accent: Color) {
        self.bars = bars
        self.accent = accent
    }

    public var body: some View {
        HStack(alignment: .bottom, spacing: 2.5) {
            ForEach(0..<4, id: \.self) { idx in
                RoundedRectangle(cornerRadius: 1)
                    .fill(idx < bars ? accent : Color.white.opacity(0.18))
                    .frame(width: 2.5, height: CGFloat(5 + idx * 3))
            }
        }
        .frame(height: 14, alignment: .bottom)
    }
}
