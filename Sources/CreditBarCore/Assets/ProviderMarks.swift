import AppKit
import SwiftUI

/// Maps preset IDs and optional explicit icon names to bundled monochrome SVG marks.
public enum ProviderMarkCatalog {
    public static let bundledMarkIDs: [String] = [
        "chatgpt",
        "claude",
        "antigravity",
        "cursor",
        "copilot",
        "gemini",
        "grok",
        "opencode",
        "amp",
        "devin",
        "kiro",
        "zai",
        "minimax",
        "kimi",
        "ollama",
        "openuncensored",
        "openrouter",
        "deepseek",
        "siliconflow",
        "moonshot",
        "nanogpt",
        "oneapi",
        "custom"
    ]

    public static func markID(forPresetID presetID: String, iconName: String? = nil) -> String {
        if let explicit = iconName?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
           !explicit.isEmpty,
           bundledMarkIDs.contains(explicit) {
            return explicit
        }

        let lower = presetID.lowercased()
        if lower.contains("chatgpt") || lower.contains("codex") || lower.contains("openai") { return "chatgpt" }
        if lower.contains("claude") || lower.contains("anthropic") { return "claude" }
        if lower.contains("antigravity") || lower.contains("agy") { return "antigravity" }
        if lower.contains("cursor") { return "cursor" }
        if lower.contains("copilot") || lower.contains("github") { return "copilot" }
        if lower.contains("gemini") { return "gemini" }
        if lower.contains("grok") || lower.contains("xai") { return "grok" }
        if lower.contains("opencode") { return "opencode" }
        if lower.contains("amp") { return "amp" }
        if lower.contains("devin") { return "devin" }
        if lower.contains("kiro") { return "kiro" }
        if lower.contains("zai") || lower.contains("z.ai") || lower.contains("glm") { return "zai" }
        if lower.contains("minimax") { return "minimax" }
        if lower.contains("kimi") { return "kimi" }
        if lower.contains("ollama") { return "ollama" }
        if lower.contains("openuncensored") { return "openuncensored" }
        if lower.contains("openrouter") { return "openrouter" }
        if lower.contains("deepseek") { return "deepseek" }
        if lower.contains("siliconflow") || lower.contains("siliconcloud") { return "siliconflow" }
        if lower.contains("moonshot") { return "moonshot" }
        if lower.contains("nanogpt") { return "nanogpt" }
        if lower.contains("oneapi") || lower.contains("newapi") || lower.contains("proxy") { return "oneapi" }
        return "custom"
    }
}

/// Loads a monochrome vector SVG and normalizes its optical bounding box so every provider mark
/// carries identical visual weight when rendered as a macOS template image.
public struct ProviderMark {
    public let rep: NSImageRep
    public let bounds: CGRect

    public init?(contentsOf url: URL) {
        guard let image = NSImage(contentsOf: url),
              let rep = image.representations.first,
              rep.size.width > 0,
              rep.size.height > 0 else {
            return nil
        }

        let pixels = 512
        guard let raster = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixels,
            pixelsHigh: pixels,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ),
        let context = NSGraphicsContext(bitmapImageRep: raster) else {
            return nil
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        rep.draw(in: NSRect(x: 0, y: 0, width: pixels, height: pixels))
        NSGraphicsContext.restoreGraphicsState()

        guard let cgImage = raster.cgImage,
              let box = Self.visibleBounds(of: cgImage) else {
            return nil
        }

        let unit = CGSize(
            width: rep.size.width / CGFloat(pixels),
            height: rep.size.height / CGFloat(pixels)
        )
        self.rep = rep
        self.bounds = CGRect(
            x: box.minX * unit.width,
            y: (CGFloat(pixels) - box.maxY) * unit.height,
            width: box.width * unit.width,
            height: box.height * unit.height
        )
    }

    public func fitted(side: CGFloat, inset: CGFloat = 0.08) -> NSImage {
        let fitted = NSImage(size: NSSize(width: side, height: side), flipped: false) { square in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            let target = square.insetBy(dx: square.width * inset, dy: square.height * inset)
            guard bounds.width > 0, bounds.height > 0 else { return false }
            let scale = min(target.width / bounds.width, target.height / bounds.height)
            context.saveGState()
            context.translateBy(
                x: target.midX - bounds.midX * scale,
                y: target.midY - bounds.midY * scale
            )
            context.scaleBy(x: scale, y: scale)
            rep.draw(in: NSRect(origin: .zero, size: rep.size))
            context.restoreGState()
            return true
        }
        fitted.isTemplate = true
        return fitted
    }

    /// Renders the vector SVG directly into an explicit high-DPI Retina `NSBitmapImageRep`
    /// tinted with `color`, avoiding 1x downsampling or transparency-layer muddying on full-color images.
    public func tintedImage(
        side: CGFloat,
        inset: CGFloat = 0.08,
        color: NSColor,
        scale: CGFloat = 2.0
    ) -> NSImage {
        let backingScale = max(scale, 2.0)
        let pixelSide = max(Int(ceil(side * backingScale)), 1)
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelSide,
            pixelsHigh: pixelSide,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ),
        let nsContext = NSGraphicsContext(bitmapImageRep: bitmap) else {
            return fitted(side: side, inset: inset)
        }

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = nsContext
        nsContext.shouldAntialias = true
        nsContext.imageInterpolation = .high

        let ctx = nsContext.cgContext
        let pixelSquare = CGRect(x: 0, y: 0, width: CGFloat(pixelSide), height: CGFloat(pixelSide))
        let target = pixelSquare.insetBy(dx: pixelSquare.width * inset, dy: pixelSquare.height * inset)
        if bounds.width > 0, bounds.height > 0 {
            let drawScale = min(target.width / bounds.width, target.height / bounds.height)
            ctx.saveGState()
            ctx.translateBy(
                x: target.midX - bounds.midX * drawScale,
                y: target.midY - bounds.midY * drawScale
            )
            ctx.scaleBy(x: drawScale, y: drawScale)
            rep.draw(in: NSRect(origin: .zero, size: rep.size))
            ctx.restoreGState()

            color.setFill()
            pixelSquare.fill(using: .sourceAtop)
        }
        NSGraphicsContext.restoreGraphicsState()

        let pointSize = NSSize(width: side, height: side)
        bitmap.size = pointSize
        let image = NSImage(size: pointSize)
        image.addRepresentation(bitmap)
        image.isTemplate = false
        return image
    }

    /// Scans the alpha channel of the rasterized SVG to compute tight visible bounds.
    private static func visibleBounds(of cgImage: CGImage) -> CGRect? {
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return nil }

        let bytesPerRow = width * 4
        var buffer = [UInt8](repeating: 0, count: height * bytesPerRow)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: &buffer,
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bytesPerRow: bytesPerRow,
                  space: colorSpace,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            return nil
        }

        ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var minX = width
        var minY = height
        var maxX = -1
        var maxY = -1

        for y in 0..<height {
            let rowOffset = y * bytesPerRow
            for x in 0..<width {
                let alpha = buffer[rowOffset + x * 4 + 3]
                if alpha > 8 {
                    if x < minX { minX = x }
                    if x > maxX { maxX = x }
                    if y < minY { minY = y }
                    if y > maxY { maxY = y }
                }
            }
        }

        guard maxX >= minX, maxY >= minY else { return nil }
        return CGRect(
            x: minX,
            y: minY,
            width: maxX - minX + 1,
            height: maxY - minY + 1
        )
    }
}

@MainActor
public enum ProviderMarks {
    private static var markCache: [String: ProviderMark] = [:]
    private static var imageCache: [String: NSImage] = [:]

    public static func mark(for id: String) -> ProviderMark? {
        if let cached = markCache[id] {
            return cached
        }
        guard let url = locateSVGURL(named: id),
              let mark = ProviderMark(contentsOf: url) else {
            return nil
        }
        markCache[id] = mark
        return mark
    }

    public static func image(for id: String, side: CGFloat, inset: CGFloat = 0.08) -> NSImage? {
        let key = "\(id)@\(Int((side * 10).rounded()))@\(Int((inset * 100).rounded()))"
        if let cached = imageCache[key] {
            return cached
        }
        guard let mark = mark(for: id) else { return nil }
        let rendered = mark.fitted(side: side, inset: inset)
        imageCache[key] = rendered
        return rendered
    }

    public static func tintedImage(
        for id: String,
        side: CGFloat,
        inset: CGFloat = 0.08,
        color: NSColor,
        scale: CGFloat = 2.0
    ) -> NSImage? {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        let colorKey = String(
            format: "%.2f_%.2f_%.2f_%.2f",
            rgb.redComponent,
            rgb.greenComponent,
            rgb.blueComponent,
            rgb.alphaComponent
        )
        let key = "tinted:\(id)@\(Int((side * 10).rounded()))@\(Int((inset * 100).rounded()))@\(Int(scale.rounded()))@\(colorKey)"
        if let cached = imageCache[key] {
            return cached
        }
        guard let mark = mark(for: id) else { return nil }
        let rendered = mark.tintedImage(side: side, inset: inset, color: color, scale: scale)
        imageCache[key] = rendered
        return rendered
    }

    private static func locateSVGURL(named id: String) -> URL? {
        #if SWIFT_PACKAGE
        if let url = Bundle.module.url(forResource: id, withExtension: "svg", subdirectory: "ProviderIcons") {
            return url
        }
        if let url = Bundle.module.url(forResource: id, withExtension: "svg") {
            return url
        }
        #endif

        if let url = Bundle.main.url(forResource: id, withExtension: "svg", subdirectory: "ProviderIcons") {
            return url
        }
        if let url = Bundle.main.url(forResource: id, withExtension: "svg") {
            return url
        }

        for bundle in Bundle.allBundles {
            if let url = bundle.url(forResource: id, withExtension: "svg", subdirectory: "ProviderIcons") {
                return url
            }
            if let url = bundle.url(forResource: id, withExtension: "svg") {
                return url
            }
        }
        return nil
    }
}

/// Clean, OpenUsage-inspired monochrome provider mark.
/// Adapts automatically to macOS Light Mode, Dark Mode, Menu Bar, and WidgetKit vibrancy.
public struct ProviderMarkView: View {
    public let markID: String
    public let fallbackSymbol: String
    public let size: CGFloat
    public let inset: CGFloat
    public let tint: Color

    public init(
        presetID: String,
        iconName: String? = nil,
        fallbackSymbol: String = "curlybraces",
        size: CGFloat = 18,
        inset: CGFloat = 0.06,
        tint: Color = Color.primary.opacity(0.76)
    ) {
        self.markID = ProviderMarkCatalog.markID(forPresetID: presetID, iconName: iconName)
        self.fallbackSymbol = fallbackSymbol
        self.size = size
        self.inset = inset
        self.tint = tint
    }

    public init(
        account: TrackedAccount,
        size: CGFloat = 18,
        inset: CGFloat = 0.06,
        tint: Color = Color.primary.opacity(0.76)
    ) {
        self.init(
            presetID: account.presetID,
            iconName: account.iconName,
            fallbackSymbol: account.iconSymbol,
            size: size,
            inset: inset,
            tint: tint
        )
    }

    public init(
        preset: ProviderPreset,
        size: CGFloat = 18,
        inset: CGFloat = 0.06,
        tint: Color = Color.primary.opacity(0.76)
    ) {
        self.init(
            presetID: preset.id,
            iconName: preset.iconName,
            fallbackSymbol: preset.iconSymbol,
            size: size,
            inset: inset,
            tint: tint
        )
    }

    public var body: some View {
        if let nsImage = ProviderMarks.image(for: markID, side: size, inset: inset) {
            Image(nsImage: nsImage)
                .renderingMode(.template)
                .interpolation(.high)
                .foregroundStyle(tint)
                .frame(width: size, height: size)
        } else {
            Image(systemName: fallbackSymbol)
                .font(.system(size: size * 0.78, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
        }
    }
}
