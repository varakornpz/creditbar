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

    @Test("Distinguishes API totals, optional user reference budgets, and open-ended prepaid wallets")
    func ceilingAndPaceResolution() {
        let id = UUID()

        // 1. Open-ended prepaid wallet without reference budget -> no ceiling / no bar
        let prepaid = BalanceSnapshot(accountID: id, remaining: 8.42, total: nil, used: nil, currency: "USD", status: .ok)
        #expect(prepaid.ceiling(referenceBudget: nil) == .none)
        #expect(prepaid.remainingFraction(referenceBudget: nil) == nil)

        // 2. Prepaid wallet with optional user reference budget -> uses reference budget & clamps at 1.0
        #expect(prepaid.ceiling(referenceBudget: 20.0) == .referenceBudget(20.0))
        #expect(abs((prepaid.remainingFraction(referenceBudget: 20.0) ?? 0) - 0.421) < 0.001)
        #expect(prepaid.remainingFraction(referenceBudget: 5.0) == 1.0)

        // 3. API-reported total always takes precedence over user reference budget
        let apiCapped = BalanceSnapshot(accountID: id, remaining: 30.0, total: 50.0, used: 20.0, currency: "USD", status: .ok)
        #expect(apiCapped.ceiling(referenceBudget: 100.0) == .apiTotal(50.0))
        #expect(apiCapped.remainingFraction(referenceBudget: 100.0) == 0.6)

        // 4. Pace summary formatting
        let days = SharedStore.estimatedDaysRemaining(remaining: 8.42, dailyBurnRate: 0.26)
        #expect(days == 32)
        let pace = BalanceFormatter.paceSummary(dailyBurnRate: 0.26, daysRemaining: days, currency: "USD")
        #expect(pace == "-$0.26/d · ~32d")
    }

    @Test("Resolves writable Application Support path when App Group entitlement is absent")
    func defaultStateURLAvoidsUnentitledGroupContainer() {
        #expect(SharedStore.hasAppGroupEntitlement(SharedConstants.appGroupID) == false)
        let resolved = SharedStore.resolveDefaultStateURL()
        #expect(!resolved.path.contains("Group Containers"))
        #expect(resolved.path.hasSuffix("/Library/Application Support/CreditBar/creditbar-state.json"))
    }

    @Test("Formats exact local reset times and exports valid balance history CSV")
    func exactResetAndCSVExport() {
        var cal = Calendar(identifier: .gregorian)
        let utc = TimeZone(secondsFromGMT: 0)!
        cal.timeZone = utc

        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 10, minute: 0))!
        let laterToday = cal.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 16, minute: 30))!
        let tomorrow = cal.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 9, minute: 15))!
        let nextWeek = cal.date(from: DateComponents(year: 2027, month: 1, day: 5, hour: 8, minute: 0))!

        #expect(BalanceFormatter.exactResetTime(laterToday, now: now, calendar: cal, timeZone: utc) == "Today 16:30")
        #expect(BalanceFormatter.exactResetTime(tomorrow, now: now, calendar: cal, timeZone: utc) == "Tomorrow 09:15")
        #expect(BalanceFormatter.exactResetTime(nextWeek, now: now, calendar: cal, timeZone: utc) == "Jan 5 08:00")
        #expect(BalanceFormatter.exactResetTime(now.addingTimeInterval(-60), now: now, calendar: cal, timeZone: utc) == nil)

        let preset = PresetCatalog.loadBuiltInPresets().first { $0.id == "openuncensored" }!
        let account = TrackedAccount.from(preset: preset, displayName: "OpenUncensored, Personal")
        let point = BalanceHistoryPoint(accountID: account.id, remaining: 14.25, currency: "USD", timestamp: now)
        let csv = String(decoding: BalanceFormatter.exportHistoryCSV(accounts: [account], snapshots: [:], history: [point]), as: UTF8.self)
        #expect(csv.hasPrefix("timestamp,provider,category,currency,remaining\n"))
        #expect(csv.contains("\"OpenUncensored, Personal\",Prepaid API,USD,14.2500"))
    }

    @Test("Skips Keychain storage for local CLI and Antigravity subscriptions while keeping Keychain for API keys and OAuth")
    func usesKeychainSecretRules() {
        let agy = TrackedAccount.subscription(provider: .antigravity, authMode: .localApp)
        let localCodex = TrackedAccount.subscription(provider: .chatgpt, authMode: .localApp)
        let oauthClaude = TrackedAccount.subscription(provider: .claude, authMode: .oauth)
        let manualZAI = TrackedAccount.subscription(provider: .zai, authMode: .manualToken)
        let apiCredit = TrackedAccount.from(preset: PresetCatalog.loadBuiltInPresets().first { $0.id == "openuncensored" }!)

        #expect(agy.usesKeychainSecret == false)
        #expect(localCodex.usesKeychainSecret == false)
        #expect(oauthClaude.usesKeychainSecret == true)
        #expect(manualZAI.usesKeychainSecret == true)
        #expect(apiCredit.usesKeychainSecret == true)
    }

    @Test("Distinguishes non-interactive Keychain lock from unlocked secret and persists keychainApprovalNeeded")
    func secretStoreNonInteractiveProbeAndStateFlag() throws {
        let id = UUID()
        let store = InMemorySecretStore(initial: [id: "ou-secret-key"], lockedIDs: [id])

        let silent = store.loadSecretResult(for: id, allowInteraction: false)
        #expect(silent.requiresInteraction == true)
        #expect(silent.value == nil)

        let unlocked = store.loadSecretResult(for: id, allowInteraction: true)
        #expect(unlocked == .found("ou-secret-key"))

        // Once unlocked, subsequent non-interactive probes succeed silently
        #expect(store.loadSecretResult(for: id, allowInteraction: false) == .found("ou-secret-key"))

        // SharedAppState persists keychainApprovalNeeded and decodes legacy JSON cleanly
        let legacyJSON = Data(#"{"accounts":[],"snapshots":[],"history":[],"customPresets":[],"preferences":{},"updatedAt":"2026-12-27T00:00:00Z"}"#.utf8)
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let decodedLegacy = try dec.decode(SharedAppState.self, from: legacyJSON)
        #expect(decodedLegacy.keychainApprovalNeeded == false)
    }
}
