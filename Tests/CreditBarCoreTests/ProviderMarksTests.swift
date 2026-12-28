import AppKit
import Foundation
import Testing
@testable import CreditBarCore

@Suite("ProviderMarks Tests")
@MainActor
struct ProviderMarksTests {
    @Test("Every bundled SVG mark loads with valid optical bounds and template rendering")
    func allBundledMarksRenderCleanly() {
        for markID in ProviderMarkCatalog.bundledMarkIDs {
            let mark = ProviderMarks.mark(for: markID)
            #expect(mark != nil, "Expected bundled mark \(markID).svg to load")
            if let mark {
                #expect(mark.bounds.width > 0)
                #expect(mark.bounds.height > 0)
            }

            let image = ProviderMarks.image(for: markID, side: 20, inset: 0.06)
            #expect(image != nil, "Expected fitted template image for \(markID)")
            #expect(image?.isTemplate == true)
            #expect(image?.size == NSSize(width: 20, height: 20))

            let tinted = ProviderMarks.tintedImage(
                for: markID,
                side: 12.5,
                inset: 0.04,
                color: NSColor(calibratedWhite: 1.0, alpha: 0.96),
                scale: 2.0
            )
            #expect(tinted != nil, "Expected Retina tinted bitmap for \(markID)")
            #expect(tinted?.isTemplate == false)
            #expect(tinted?.size == NSSize(width: 12.5, height: 12.5))
            let bitmap = tinted?.representations.first as? NSBitmapImageRep
            #expect(bitmap != nil)
            #expect((bitmap?.pixelsWide ?? 0) >= 25)
            #expect((bitmap?.pixelsHigh ?? 0) >= 25)
        }
    }

    @Test("Every built-in preset and subscription provider resolves to an existing monochrome mark")
    func everyPresetResolvesToBundledMark() {
        let presets = PresetCatalog.loadBuiltInPresets()
        #expect(!presets.isEmpty)
        for preset in presets {
            let resolvedID = ProviderMarkCatalog.markID(forPresetID: preset.id, iconName: preset.iconName)
            #expect(ProviderMarks.mark(for: resolvedID) != nil, "Missing SVG for preset \(preset.id) -> \(resolvedID)")
        }
        for provider in SubscriptionProvider.allCases {
            let resolvedID = ProviderMarkCatalog.markID(forPresetID: provider.presetID, iconName: provider.iconName)
            #expect(resolvedID == provider.iconName, "Expected dedicated SVG mark for \(provider.rawValue), got \(resolvedID)")
            #expect(ProviderMarks.mark(for: resolvedID) != nil, "Missing SVG for subscription \(provider.rawValue)")
        }
    }
}
