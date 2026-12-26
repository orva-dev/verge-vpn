import AppKit
import CoreGraphics
import Foundation

// Generates a crisp flagship hero banner for README.md / README.ru.md (1600x520 PNG)
// showcasing Verge's 3 Liquid Glass icons (Cobalt, Emerald, Amber), orbital glow, and typography.
// Usage: render_readme_hero <emerald.png> <cobalt.png> <amber.png> <out.png> [en|ru]

let args = CommandLine.arguments
guard args.count >= 5 else {
    fputs("Usage: render_readme_hero <emerald.png> <cobalt.png> <amber.png> <out.png> [en|ru]\n", stderr)
    exit(1)
}

let emeraldPath = args[1]
let cobaltPath  = args[2]
let amberPath   = args[3]
let outPath     = args[4]
let lang        = (args.count >= 6 && args[5].lowercased() == "ru") ? "ru" : "en"

let W: CGFloat = 1600
let H: CGFloat = 520

func cgColor(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1.0) -> CGColor {
    CGColor(colorSpace: CGColorSpaceCreateDeviceRGB(), components: [r, g, b, a])!
}

func roundedRect(_ rect: CGRect, r: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
}

guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: Int(W),
    pixelsHigh: Int(H),
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else { exit(1) }

rep.size = NSSize(width: W, height: H)
NSGraphicsContext.saveGraphicsState()
guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else { exit(1) }
NSGraphicsContext.current = nsCtx
let ctx = nsCtx.cgContext
ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)
ctx.interpolationQuality = .high

let cs = CGColorSpaceCreateDeviceRGB()

// Clip entire banner to clean 36px rounded card for dark/light GitHub rendering
let outerRect = CGRect(x: 0, y: 0, width: W, height: H)
let outerPath = roundedRect(outerRect, r: 36)
ctx.addPath(outerPath)
ctx.clip()

// 1. Deep obsidian-emerald gradient background
if let bg = CGGradient(
    colorsSpace: cs,
    colors: [
        cgColor(0.015, 0.025, 0.022, 1.0), // bottom
        cgColor(0.022, 0.088, 0.060, 1.0), // mid
        cgColor(0.032, 0.165, 0.100, 1.0)  // top
    ] as CFArray,
    locations: [0.0, 0.55, 1.0]
) {
    ctx.drawLinearGradient(bg, start: CGPoint(x: W * 0.5, y: 0), end: CGPoint(x: W * 0.5, y: H), options: [])
}

// 2. Ambient theme glows behind the 3 icons on the right half
let glows: [(CGPoint, CGColor, CGFloat)] = [
    (CGPoint(x: 1185, y: 268), cgColor(0.16, 0.88, 0.52, 0.30), 280), // Emerald center
    (CGPoint(x: 1015, y: 242), cgColor(0.16, 0.58, 0.98, 0.18), 210), // Cobalt left
    (CGPoint(x: 1355, y: 242), cgColor(0.96, 0.68, 0.18, 0.17), 210)  // Amber right
]
for (pt, col, rad) in glows {
    if let g = CGGradient(colorsSpace: cs, colors: [col, cgColor(0, 0, 0, 0)] as CFArray, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(g, startCenter: pt, startRadius: 10, endCenter: pt, endRadius: rad, options: [])
    }
}

// 3. Concentric orbital rings & glowing route arc spanning from left typography to right icon cluster
ctx.saveGState()
let orbitCenter = CGPoint(x: 1185, y: 264)
for (rad, alpha) in [(170.0, 0.16), (255.0, 0.10), (350.0, 0.055)] as [(CGFloat, CGFloat)] {
    ctx.setStrokeColor(cgColor(0.42, 0.95, 0.72, alpha))
    ctx.setLineWidth(1.5)
    ctx.strokeEllipse(in: CGRect(x: orbitCenter.x - rad, y: orbitCenter.y - rad, width: rad * 2, height: rad * 2))
}

// Subtle bottom planetary horizon curve
let planetR: CGFloat = 1950
let planetC = CGPoint(x: W * 0.5, y: -planetR + 74)
let planetRect = CGRect(x: planetC.x - planetR, y: planetC.y - planetR, width: planetR * 2, height: planetR * 2)
ctx.setFillColor(cgColor(0.020, 0.064, 0.046, 0.55))
ctx.fillEllipse(in: planetRect)
ctx.setStrokeColor(cgColor(0.42, 0.95, 0.72, 0.25))
ctx.setLineWidth(1.8)
ctx.strokeEllipse(in: planetRect)

// Glowing route arc sweeping cleanly from the horizon up toward the icon cluster (zero text overlap)
let arc = CGMutablePath()
arc.move(to: CGPoint(x: 680, y: 74))
arc.addQuadCurve(to: CGPoint(x: 1185, y: 120), control: CGPoint(x: 910, y: 185))
ctx.addPath(arc)
ctx.setStrokeColor(cgColor(0.42, 0.95, 0.72, 0.24))
ctx.setLineWidth(2.0)
ctx.setLineDash(phase: 0, lengths: [7, 7])
ctx.strokePath()
ctx.restoreGState()

// 4. Draw 3 Liquid Glass app icons fanned cleanly on the right side
func drawIcon(_ path: String, center: CGPoint, size: CGFloat, angleDeg: CGFloat, shadowAlpha: CGFloat) {
    guard let img = NSImage(contentsOfFile: path) else { return }
    ctx.saveGState()
    ctx.translateBy(x: center.x, y: center.y)
    ctx.rotate(by: angleDeg * .pi / 180.0)
    ctx.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: cgColor(0, 0, 0, shadowAlpha))
    img.draw(in: NSRect(x: -size * 0.5, y: -size * 0.5, width: size, height: size))
    ctx.restoreGState()
}

drawIcon(cobaltPath,  center: CGPoint(x: 1020, y: 252), size: 215, angleDeg:  9.0, shadowAlpha: 0.55)
drawIcon(amberPath,   center: CGPoint(x: 1350, y: 252), size: 215, angleDeg: -9.0, shadowAlpha: 0.55)
drawIcon(emeraldPath, center: CGPoint(x: 1185, y: 268), size: 280, angleDeg:  0.0, shadowAlpha: 0.68)

// 5. Left-side crisp editorial typography
let leftX: CGFloat = 96

// Top pill badge
let pillText = "OPEN SOURCE  ·  VERGE v1.3"
let pillAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.monospacedSystemFont(ofSize: 16, weight: .semibold),
    .foregroundColor: NSColor(calibratedRed: 0.48, green: 0.96, blue: 0.72, alpha: 1.0),
    .kern: 1.0
]
let pillStr = NSAttributedString(string: pillText, attributes: pillAttrs)
let pillSz = pillStr.size()
let pillRect = CGRect(x: leftX, y: 376, width: pillSz.width + 32, height: 36)
let pillP = roundedRect(pillRect, r: 18)
ctx.addPath(pillP)
ctx.setFillColor(cgColor(0.16, 0.75, 0.46, 0.18))
ctx.fillPath()
ctx.addPath(pillP)
ctx.setStrokeColor(cgColor(0.42, 0.95, 0.70, 0.44))
ctx.setLineWidth(1.2)
ctx.strokePath()
pillStr.draw(at: NSPoint(x: pillRect.minX + 16, y: pillRect.minY + (pillRect.height - pillSz.height) * 0.5 + 1))

// Title: Verge
let titleAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 82, weight: .bold),
    .foregroundColor: NSColor.white,
    .kern: -2.0
]
NSAttributedString(string: "Verge", attributes: titleAttrs)
    .draw(at: NSPoint(x: leftX - 3, y: 266))

// Subtitle
let subAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: lang == "ru" ? 23 : 24, weight: .medium),
    .foregroundColor: NSColor(calibratedWhite: 1.0, alpha: 0.78)
]
let subLine1 = lang == "ru"
    ? "Шифрованный C99-туннель без внешних зависимостей"
    : "Zero-dependency C99 encrypted tunnel stack"
NSAttributedString(string: subLine1, attributes: subAttrs)
    .draw(at: NSPoint(x: leftX, y: 218))

let sub2Attrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 19.5, weight: .regular),
    .foregroundColor: NSColor(calibratedWhite: 1.0, alpha: 0.54)
]
let subLine2 = lang == "ru"
    ? "SABLE v1 · Kestrel v6 · Нативные macOS и iOS · OpenWrt"
    : "SABLE v1 · Kestrel v6 · Native macOS & iOS · OpenWrt"
NSAttributedString(string: subLine2, attributes: sub2Attrs)
    .draw(at: NSPoint(x: leftX, y: 182))

// Bottom 3 spec chips
let chips = lang == "ru"
    ? ["2.08 Гбит/с AEAD", "Маскировка TLS 1.3", "0 зависимостей"]
    : ["2.08 Gbps AEAD", "TLS 1.3 Camouflage", "0 External Deps"]
var chipX = leftX
for chip in chips {
    let cAttrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedSystemFont(ofSize: 14.5, weight: .medium),
        .foregroundColor: NSColor(calibratedWhite: 1.0, alpha: 0.86)
    ]
    let cStr = NSAttributedString(string: chip, attributes: cAttrs)
    let cSz = cStr.size()
    let cRect = CGRect(x: chipX, y: 98, width: cSz.width + 28, height: 34)
    let cPath = roundedRect(cRect, r: 10)
    ctx.addPath(cPath)
    ctx.setFillColor(cgColor(1, 1, 1, 0.065))
    ctx.fillPath()
    ctx.addPath(cPath)
    ctx.setStrokeColor(cgColor(1, 1, 1, 0.16))
    ctx.setLineWidth(1.0)
    ctx.strokePath()
    cStr.draw(at: NSPoint(x: cRect.minX + 14, y: cRect.minY + (cRect.height - cSz.height) * 0.5 + 1))
    chipX += cRect.width + 12
}

// Subtle crisp inner glass border around whole banner
ctx.addPath(roundedRect(CGRect(x: 1, y: 1, width: W - 2, height: H - 2), r: 35))
ctx.setStrokeColor(cgColor(1, 1, 1, 0.14))
ctx.setLineWidth(2.0)
ctx.strokePath()

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else { exit(1) }
try png.write(to: URL(fileURLWithPath: outPath))
