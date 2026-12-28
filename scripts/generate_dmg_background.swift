#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

/// Generates Retina (`@1x` 600x380 + `@2x` 1200x760) Hairline Drop-Zone background images
/// for CreditBar's macOS `.dmg` installer window.
///
/// Usage:
///   swift scripts/generate_dmg_background.swift <output-directory>
///
/// Combine the outputs into a single HiDPI TIFF for macOS Finder with:
///   tiffutil -cathidpicheck <dir>/background@1x.png <dir>/background@2x.png -out <dir>/background.tiff

let outputDir = CommandLine.arguments.count > 1
    ? CommandLine.arguments[1]
    : FileManager.default.currentDirectoryPath

let canvasWidth = 600
let canvasHeight = 380

func drawRoundedRect(_ rect: CGRect, radius: CGFloat) -> CGPath {
    CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
}

func drawCenteredText(
    _ text: String,
    centerX: CGFloat,
    y: CGFloat,
    font: NSFont,
    color: NSColor,
    kern: CGFloat = 0
) {
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font,
        .foregroundColor: color,
        .kern: kern
    ]
    let str = NSAttributedString(string: text, attributes: attrs)
    let size = str.size()
    str.draw(at: NSPoint(x: centerX - size.width / 2, y: y - size.height / 2))
}

func drawHairlineDropZone(in ctx: CGContext, rect: CGRect) {
    // Icon centers in Finder top-down coordinates are (168, 184) and (432, 184),
    // which correspond to CoreGraphics bottom-up y = 380 - 184 = 196.
    let leftX: CGFloat = 168
    let rightX: CGFloat = 432
    let iconCenterY: CGFloat = 196

    // 1. Soft crisp Apple light gradient background
    let colors = [
        NSColor(calibratedRed: 0.996, green: 0.997, blue: 1.0, alpha: 1).cgColor,
        NSColor(calibratedRed: 0.958, green: 0.963, blue: 0.975, alpha: 1).cgColor
    ] as CFArray
    if let grad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
        ctx.saveGState()
        ctx.clip(to: rect)
        ctx.drawLinearGradient(
            grad,
            start: CGPoint(x: rect.midX, y: rect.maxY),
            end: CGPoint(x: rect.midX, y: rect.minY),
            options: []
        )
        ctx.restoreGState()
    }

    // 2. Subtle architectural dot-grid texture
    ctx.saveGState()
    ctx.setFillColor(NSColor(calibratedWhite: 0.0, alpha: 0.042).cgColor)
    var gx: CGFloat = 20
    while gx < rect.maxX - 16 {
        var gy: CGFloat = 20
        while gy < rect.maxY - 16 {
            ctx.fillEllipse(in: CGRect(x: gx - 0.85, y: gy - 0.85, width: 1.7, height: 1.7))
            gy += 20
        }
        gx += 20
    }
    ctx.restoreGState()

    // 3. Top header title
    drawCenteredText(
        "Install CreditBar",
        centerX: rect.midX,
        y: rect.maxY - 44,
        font: NSFont.systemFont(ofSize: 18, weight: .semibold),
        color: NSColor(calibratedWhite: 0.12, alpha: 1),
        kern: -0.25
    )

    // 4. Left card well (solid hairline surface holding CreditBar.app + label)
    let cardSize = CGSize(width: 158, height: 170)
    let cardCenterY: CGFloat = iconCenterY - 10
    let leftCard = CGRect(
        x: leftX - cardSize.width / 2,
        y: cardCenterY - cardSize.height / 2,
        width: cardSize.width,
        height: cardSize.height
    )
    let leftPath = drawRoundedRect(leftCard, radius: 22)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 14, color: NSColor.black.withAlphaComponent(0.05).cgColor)
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.92).cgColor)
    ctx.addPath(leftPath)
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.09).cgColor)
    ctx.setLineWidth(1.0)
    ctx.addPath(drawRoundedRect(leftCard.insetBy(dx: 0.5, dy: 0.5), radius: 21.5))
    ctx.strokePath()
    ctx.restoreGState()

    // 5. Right drop-zone well (dashed System Accent target holding Applications + label)
    let rightCard = CGRect(
        x: rightX - cardSize.width / 2,
        y: cardCenterY - cardSize.height / 2,
        width: cardSize.width,
        height: cardSize.height
    )
    ctx.saveGState()
    ctx.setFillColor(NSColor(calibratedRed: 0.0, green: 0.478, blue: 1.0, alpha: 0.035).cgColor)
    ctx.addPath(drawRoundedRect(rightCard, radius: 22))
    ctx.fillPath()
    ctx.setStrokeColor(NSColor(calibratedRed: 0.0, green: 0.478, blue: 1.0, alpha: 0.30).cgColor)
    ctx.setLineWidth(1.25)
    ctx.setLineDash(phase: 0, lengths: [5, 5])
    ctx.addPath(drawRoundedRect(rightCard.insetBy(dx: 0.75, dy: 0.75), radius: 21.25))
    ctx.strokePath()
    ctx.restoreGState()

    // 6. Center circular arrow badge aligned with icon centers
    let badgeRadius: CGFloat = 20
    let badgeCenter = CGPoint(x: rect.midX, y: iconCenterY)
    let circleRect = CGRect(
        x: badgeCenter.x - badgeRadius,
        y: badgeCenter.y - badgeRadius,
        width: badgeRadius * 2,
        height: badgeRadius * 2
    )
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 8, color: NSColor.black.withAlphaComponent(0.06).cgColor)
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.96).cgColor)
    ctx.fillEllipse(in: circleRect)
    ctx.restoreGState()

    ctx.saveGState()
    ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.09).cgColor)
    ctx.setLineWidth(1.0)
    ctx.strokeEllipse(in: circleRect.insetBy(dx: 0.5, dy: 0.5))

    ctx.setStrokeColor(NSColor(calibratedRed: 0.0, green: 0.478, blue: 1.0, alpha: 0.85).cgColor)
    ctx.setLineWidth(2.0)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    let arrowHalf: CGFloat = 8
    let headSize: CGFloat = 5.5
    ctx.beginPath()
    ctx.move(to: CGPoint(x: badgeCenter.x - arrowHalf, y: badgeCenter.y))
    ctx.addLine(to: CGPoint(x: badgeCenter.x + arrowHalf, y: badgeCenter.y))
    ctx.move(to: CGPoint(x: badgeCenter.x + arrowHalf - headSize, y: badgeCenter.y + headSize))
    ctx.addLine(to: CGPoint(x: badgeCenter.x + arrowHalf, y: badgeCenter.y))
    ctx.addLine(to: CGPoint(x: badgeCenter.x + arrowHalf - headSize, y: badgeCenter.y - headSize))
    ctx.strokePath()
    ctx.restoreGState()

    // 7. Bottom instruction caption
    drawCenteredText(
        "Drag CreditBar into Applications",
        centerX: rect.midX,
        y: rect.minY + 38,
        font: NSFont.systemFont(ofSize: 12, weight: .medium),
        color: NSColor(calibratedWhite: 0.40, alpha: 1)
    )
}

func writePNG(scale: Int, filename: String) throws {
    let pixelW = canvasWidth * scale
    let pixelH = canvasHeight * scale
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelW,
        pixelsHigh: pixelH,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        throw NSError(domain: "DMGBackground", code: 1, userInfo: [NSLocalizedDescriptionKey: "Failed to allocate bitmap"])
    }

    // Setting logical `size` configures NSGraphicsContext's backing scale to `scale` automatically.
    rep.size = NSSize(width: canvasWidth, height: canvasHeight)
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        throw NSError(domain: "DMGBackground", code: 2, userInfo: [NSLocalizedDescriptionKey: "Failed to create graphics context"])
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.setShouldSmoothFonts(true)
    drawHairlineDropZone(in: ctx, rect: CGRect(x: 0, y: 0, width: canvasWidth, height: canvasHeight))
    NSGraphicsContext.restoreGraphicsState()

    guard let pngData = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "DMGBackground", code: 3, userInfo: [NSLocalizedDescriptionKey: "Failed to encode PNG"])
    }
    let outURL = URL(fileURLWithPath: outputDir).appendingPathComponent(filename)
    try pngData.write(to: outURL)
}

try FileManager.default.createDirectory(atPath: outputDir, withIntermediateDirectories: true)
try writePNG(scale: 1, filename: "background@1x.png")
try writePNG(scale: 2, filename: "background@2x.png")
