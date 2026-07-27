#!/usr/bin/env swift
//
// Draws the app icon and writes an .icns. Run via `make icon` after editing.
// The artwork is generated in code so there is no binary asset to hand-maintain,
// and the icon can be tweaked in a diff-readable way.
//
// Usage: swift Scripts/make_icon.swift Sources/AutoClicker/Resources/AppIcon.icns

import AppKit
import Foundation

let outputPath = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : "AppIcon.icns"

/// Draws one square icon at `size` points.
func drawIcon(size: CGFloat) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: Int(size),
        pixelsHigh: Int(size),
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: size, height: size)

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let context = NSGraphicsContext.current!.cgContext
    context.setShouldAntialias(true)
    context.interpolationQuality = .high

    // macOS icons sit inside a margin rather than filling the whole canvas.
    let inset = size * 0.085
    let rect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
    let corner = rect.width * 0.2237  // Matches the macOS squircle closely enough at all sizes.
    let squircle = NSBezierPath(roundedRect: rect, xRadius: corner, yRadius: corner)

    // Body gradient: deep indigo to a brighter blue, lit from the top.
    context.saveGState()
    squircle.addClip()
    let gradient = NSGradient(colors: [
        NSColor(srgbRed: 0.36, green: 0.55, blue: 1.00, alpha: 1),
        NSColor(srgbRed: 0.23, green: 0.30, blue: 0.85, alpha: 1),
        NSColor(srgbRed: 0.16, green: 0.18, blue: 0.62, alpha: 1),
    ], atLocations: [0, 0.55, 1], colorSpace: .sRGB)!
    gradient.draw(in: rect, angle: -90)

    // A soft highlight across the top edge gives the surface some depth.
    let highlight = NSGradient(
        starting: NSColor(white: 1, alpha: 0.30),
        ending: NSColor(white: 1, alpha: 0)
    )!
    highlight.draw(
        in: CGRect(x: rect.minX, y: rect.midY, width: rect.width, height: rect.height / 2),
        angle: -90
    )
    context.restoreGState()

    // Concentric rings: the "target" being clicked.
    context.saveGState()
    let center = CGPoint(x: rect.midX, y: rect.midY + rect.height * 0.06)
    for (index, factor) in [0.40, 0.28].enumerated() {
        let radius = rect.width * CGFloat(factor)
        let ring = NSBezierPath(
            ovalIn: CGRect(
                x: center.x - radius,
                y: center.y - radius,
                width: radius * 2,
                height: radius * 2
            )
        )
        ring.lineWidth = rect.width * (index == 0 ? 0.028 : 0.036)
        NSColor(white: 1, alpha: index == 0 ? 0.32 : 0.5).setStroke()
        ring.stroke()
    }
    context.restoreGState()

    // The pointer. Drawn as an explicit path so it scales cleanly to 16 pt.
    let unit = rect.width
    let tip = CGPoint(x: rect.midX - unit * 0.02, y: rect.maxY - unit * 0.28)
    let arrow = NSBezierPath()
    arrow.move(to: tip)
    arrow.line(to: CGPoint(x: tip.x, y: tip.y - unit * 0.46))
    arrow.line(to: CGPoint(x: tip.x + unit * 0.105, y: tip.y - unit * 0.335))
    arrow.line(to: CGPoint(x: tip.x + unit * 0.175, y: tip.y - unit * 0.475))
    arrow.line(to: CGPoint(x: tip.x + unit * 0.265, y: tip.y - unit * 0.435))
    arrow.line(to: CGPoint(x: tip.x + unit * 0.192, y: tip.y - unit * 0.298))
    arrow.line(to: CGPoint(x: tip.x + unit * 0.345, y: tip.y - unit * 0.272))
    arrow.close()

    context.saveGState()
    context.setShadow(
        offset: CGSize(width: 0, height: -unit * 0.02),
        blur: unit * 0.05,
        color: NSColor(white: 0, alpha: 0.45).cgColor
    )
    NSColor.white.setFill()
    arrow.fill()
    context.restoreGState()

    // A thin dark outline keeps the pointer legible against the lighter top of the gradient.
    NSColor(srgbRed: 0.12, green: 0.14, blue: 0.42, alpha: 0.55).setStroke()
    arrow.lineWidth = unit * 0.012
    arrow.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep
}

// Build a .iconset directory, then let iconutil produce the .icns.
let workDirectory = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("AutoClickerIcon-\(UUID().uuidString)")
let iconsetDirectory = workDirectory.appendingPathComponent("AppIcon.iconset")
try FileManager.default.createDirectory(at: iconsetDirectory, withIntermediateDirectories: true)

let variants: [(name: String, size: CGFloat)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32),
    ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256),
    ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]

for variant in variants {
    let rep = drawIcon(size: variant.size)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode \(variant.name)")
    }
    try data.write(to: iconsetDirectory.appendingPathComponent("\(variant.name).png"))
}

let outputURL = URL(fileURLWithPath: outputPath)
try? FileManager.default.createDirectory(
    at: outputURL.deletingLastPathComponent(),
    withIntermediateDirectories: true
)

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetDirectory.path, "-o", outputURL.path]
try process.run()
process.waitUntilExit()
guard process.terminationStatus == 0 else {
    fatalError("iconutil failed with status \(process.terminationStatus)")
}

try? FileManager.default.removeItem(at: workDirectory)
print("Wrote \(outputURL.path)")
