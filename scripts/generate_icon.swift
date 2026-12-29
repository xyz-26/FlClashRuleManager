import Foundation
import AppKit
import CoreGraphics

// Usage: swift scripts/generate_icon.swift <output-icns-path> [preview-png-path]
let args = CommandLine.arguments
let outputICNS = args.count > 1 ? args[1] : "Resources/AppIcon.icns"
let previewPNG = args.count > 2 ? args[2] : nil

func rgba(_ hex: UInt32, _ alpha: CGFloat = 1.0) -> CGColor {
    let r = CGFloat((hex >> 16) & 0xFF) / 255.0
    let g = CGFloat((hex >> 8) & 0xFF) / 255.0
    let b = CGFloat(hex & 0xFF) / 255.0
    return CGColor(srgbRed: r, green: g, blue: b, alpha: alpha)
}

func makeRoundedRectPath(_ rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func drawIcon(pixelSize: Int) -> NSBitmapImageRep {
    let s = CGFloat(pixelSize)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: s, height: s)

    NSGraphicsContext.saveGraphicsState()
    let nsCtx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS standard icon inset (~9.7% each side)
    let inset = s * 0.097
    let cardRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = cardRect.width * 0.225
    let cardPath = makeRoundedRectPath(cardRect, radius: cornerRadius)

    // Soft outer drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.022),
        blur: s * 0.045,
        color: rgba(0x0B1530, 0.34)
    )
    ctx.addPath(cardPath)
    ctx.setFillColor(rgba(0x1E3A8A, 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle for gradient + motif
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    // Rich diagonal gradient: deep royal indigo -> vivid azure -> bright teal
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let colors = [rgba(0x172554), rgba(0x2563EB), rgba(0x06B6D4)] as CFArray
    let locations: [CGFloat] = [0.0, 0.52, 1.0]
    let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: locations)!
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: cardRect.minX, y: cardRect.maxY),
        end: CGPoint(x: cardRect.maxX, y: cardRect.minY),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    // Subtle top ambient sheen
    let sheenColors = [rgba(0xFFFFFF, 0.24), rgba(0xFFFFFF, 0.0)] as CFArray
    let sheenGrad = CGGradient(colorsSpace: colorSpace, colors: sheenColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        sheenGrad,
        start: CGPoint(x: cardRect.midX, y: cardRect.maxY),
        end: CGPoint(x: cardRect.midX, y: cardRect.minY + cardRect.height * 0.45),
        options: []
    )

    // Foreground soft radial glow behind the routing hub
    let glowColors = [rgba(0x67E8F9, 0.25), rgba(0x67E8F9, 0.0)] as CFArray
    let glowGrad = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0])!
    ctx.drawRadialGradient(
        glowGrad,
        startCenter: CGPoint(x: s * 0.62, y: s * 0.50),
        startRadius: 0,
        endCenter: CGPoint(x: s * 0.62, y: s * 0.50),
        endRadius: s * 0.34,
        options: []
    )

    // Motif: 2x2 app grid on the left, smooth Bezier routing lines, 3 colored destination nodes on the right
    let tileSize = s * 0.115
    let tileGap = s * 0.042
    let tileRadius = tileSize * 0.26
    let gridLeft = s * 0.220
    let gridBottom = s * 0.50 - tileSize - tileGap * 0.5

    let tiles: [(CGFloat, CGFloat, CGFloat)] = [
        (gridLeft, gridBottom + tileSize + tileGap, 0.96),                  // top-left
        (gridLeft + tileSize + tileGap, gridBottom + tileSize + tileGap, 0.80), // top-right
        (gridLeft, gridBottom, 0.80),                                        // bottom-left
        (gridLeft + tileSize + tileGap, gridBottom, 0.96)                    // bottom-right
    ]

    // Routing curves from hub (right edge of 2x2 grid) to 3 target nodes
    let hubX = gridLeft + tileSize * 2 + tileGap + s * 0.025
    let hubY = s * 0.50
    let targetX = s * 0.725
    let targets: [(CGFloat, UInt32, UInt32)] = [
        (s * 0.675, 0x10B981, 0xA7F3D0), // Emerald (DIRECT)
        (s * 0.500, 0x0EA5E9, 0xBAE6FD), // Sky Blue (Proxy Group)
        (s * 0.325, 0xF59E0B, 0xFEF3C7)  // Amber (Rule/Node)
    ]

    let strokeWidth = max(1.0, s * 0.030)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    // Subtle white curve underlay
    for (ty, _, _) in targets {
        let curve = CGMutablePath()
        curve.move(to: CGPoint(x: hubX, y: hubY))
        curve.addCurve(
            to: CGPoint(x: targetX, y: ty),
            control1: CGPoint(x: hubX + s * 0.11, y: hubY),
            control2: CGPoint(x: targetX - s * 0.11, y: ty)
        )
        ctx.addPath(curve)
        ctx.setStrokeColor(rgba(0xFFFFFF, 0.88))
        ctx.setLineWidth(strokeWidth)
        ctx.strokePath()
    }

    // Draw central connector dot
    let hubRadius = s * 0.034
    ctx.setFillColor(rgba(0xFFFFFF, 0.98))
    ctx.fillEllipse(in: CGRect(x: hubX - hubRadius, y: hubY - hubRadius, width: hubRadius * 2, height: hubRadius * 2))

    // Draw 2x2 app tiles with slight shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.010), blur: s * 0.022, color: rgba(0x0F172A, 0.25))
    for (tx, ty, alpha) in tiles {
        let rect = CGRect(x: tx, y: ty, width: tileSize, height: tileSize)
        ctx.addPath(makeRoundedRectPath(rect, radius: tileRadius))
        ctx.setFillColor(rgba(0xFFFFFF, alpha))
        ctx.fillPath()
    }
    ctx.restoreGState()

    // Draw destination nodes with crisp white rings + colored cores
    let outerR = s * 0.068
    let innerR = s * 0.042
    for (ty, coreHex, _) in targets {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.008), blur: s * 0.018, color: rgba(0x0F172A, 0.24))
        ctx.setFillColor(rgba(0xFFFFFF, 0.98))
        ctx.fillEllipse(in: CGRect(x: targetX - outerR, y: ty - outerR, width: outerR * 2, height: outerR * 2))
        ctx.restoreGState()

        ctx.setFillColor(rgba(coreHex, 1.0))
        ctx.fillEllipse(in: CGRect(x: targetX - innerR, y: ty - innerR, width: innerR * 2, height: innerR * 2))
    }

    ctx.restoreGState() // end clip

    // Crisp subtle inner border highlight
    ctx.addPath(cardPath)
    ctx.setStrokeColor(rgba(0xFFFFFF, 0.28))
    ctx.setLineWidth(max(1.0, s * 0.006))
    ctx.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func savePNG(_ rep: NSBitmapImageRep, to url: URL) throws {
    guard let png = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "icon", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    try png.write(to: url, options: .atomic)
}

let fm = FileManager.default
let outputURL = URL(fileURLWithPath: outputICNS)
try fm.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)

let iconsetURL = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("FlClashRuleManager-\(UUID().uuidString).iconset", isDirectory: true)
try fm.createDirectory(at: iconsetURL, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: iconsetURL) }

let sizes: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

var cache: [Int: NSBitmapImageRep] = [:]
for (filename, px) in sizes {
    let rep = cache[px] ?? {
        let r = drawIcon(pixelSize: px)
        cache[px] = r
        return r
    }()
    try savePNG(rep, to: iconsetURL.appendingPathComponent(filename))
}

if let previewPNG, let big = cache[1024] {
    let previewURL = URL(fileURLWithPath: previewPNG)
    try fm.createDirectory(at: previewURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    try savePNG(big, to: previewURL)
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetURL.path, "-o", outputURL.path]
try proc.run()
proc.waitUntilExit()
guard proc.terminationStatus == 0 else {
    fputs("iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(proc.terminationStatus)
}

print("Generated \(outputURL.path)")
