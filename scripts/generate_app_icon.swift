#!/usr/bin/env swift
import AppKit
import Foundation

/// Compiles Sources/CreditBarApp/Resources/AppIcon.svg into a complete macOS AppIcon.icns bundle
/// using AppKit CoreSVG rendering + Apple's `iconutil`.
let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).standardizedFileURL
let rootURL = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let svgURL = rootURL.appendingPathComponent("Sources/CreditBarApp/Resources/AppIcon.svg")
let icnsURL = rootURL.appendingPathComponent("Sources/CreditBarApp/Resources/AppIcon.icns")

guard let svgImage = NSImage(contentsOf: svgURL) else {
    fputs("Failed to load SVG at \(svgURL.path)\n", stderr)
    exit(1)
}

let tempDir = FileManager.default.temporaryDirectory
    .appendingPathComponent("creditbar-iconset-\(UUID().uuidString)", isDirectory: true)
let iconsetURL = tempDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
try FileManager.default.createDirectory(at: iconsetURL, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempDir) }

let sizes: [(name: String, px: Int)] = [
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

for entry in sizes {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: entry.px,
        pixelsHigh: entry.px,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ),
    let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
        fputs("Failed to allocate bitmap for \(entry.name)\n", stderr)
        exit(1)
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    ctx.imageInterpolation = .high
    NSColor.clear.setFill()
    NSRect(x: 0, y: 0, width: entry.px, height: entry.px).fill()
    svgImage.draw(
        in: NSRect(x: 0, y: 0, width: entry.px, height: entry.px),
        from: .zero,
        operation: .sourceOver,
        fraction: 1.0
    )
    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        fputs("Failed to encode PNG for \(entry.name)\n", stderr)
        exit(1)
    }
    try pngData.write(to: iconsetURL.appendingPathComponent(entry.name))
}

if let flagIdx = CommandLine.arguments.firstIndex(of: "--preview-png"),
   flagIdx + 1 < CommandLine.arguments.count {
    let previewDest = URL(fileURLWithPath: CommandLine.arguments[flagIdx + 1])
    try? FileManager.default.removeItem(at: previewDest)
    try FileManager.default.copyItem(
        at: iconsetURL.appendingPathComponent("icon_512x512.png"),
        to: previewDest
    )
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", iconsetURL.path, "-o", icnsURL.path]
try process.run()
process.waitUntilExit()

if process.terminationStatus != 0 {
    fputs("iconutil failed with status \(process.terminationStatus)\n", stderr)
    exit(process.terminationStatus)
}

print("Generated \(icnsURL.path)")
