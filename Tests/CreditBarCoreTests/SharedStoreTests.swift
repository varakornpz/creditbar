import Foundation
import Testing
@testable import CreditBarCore

@Suite("SharedStore & Formatting Tests")
struct SharedStoreTests {
    @Test("Saves and reloads state cleanly to disk")
    func roundTripPersistence() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("creditbar-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = SharedStore(fileURL: tmpDir.appendingPathComponent("state.json"))
        let preset = PresetCatalog.loadBuiltInPresets().first { $0.id == "openuncensored" }!
        let account = TrackedAccount.from(preset: preset)
        let snapshot = BalanceSnapshot(accountID: account.id, remaining: 9.42, currency: "USD", status: .ok)

        let state = SharedAppState(
            accounts: [account],
            snapshots: [account.id: snapshot],
            history: [BalanceHistoryPoint(accountID: account.id, remaining: 9.42, currency: "USD")]
        )

        try store.saveState(state)
        let loaded = store.loadState()

        #expect(loaded.accounts.count == 1)
        #expect(loaded.accounts.first?.presetID == "openuncensored")
        #expect(loaded.snapshots[account.id]?.remaining == 9.42)
        #expect(loaded.history.count == 1)
    }

    @Test("Calculates daily burn rate ignoring top-up spikes")
    func burnRateCalculation() {
        let id = UUID()
        let now = Date()
        let points = [
            BalanceHistoryPoint(accountID: id, remaining: 10.0, currency: "USD", timestamp: now.addingTimeInterval(-3 * 86_400)),
            BalanceHistoryPoint(accountID: id, remaining: 7.0, currency: "USD", timestamp: now.addingTimeInterval(-2 * 86_400)), // -3
            BalanceHistoryPoint(accountID: id, remaining: 27.0, currency: "USD", timestamp: now.addingTimeInterval(-1 * 86_400)), // +20 top-up (ignored)
            BalanceHistoryPoint(accountID: id, remaining: 24.0, currency: "USD", timestamp: now) // -3
        ]

        let rate = SharedStore.estimatedDailyBurnRate(for: id, history: points, windowDays: 7, now: now)
        #expect(rate != nil)
        // Total drop = 6.0 across 3 days => 2.0 / day
        #expect(abs((rate ?? 0) - 2.0) < 0.01)
    }

    @Test("Built-in preset catalog loads expected presets")
    func presetCatalogLoads() {
        let presets = PresetCatalog.loadBuiltInPresets()
        let ids = Set(presets.map(\.id))

        #expect(ids.contains("openuncensored"))
        #expect(ids.contains("openrouter-credits"))
        #expect(ids.contains("deepseek"))
        #expect(ids.contains("nanogpt"))
        #expect(ids.contains("custom-json"))
    }
}
