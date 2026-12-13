#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output_png_path>\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]
let size = 1024
let rect = CGRect(x: 0, y: 0, width: size, height: size)

guard let rep = NSBitmapImageRep(
    bitmapDataPlanes: nil,
    pixelsWide: size,
    pixelsHigh: size,
    bitsPerSample: 8,
    samplesPerPixel: 4,
    hasAlpha: true,
    isPlanar: false,
    colorSpaceName: .deviceRGB,
    bytesPerRow: 0,
    bitsPerPixel: 0
) else {
    fputs("Failed to allocate bitmap\n", stderr)
    exit(1)
}

NSGraphicsContext.saveGraphicsState()
let ctx = NSGraphicsContext(bitmapImageRep: rep)!
NSGraphicsContext.current = ctx
let cg = ctx.cgContext
cg.setAllowsAntialiasing(true)
cg.setShouldAntialias(true)

let inset: CGFloat = 64
let squircleRect = rect.insetBy(dx: inset, dy: inset)
let squirclePath = NSBezierPath(roundedRect: squircleRect, xRadius: 210, yRadius: 210)

// Deep slate-indigo gradient backdrop
let bgColors = [
    NSColor(calibratedRed: 0.11, green: 0.14, blue: 0.24, alpha: 1.0).cgColor,
    NSColor(calibratedRed: 0.06, green: 0.08, blue: 0.14, alpha: 1.0).cgColor
] as CFArray
let space = CGColorSpaceCreateDeviceRGB()
let bgGradient = CGGradient(colorsSpace: space, colors: bgColors, locations: [0.0, 1.0])!

cg.saveGState()
squirclePath.addClip()
cg.drawLinearGradient(
    bgGradient,
    start: CGPoint(x: 512, y: squircleRect.maxY),
    end: CGPoint(x: 512, y: squircleRect.minY),
    options: []
)

// Soft radial glow behind the folio cards
let glowColors = [
    NSColor(calibratedRed: 0.28, green: 0.62, blue: 1.0, alpha: 0.26).cgColor,
    NSColor(calibratedRed: 0.28, green: 0.62, blue: 1.0, alpha: 0.0).cgColor
] as CFArray
let glowGradient = CGGradient(colorsSpace: space, colors: glowColors, locations: [0.0, 1.0])!
cg.drawRadialGradient(
    glowGradient,
    startCenter: CGPoint(x: 512, y: 560),
    startRadius: 20,
    endCenter: CGPoint(x: 512, y: 560),
    endRadius: 420,
    options: []
)

// Three vertical library folio spines (left to right, last slightly tilted like a book on a shelf)
let spine1 = NSBezierPath(roundedRect: CGRect(x: 248, y: 266, width: 128, height: 470), xRadius: 34, yRadius: 34)
NSColor(calibratedRed: 0.34, green: 0.56, blue: 0.98, alpha: 0.95).setFill()
spine1.fill()

let spine2 = NSBezierPath(roundedRect: CGRect(x: 410, y: 266, width: 128, height: 500), xRadius: 34, yRadius: 34)
NSColor(calibratedRed: 0.24, green: 0.78, blue: 0.92, alpha: 0.96).setFill()
spine2.fill()

// Tilted third spine
cg.saveGState()
cg.translateBy(x: 660, y: 274)
cg.rotate(by: -0.14)
let spine3 = NSBezierPath(roundedRect: CGRect(x: -64, y: 0, width: 128, height: 460), xRadius: 34, yRadius: 34)
NSColor(calibratedRed: 0.88, green: 0.93, blue: 0.99, alpha: 0.95).setFill()
spine3.fill()

// Subtle down-arrow download glyph on the front light spine
let arrowColor = NSColor(calibratedRed: 0.10, green: 0.16, blue: 0.30, alpha: 0.90)
arrowColor.setStroke()
let stem = NSBezierPath()
stem.lineWidth = 24
stem.lineCapStyle = .round
stem.move(to: CGPoint(x: 0, y: 280))
stem.line(to: CGPoint(x: 0, y: 175))
stem.stroke()

let head = NSBezierPath()
head.lineWidth = 24
head.lineCapStyle = .round
head.lineJoinStyle = .round
head.move(to: CGPoint(x: -36, y: 212))
head.line(to: CGPoint(x: 0, y: 172))
head.line(to: CGPoint(x: 36, y: 212))
head.stroke()
cg.restoreGState()

// Crisp shelf base bar beneath the spines
let shelf = NSBezierPath(roundedRect: CGRect(x: 214, y: 216, width: 596, height: 28), xRadius: 14, yRadius: 14)
NSColor.white.withAlphaComponent(0.24).setFill()
shelf.fill()

// Subtle update badge dot in upper right of the squircle
let badge = NSBezierPath(ovalIn: CGRect(x: 734, y: 734, width: 92, height: 92))
NSColor(calibratedRed: 1.0, green: 0.30, blue: 0.24, alpha: 1.0).setFill()
badge.fill()
NSColor.white.withAlphaComponent(0.35).setStroke()
badge.lineWidth = 6
badge.stroke()

cg.restoreGState()

// Subtle inner rim highlight
NSColor.white.withAlphaComponent(0.18).setStroke()
squirclePath.lineWidth = 6
squirclePath.stroke()

NSGraphicsContext.restoreGraphicsState()

guard let png = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}
try png.write(to: URL(fileURLWithPath: outputPath))
print("Generated icon: \(outputPath)")
