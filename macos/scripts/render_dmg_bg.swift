import AppKit
import CoreGraphics
import Foundation

// Renders a crisp Retina (@1x + @2x) Finder DMG installer background for Verge.
// Usage: render_dmg_bg <out_1x.png> <out_2x.png> [badge_text] [app_title] [en|ru]

let args = CommandLine.arguments
guard args.count >= 3 else {
    fputs("Usage: render_dmg_bg <out_1x.png> <out_2x.png> [badge_text] [app_title] [en|ru]\n", stderr)
    exit(1)
}

let out1x    = args[1]
let out2x    = args[2]
let badgeTxt = args.count >= 4 && !args[3].isEmpty ? args[3] : "v1.4"
let appTitle = args.count >= 5 && !args[4].isEmpty ? args[4] : "Verge"
let lang     = (args.count >= 6 && args[5].lowercased() == "ru") ? "ru" : "en"

let W: CGFloat = 660
let H: CGFloat = 420

func cgColor(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [r, g, b, a])!
}

func roundedRectPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func render(scale: CGFloat, to path: String) {
    let pxW = Int(W * scale)
    let pxH = Int(H * scale)

    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pxW,
        pixelsHigh: pxH,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fputs("Failed to create bitmap rep\n", stderr)
        exit(1)
    }

    rep.size = NSSize(width: W, height: H)
    NSGraphicsContext.saveGraphicsState()
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        fputs("Failed to create graphics context\n", stderr)
        exit(1)
    }
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // Flip to top-left coordinate system matching Finder icon coordinates
    ctx.translateBy(x: 0, y: H)
    ctx.scaleBy(x: 1, y: -1)

    let cs = CGColorSpaceCreateDeviceRGB()

    // 1. Deep obsidian-to-emerald base vertical gradient
    if let bgGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            cgColor(0.031, 0.145, 0.090, 1.0), // Rich deep emerald top
            cgColor(0.020, 0.075, 0.051, 1.0), // Mid obsidian-pine
            cgColor(0.012, 0.024, 0.020, 1.0)  // Deep obsidian bottom
        ] as CFArray,
        locations: [0.0, 0.48, 1.0]
    ) {
        ctx.drawLinearGradient(bgGrad, start: CGPoint(x: W * 0.5, y: 0), end: CGPoint(x: W * 0.5, y: H), options: [])
    }

    // 2. Soft top atmospheric emerald glow
    if let topGlow = CGGradient(
        colorsSpace: cs,
        colors: [
            cgColor(0.14, 0.85, 0.49, 0.28),
            cgColor(0.10, 0.65, 0.39, 0.10),
            cgColor(0.04, 0.25, 0.16, 0.0)
        ] as CFArray,
        locations: [0.0, 0.45, 1.0]
    ) {
        ctx.drawRadialGradient(
            topGlow,
            startCenter: CGPoint(x: W * 0.5, y: -20),
            startRadius: 10,
            endCenter: CGPoint(x: W * 0.5, y: 30),
            endRadius: 360,
            options: [.drawsAfterEndLocation]
        )
    }

    // 3. Subtle directional bridge glow behind center arrows
    if let midGlow = CGGradient(
        colorsSpace: cs,
        colors: [
            cgColor(0.28, 0.90, 0.64, 0.14),
            cgColor(0.16, 0.72, 0.46, 0.04),
            cgColor(0.0, 0.0, 0.0, 0.0)
        ] as CFArray,
        locations: [0.0, 0.52, 1.0]
    ) {
        ctx.drawRadialGradient(
            midGlow,
            startCenter: CGPoint(x: W * 0.5, y: 218),
            startRadius: 8,
            endCenter: CGPoint(x: W * 0.5, y: 218),
            endRadius: 215,
            options: []
        )
    }

    // 4. Soft ambient pedestal halos (clean Liquid Glass look without concentric rings)
    for glowCenter in [CGPoint(x: 174, y: 212), CGPoint(x: 486, y: 212)] {
        if let pg = CGGradient(
            colorsSpace: cs,
            colors: [
                cgColor(0.24, 0.88, 0.56, 0.10),
                cgColor(0.0, 0.0, 0.0, 0.0)
            ] as CFArray,
            locations: [0.0, 1.0]
        ) {
            ctx.drawRadialGradient(pg, startCenter: glowCenter, startRadius: 12, endCenter: glowCenter, endRadius: 125, options: [])
        }
    }

    // 5. Subtle atmospheric Earth horizon rim along the bottom (arch rises cleanly above footer text)
    ctx.saveGState()
    let earthR: CGFloat = 820
    let earthCenter = CGPoint(x: W * 0.5, y: H + earthR - 46)
    let earthRect = CGRect(x: earthCenter.x - earthR, y: earthCenter.y - earthR, width: earthR * 2, height: earthR * 2)
    ctx.setFillColor(cgColor(0.014, 0.044, 0.032, 0.85))
    ctx.fillEllipse(in: earthRect)
    ctx.setStrokeColor(cgColor(0.38, 0.94, 0.69, 0.28))
    ctx.setLineWidth(1.25)
    ctx.strokeEllipse(in: earthRect)
    ctx.restoreGState()

    // 6. Two symmetrical Liquid Glass drop-zone pedestals (left: Verge.app, right: Applications)
    // Finder icon centers: left=(174, 212), right=(486, 212), icon size=112
    let leftCenter  = CGPoint(x: 174, y: 212)
    let rightCenter = CGPoint(x: 486, y: 212)
    let cardSize: CGFloat = 148
    let cardRadius: CGFloat = 34

    func drawPedestal(center: CGPoint, dashedAccent: Bool) {
        let rect = CGRect(x: center.x - cardSize / 2, y: center.y - cardSize / 2, width: cardSize, height: cardSize)
        let path = roundedRectPath(rect, radius: cardRadius)

        ctx.saveGState()
        // Subtle pedestal drop shadow
        ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 24, color: cgColor(0, 0, 0, 0.45))
        ctx.addPath(path)
        ctx.setFillColor(cgColor(1, 1, 1, dashedAccent ? 0.048 : 0.062))
        ctx.fillPath()
        ctx.restoreGState()

        // Inner top specular wash
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        if let glassGrad = CGGradient(
            colorsSpace: cs,
            colors: [
                cgColor(1, 1, 1, 0.11),
                cgColor(0.32, 0.90, 0.62, 0.03),
                cgColor(0, 0, 0, 0.08)
            ] as CFArray,
            locations: [0.0, 0.42, 1.0]
        ) {
            ctx.drawLinearGradient(
                glassGrad,
                start: CGPoint(x: rect.midX, y: rect.minY),
                end: CGPoint(x: rect.midX, y: rect.maxY),
                options: []
            )
        }
        ctx.restoreGState()

        // Crisp border (or dashed drop-zone border on Applications side)
        ctx.saveGState()
        ctx.addPath(path)
        if dashedAccent {
            ctx.setStrokeColor(cgColor(0.41, 0.94, 0.66, 0.34))
            ctx.setLineWidth(1.25)
            ctx.setLineDash(phase: 0, lengths: [6, 5])
        } else {
            ctx.setStrokeColor(cgColor(1, 1, 1, 0.18))
            ctx.setLineWidth(1.0)
        }
        ctx.strokePath()
        ctx.restoreGState()
    }

    drawPedestal(center: leftCenter, dashedAccent: false)
    drawPedestal(center: rightCenter, dashedAccent: true)

    // 7. Center bidirectional orbital arcs + glowing gradient chevron flow (left -> right)
    let midX = W * 0.5
    let midY: CGFloat = 212

    // Subtle upper & lower directional orbital guide arcs ("туда-сюда" flow accents)
    ctx.saveGState()
    let upperArc = CGMutablePath()
    upperArc.move(to: CGPoint(x: 262, y: midY - 28))
    upperArc.addQuadCurve(to: CGPoint(x: 398, y: midY - 28), control: CGPoint(x: midX, y: midY - 52))
    ctx.addPath(upperArc)
    ctx.setStrokeColor(cgColor(0.41, 0.94, 0.66, 0.36))
    ctx.setLineWidth(1.3)
    ctx.setLineDash(phase: 0, lengths: [4, 4])
    ctx.strokePath()

    // Right-pointing tiny arrowhead at end of upper arc
    ctx.setLineDash(phase: 0, lengths: [])
    let upTip = CGMutablePath()
    upTip.move(to: CGPoint(x: 392, y: midY - 33))
    upTip.addLine(to: CGPoint(x: 400, y: midY - 28))
    upTip.addLine(to: CGPoint(x: 391, y: midY - 24))
    ctx.addPath(upTip)
    ctx.setStrokeColor(cgColor(0.55, 0.98, 0.76, 0.72))
    ctx.setLineWidth(1.6)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()

    let lowerArc = CGMutablePath()
    lowerArc.move(to: CGPoint(x: 398, y: midY + 28))
    lowerArc.addQuadCurve(to: CGPoint(x: 262, y: midY + 28), control: CGPoint(x: midX, y: midY + 52))
    ctx.addPath(lowerArc)
    ctx.setStrokeColor(cgColor(0.32, 0.84, 0.62, 0.24))
    ctx.setLineWidth(1.2)
    ctx.setLineDash(phase: 0, lengths: [4, 4])
    ctx.strokePath()

    // Left-pointing tiny arrowhead at end of lower return arc
    ctx.setLineDash(phase: 0, lengths: [])
    let lowTip = CGMutablePath()
    lowTip.move(to: CGPoint(x: 268, y: midY + 33))
    lowTip.addLine(to: CGPoint(x: 260, y: midY + 28))
    lowTip.addLine(to: CGPoint(x: 269, y: midY + 24))
    ctx.addPath(lowTip)
    ctx.setStrokeColor(cgColor(0.45, 0.92, 0.70, 0.52))
    ctx.setLineWidth(1.5)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()

    // Central glass pill housing triple glowing forward chevrons (>>>)
    let pillRect = CGRect(x: midX - 58, y: midY - 20, width: 116, height: 40)
    let pillPath = roundedRectPath(pillRect, radius: 20)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: 6), blur: 16, color: cgColor(0, 0, 0, 0.42))
    ctx.addPath(pillPath)
    ctx.setFillColor(cgColor(0.05, 0.14, 0.10, 0.84))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(pillPath)
    ctx.setStrokeColor(cgColor(0.41, 0.94, 0.66, 0.34))
    ctx.setLineWidth(1.0)
    ctx.strokePath()
    ctx.restoreGState()

    // Glowing horizontal stem + 3 progressive chevrons inside pill
    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    let chevrons: [(CGFloat, CGFloat, CGColor)] = [
        (midX - 24, 2.2, cgColor(0.24, 0.78, 0.49, 0.52)),
        (midX - 4,  2.5, cgColor(0.41, 0.94, 0.66, 0.82)),
        (midX + 16, 2.8, cgColor(0.92, 1.00, 0.96, 0.98))
    ]
    for (cx, lw, col) in chevrons {
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: 8, color: cgColor(0.32, 0.94, 0.62, 0.55))
        let p = CGMutablePath()
        p.move(to: CGPoint(x: cx - 6, y: midY - 8.5))
        p.addLine(to: CGPoint(x: cx + 4, y: midY))
        p.addLine(to: CGPoint(x: cx - 6, y: midY + 8.5))
        ctx.addPath(p)
        ctx.setStrokeColor(col)
        ctx.setLineWidth(lw)
        ctx.strokePath()
        ctx.restoreGState()
    }
    ctx.restoreGState()

    // 8. Top Header Typography (drawn in standard Cocoa coordinates via NSAttributedString)
    ctx.saveGState()
    // Unflip for clean NSString drawing
    ctx.scaleBy(x: 1, y: -1)
    ctx.translateBy(x: 0, y: -H)

    let titleFont = NSFont.systemFont(ofSize: 27, weight: .bold)
    let titleAttrs: [NSAttributedString.Key: Any] = [
        .font: titleFont,
        .foregroundColor: NSColor(calibratedWhite: 1.0, alpha: 0.97),
        .kern: -0.4
    ]
    let titleStr = NSAttributedString(string: appTitle, attributes: titleAttrs)
    let titleSz = titleStr.size()

    let badgeFont = NSFont.monospacedSystemFont(ofSize: 11.5, weight: .semibold)
    let badgeAttrs: [NSAttributedString.Key: Any] = [
        .font: badgeFont,
        .foregroundColor: NSColor(calibratedRed: 0.48, green: 0.96, blue: 0.72, alpha: 1.0)
    ]
    let badgeStr = NSAttributedString(string: badgeTxt, attributes: badgeAttrs)
    let badgeSz = badgeStr.size()
    let badgePadX: CGFloat = 10
    let badgeW = badgeSz.width + badgePadX * 2
    let badgeH: CGFloat = 22
    let gap: CGFloat = 10

    let totalHeadW = titleSz.width + gap + badgeW
    let headStartX = (W - totalHeadW) * 0.5
    let headTopY: CGFloat = H - 64 // Cocoa Y from bottom

    titleStr.draw(at: NSPoint(x: headStartX, y: headTopY))

    let badgeRect = CGRect(
        x: headStartX + titleSz.width + gap,
        y: headTopY + (titleSz.height - badgeH) * 0.5 - 1,
        width: badgeW,
        height: badgeH
    )
    let badgePath = roundedRectPath(badgeRect, radius: badgeH * 0.5)
    ctx.addPath(badgePath)
    ctx.setFillColor(cgColor(0.16, 0.72, 0.44, 0.22))
    ctx.fillPath()
    ctx.addPath(badgePath)
    ctx.setStrokeColor(cgColor(0.41, 0.94, 0.66, 0.48))
    ctx.setLineWidth(1.0)
    ctx.strokePath()
    badgeStr.draw(at: NSPoint(x: badgeRect.minX + badgePadX, y: badgeRect.minY + (badgeH - badgeSz.height) * 0.5 + 0.5))

    let subFont = NSFont.systemFont(ofSize: 13.5, weight: .medium)
    let subAttrs: [NSAttributedString.Key: Any] = [
        .font: subFont,
        .foregroundColor: NSColor(calibratedWhite: 1.0, alpha: 0.66)
    ]
    let subText = lang == "ru"
        ? "Перетащите \(appTitle) в Applications для установки"
        : "Drag \(appTitle) into Applications to install"
    let subStr = NSAttributedString(string: subText, attributes: subAttrs)
    let subSz = subStr.size()
    subStr.draw(at: NSPoint(x: (W - subSz.width) * 0.5, y: H - 92))

    // Bottom quiet technical footer (sits cleanly inside Earth horizon dome)
    let footFont = NSFont.monospacedSystemFont(ofSize: 10.5, weight: .medium)
    let footAttrs: [NSAttributedString.Key: Any] = [
        .font: footFont,
        .foregroundColor: NSColor(calibratedWhite: 1.0, alpha: 0.44)
    ]
    let footStr = NSAttributedString(string: "SABLE v1  ·  Kestrel v6  ·  Pure C99  ·  macOS 14+", attributes: footAttrs)
    let footSz = footStr.size()
    footStr.draw(at: NSPoint(x: (W - footSz.width) * 0.5, y: 12))

    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()

    guard let png = rep.representation(using: .png, properties: [:]) else {
        fputs("Failed to encode PNG\n", stderr)
        exit(1)
    }
    do {
        try png.write(to: URL(fileURLWithPath: path))
    } catch {
        fputs("Failed to write \(path): \(error)\n", stderr)
        exit(1)
    }
}

render(scale: 1.0, to: out1x)
render(scale: 2.0, to: out2x)
