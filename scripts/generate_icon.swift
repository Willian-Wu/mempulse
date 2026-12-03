#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output_iconset_dir>\n", stderr)
    exit(1)
}

let outputDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: outputDir, withIntermediateDirectories: true)

func renderIcon(size: Int) -> Data? {
    let s = CGFloat(size)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: size,
        height: size,
        bitsPerComponent: 8,
        bytesPerRow: 0,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        return nil
    }

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS icon padding (~10%) & rounded squircle-like rect
    let inset = s * 0.08
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = rect.width * 0.225
    let roundedPath = CGPath(
        roundedRect: rect,
        cornerWidth: cornerRadius,
        cornerHeight: cornerRadius,
        transform: nil
    )

    // Background gradient (deep obsidian slate -> indigo)
    ctx.saveGState()
    ctx.addPath(roundedPath)
    ctx.clip()

    let bgColors = [
        CGColor(red: 0.07, green: 0.11, blue: 0.22, alpha: 1.0),
        CGColor(red: 0.11, green: 0.20, blue: 0.38, alpha: 1.0),
        CGColor(red: 0.06, green: 0.10, blue: 0.19, alpha: 1.0)
    ] as CFArray
    if let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0]) {
        ctx.drawLinearGradient(
            bgGradient,
            start: CGPoint(x: rect.minX, y: rect.maxY),
            end: CGPoint(x: rect.maxX, y: rect.minY),
            options: []
        )
    }

    // Soft emerald/cyan radial glow
    let glowColors = [
        CGColor(red: 0.15, green: 0.85, blue: 0.62, alpha: 0.36),
        CGColor(red: 0.20, green: 0.52, blue: 0.98, alpha: 0.14),
        CGColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0)
    ] as CFArray
    if let radial = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 0.55, 1.0]) {
        let center = CGPoint(x: s * 0.5, y: s * 0.52)
        ctx.drawRadialGradient(
            radial,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: rect.width * 0.58,
            options: []
        )
    }
    ctx.restoreGState()

    // Subtle glass border
    ctx.saveGState()
    ctx.addPath(roundedPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.18))
    ctx.setLineWidth(max(1, s * 0.012))
    ctx.strokePath()
    ctx.restoreGState()

    // Inner memory chip outline + pins
    let chipSize = rect.width * 0.54
    let chipRect = CGRect(
        x: (s - chipSize) / 2,
        y: (s - chipSize) / 2,
        width: chipSize,
        height: chipSize
    )
    let chipCorner = chipSize * 0.18
    let chipPath = CGPath(
        roundedRect: chipRect,
        cornerWidth: chipCorner,
        cornerHeight: chipCorner,
        transform: nil
    )

    // Chip pins on 4 sides
    let pinCount = 4
    let pinLen = rect.width * 0.068
    let pinWidth = max(1.5, s * 0.024)
    ctx.saveGState()
    ctx.setStrokeColor(CGColor(red: 0.62, green: 0.82, blue: 1.0, alpha: 0.62))
    ctx.setLineWidth(pinWidth)
    ctx.setLineCap(.round)

    for i in 0..<pinCount {
        let t = (CGFloat(i) + 0.5) / CGFloat(pinCount)
        let offset = chipRect.width * (0.18 + 0.64 * t)
        // Top & Bottom
        let px = chipRect.minX + offset
        ctx.move(to: CGPoint(x: px, y: chipRect.maxY + pinWidth * 0.4))
        ctx.addLine(to: CGPoint(x: px, y: chipRect.maxY + pinLen))
        ctx.move(to: CGPoint(x: px, y: chipRect.minY - pinWidth * 0.4))
        ctx.addLine(to: CGPoint(x: px, y: chipRect.minY - pinLen))
        // Left & Right
        let py = chipRect.minY + offset
        ctx.move(to: CGPoint(x: chipRect.minX - pinWidth * 0.4, y: py))
        ctx.addLine(to: CGPoint(x: chipRect.minX - pinLen, y: py))
        ctx.move(to: CGPoint(x: chipRect.maxX + pinWidth * 0.4, y: py))
        ctx.addLine(to: CGPoint(x: chipRect.maxX + pinLen, y: py))
    }
    ctx.strokePath()
    ctx.restoreGState()

    // Chip body fill & stroke
    ctx.saveGState()
    ctx.addPath(chipPath)
    ctx.setFillColor(CGColor(red: 0.07, green: 0.13, blue: 0.25, alpha: 0.86))
    ctx.fillPath()
    ctx.addPath(chipPath)
    ctx.setStrokeColor(CGColor(red: 0.52, green: 0.84, blue: 1.0, alpha: 0.72))
    ctx.setLineWidth(max(1.5, s * 0.024))
    ctx.strokePath()
    ctx.restoreGState()

    // Pulse waveform inside the chip
    let pulsePath = CGMutablePath()
    let midY = chipRect.midY
    let leftX = chipRect.minX + chipRect.width * 0.14
    let rightX = chipRect.maxX - chipRect.width * 0.14
    let w = rightX - leftX
    let amp = chipRect.height * 0.28

    pulsePath.move(to: CGPoint(x: leftX, y: midY))
    pulsePath.addLine(to: CGPoint(x: leftX + w * 0.22, y: midY))
    pulsePath.addLine(to: CGPoint(x: leftX + w * 0.34, y: midY - amp * 0.45))
    pulsePath.addLine(to: CGPoint(x: leftX + w * 0.48, y: midY + amp))
    pulsePath.addLine(to: CGPoint(x: leftX + w * 0.64, y: midY - amp * 0.72))
    pulsePath.addLine(to: CGPoint(x: leftX + w * 0.76, y: midY))
    pulsePath.addLine(to: CGPoint(x: rightX, y: midY))

    ctx.saveGState()
    ctx.setShadow(
        offset: .zero,
        blur: s * 0.04,
        color: CGColor(red: 0.20, green: 0.94, blue: 0.65, alpha: 0.85)
    )
    ctx.addPath(pulsePath)
    ctx.setStrokeColor(CGColor(red: 0.24, green: 0.96, blue: 0.68, alpha: 1.0))
    ctx.setLineWidth(max(2.0, s * 0.042))
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.strokePath()
    ctx.restoreGState()

    guard let cgImage = ctx.makeImage() else { return nil }
    let rep = NSBitmapImageRep(cgImage: cgImage)
    return rep.representation(using: .png, properties: [:])
}

let specs: [(String, Int)] = [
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

for (filename, px) in specs {
    guard let data = renderIcon(size: px) else {
        fputs("Failed to render \(filename)\n", stderr)
        exit(1)
    }
    try data.write(to: outputDir.appendingPathComponent(filename))
}
print("Generated iconset at \(outputDir.path)")
