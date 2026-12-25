import AppKit
import CoreGraphics
import Foundation

/// Generates a polished macOS-style 1024×1024 vector AppIcon and packs it into AppIcon.icns.
let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources/AppIcon.icns"
let iconsetURL = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("YingShengAppIcon.iconset")
try? FileManager.default.removeItem(at: iconsetURL)
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)

func renderIcon(size: Int) -> Data {
    let s = CGFloat(size)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: size * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    )!

    // Outer macOS icon margin (~9.7% inset on 1024px grid -> 824px rounded squircle)
    let inset = s * 0.097
    let bodyRect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let corner = bodyRect.width * 0.2237
    let bodyPath = CGPath(roundedRect: bodyRect, cornerWidth: corner, cornerHeight: corner, transform: nil)

    // Soft ambient drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.018), blur: s * 0.042, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.36))
    ctx.addPath(bodyPath)
    ctx.setFillColor(CGColor(red: 0.08, green: 0.09, blue: 0.14, alpha: 1))
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle body
    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.clip()

    // Rich deep-slate to obsidian radial background
    let bgColors = [
        CGColor(red: 0.17, green: 0.20, blue: 0.31, alpha: 1),
        CGColor(red: 0.09, green: 0.10, blue: 0.17, alpha: 1),
        CGColor(red: 0.05, green: 0.06, blue: 0.10, alpha: 1)
    ] as CFArray
    let bgGrad = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0])!
    ctx.drawRadialGradient(
        bgGrad,
        startCenter: CGPoint(x: s * 0.5, y: s * 0.72),
        startRadius: 0,
        endCenter: CGPoint(x: s * 0.5, y: s * 0.45),
        endRadius: s * 0.62,
        options: [.drawsAfterEndLocation]
    )

    // Subtle crimson ambient glow behind ring
    let glowColors = [
        CGColor(red: 0.92, green: 0.26, blue: 0.30, alpha: 0.34),
        CGColor(red: 0.07, green: 0.70, blue: 0.56, alpha: 0.12),
        CGColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0)
    ] as CFArray
    let glowGrad = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 0.5, 1.0])!
    ctx.drawRadialGradient(
        glowGrad,
        startCenter: CGPoint(x: s * 0.5, y: s * 0.5),
        startRadius: 0,
        endCenter: CGPoint(x: s * 0.5, y: s * 0.5),
        endRadius: s * 0.36,
        options: []
    )

    // Top-half subtle specular glass highlight
    let glassPath = CGMutablePath()
    glassPath.addEllipse(in: CGRect(x: s * 0.08, y: s * 0.56, width: s * 0.84, height: s * 0.52))
    ctx.addPath(glassPath)
    ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.045))
    ctx.fillPath()

    ctx.restoreGState()

    // Crisp rim highlight
    ctx.saveGState()
    ctx.addPath(bodyPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
    ctx.setLineWidth(max(1, s * 0.006))
    ctx.strokePath()
    ctx.restoreGState()

    // Concentric camera/record lens ring
    let center = CGPoint(x: s * 0.5, y: s * 0.5)
    let outerR = s * 0.255
    ctx.saveGState()
    let ringPath = CGMutablePath()
    ringPath.addArc(center: center, radius: outerR, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.addPath(ringPath)
    ctx.setLineWidth(s * 0.056)
    ctx.replacePathWithStrokedPath()
    ctx.clip()

    let ringColors = [
        CGColor(red: 1.0, green: 0.44, blue: 0.38, alpha: 1),
        CGColor(red: 0.90, green: 0.23, blue: 0.28, alpha: 1),
        CGColor(red: 0.72, green: 0.14, blue: 0.21, alpha: 1)
    ] as CFArray
    let ringGrad = CGGradient(colorsSpace: colorSpace, colors: ringColors, locations: [0.0, 0.55, 1.0])!
    ctx.drawLinearGradient(
        ringGrad,
        start: CGPoint(x: center.x - outerR, y: center.y + outerR),
        end: CGPoint(x: center.x + outerR, y: center.y - outerR),
        options: []
    )
    ctx.restoreGState()

    // Inner dark glass disc
    let innerR = s * 0.195
    ctx.saveGState()
    ctx.setFillColor(CGColor(red: 0.07, green: 0.08, blue: 0.13, alpha: 0.92))
    ctx.fillEllipse(in: CGRect(x: center.x - innerR, y: center.y - innerR, width: innerR * 2, height: innerR * 2))
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.10))
    ctx.setLineWidth(max(1, s * 0.004))
    ctx.strokeEllipse(in: CGRect(x: center.x - innerR, y: center.y - innerR, width: innerR * 2, height: innerR * 2))
    ctx.restoreGState()

    // Acoustic soundwave bars (symbolizing native system audio capture!)
    let bars: [(dx: CGFloat, h: CGFloat, color: CGColor)] = [
        (-0.105, 0.115, CGColor(red: 0.92, green: 0.95, blue: 1.0, alpha: 0.95)),
        (-0.052, 0.200, CGColor(red: 0.07, green: 0.80, blue: 0.64, alpha: 1.0)),
        ( 0.000, 0.260, CGColor(red: 1.00, green: 0.36, blue: 0.38, alpha: 1.0)),
        ( 0.052, 0.185, CGColor(red: 0.07, green: 0.80, blue: 0.64, alpha: 1.0)),
        ( 0.105, 0.105, CGColor(red: 0.92, green: 0.95, blue: 1.0, alpha: 0.95))
    ]
    let barW = s * 0.031
    for bar in bars {
        let h = s * bar.h
        let rect = CGRect(x: center.x + s * bar.dx - barW / 2, y: center.y - h / 2, width: barW, height: h)
        let path = CGPath(roundedRect: rect, cornerWidth: barW / 2, cornerHeight: barW / 2, transform: nil)
        ctx.saveGState()
        ctx.setShadow(offset: .zero, blur: s * 0.016, color: bar.color.copy(alpha: 0.55))
        ctx.addPath(path)
        ctx.setFillColor(bar.color)
        ctx.fillPath()
        ctx.restoreGState()
    }

    let cgImage = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: cgImage)
    return rep.representation(using: .png, properties: [:])!
}

let entries: [(name: String, px: Int)] = [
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

for e in entries {
    let data = renderIcon(size: e.px)
    try data.write(to: iconsetURL.appendingPathComponent(e.name))
}

let proc = Process()
proc.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
proc.arguments = ["-c", "icns", iconsetURL.path, "-o", outputPath]
try proc.run()
proc.waitUntilExit()
guard proc.terminationStatus == 0 else {
    fputs("iconutil failed with status \(proc.terminationStatus)\n", stderr)
    exit(1)
}
try? FileManager.default.removeItem(at: iconsetURL)
print("Generated icon: \(outputPath)")
