#if DEBUG || CREDITBAR_DEMO
import Foundation
import Testing
@testable import CreditBarCore

@Suite("Demo Mode Isolation & Simulation Tests")
struct DemoModeTests {
    @Test("DemoBalanceFetcher simulates offline refreshes, deductions, top-ups, and JSON Inspector fields")
    func demoFetcherSimulationWorksOffline() async {
        let state = DemoFixtures.makeInitialState()
        let fetcher = DemoBalanceFetcher(
            initialSnapshots: state.snapshots,
            simulatedLatencyMilliseconds: 0
        )

        let chatGPT = state.accounts.first { $0.subscriptionProvider == .chatgpt }!
        let openUncensored = state.accounts.first { $0.presetID == "openuncensored" }!
        let openRouter = state.accounts.first { $0.presetID == "openrouter-credits" }!
        let deepSeek = state.accounts.first { $0.presetID == "deepseek" }!

        // Subscription refresh ticks down simulated quota cleanly and reset restores it
        let beforeCG = state.snapshots[chatGPT.id]!.primaryQuotaWindow!.remainingPercent
        let refreshedCG = await fetcher.fetchBalance(for: chatGPT, apiKey: "")
        #expect(refreshedCG.status == .ok)
        #expect(refreshedCG.planName == "Plus")
        #expect((refreshedCG.primaryQuotaWindow?.remainingPercent ?? 100) < beforeCG)

        fetcher.resetDemoSubscription(accountID: chatGPT.id)
        let resetCG = await fetcher.testConnection(for: chatGPT, apiKey: "")
        #expect(resetCG.snapshot.primaryQuotaWindow?.remainingPercent == 92)

        // Refresh deducts small usage without failing or returning auth errors
        let beforeOU = state.snapshots[openUncensored.id]!.remaining!
        let refreshedOU = await fetcher.fetchBalance(for: openUncensored, apiKey: "")
        #expect(refreshedOU.status == .ok)
        #expect(refreshedOU.total == nil)
        #expect(refreshedOU.remaining != nil && refreshedOU.remaining! < beforeOU)

        // OpenRouter keeps total - used computation intact
        let refreshedOR = await fetcher.fetchBalance(for: openRouter, apiKey: "")
        #expect(refreshedOR.status == .ok)
        #expect(refreshedOR.total == 50.0)
        #expect(refreshedOR.used != nil && refreshedOR.used! > 18.35)

        // Simulated top-up recovers a low-balance prepaid account back to healthy
        _ = fetcher.topUp(accountID: deepSeek.id, amount: 10.0)
        let toppedUpDS = await fetcher.fetchBalance(for: deepSeek, apiKey: "")
        #expect(toppedUpDS.status == .ok)
        #expect((toppedUpDS.remaining ?? 0) > 10.0)

        // Every subscription provider produces valid simulated demo windows offline
        for provider in SubscriptionProvider.allCases {
            let subAccount = TrackedAccount.subscription(provider: provider, authMode: provider.defaultAuthMode)
            let res = await fetcher.testConnection(for: subAccount, apiKey: "")
            #expect(res.snapshot.status == .ok, "Demo test failed for \(provider.rawValue)")
            #expect(res.snapshot.hasQuotaWindows == true, "Missing demo windows for \(provider.rawValue)")
        }

        // Test Connection returns inspectable pretty JSON + discovered numeric fields without deducting
        let testResult = await fetcher.testConnection(for: openUncensored, apiKey: "")
        #expect(testResult.snapshot.status == .ok)
        #expect(!testResult.prettyJSON.isEmpty)
        #expect(testResult.discoveredNumericFields.contains { $0.path == "balance_usd" })
        #expect(testResult.discoveredNumericFields.contains { $0.path == "remaining_usd" })
    }

    @Test("SharedStore keeps real live state strictly isolated from demo state file")
    func sharedStoreLiveAndDemoIsolation() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("creditbar-demo-isolation-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = SharedStore(fileURL: tmpDir.appendingPathComponent("creditbar-state.json"))

        // 1. Save real user account
        let realAccount = TrackedAccount(
            displayName: "My Real Production Key",
            presetID: "openuncensored",
            endpointURL: "https://api.openuncensored.com/v1/credits"
        )
        let liveState = SharedAppState(
            accounts: [realAccount],
            snapshots: [
                realAccount.id: BalanceSnapshot(accountID: realAccount.id, remaining: 42.0, currency: "USD", status: .ok)
            ]
        )
        try store.saveState(liveState)

        // 2. Enter Demo Mode -> writes ONLY demo file; effective state switches to demo
        let demoState = DemoFixtures.makeInitialState()
        try store.saveDemoState(demoState)

        #expect(store.isDemoStateActive == true)
        let effectiveDuringDemo = store.loadEffectiveState()
        #expect(effectiveDuringDemo.isDemo == true)
        #expect(effectiveDuringDemo.state.accounts.count == 7)
        #expect(effectiveDuringDemo.state.accounts.filter(\.isSubscription).count == 3)

        // Real file remains completely untouched even while Demo Mode is active
        let liveDuringDemo = store.loadState()
        #expect(liveDuringDemo.accounts.count == 1)
        #expect(liveDuringDemo.accounts.first?.displayName == "My Real Production Key")
        #expect(liveDuringDemo.snapshots[realAccount.id]?.remaining == 42.0)

        // 3. Exit Demo Mode -> deletes demo file; effective state immediately restores real live state
        store.clearDemoState()
        #expect(store.isDemoStateActive == false)
        let effectiveAfterExit = store.loadEffectiveState()
        #expect(effectiveAfterExit.isDemo == false)
        #expect(effectiveAfterExit.state.accounts.count == 1)
        #expect(effectiveAfterExit.state.accounts.first?.displayName == "My Real Production Key")
    }

    @Test("DemoBalanceFetcher simulates OpenAI and Claude Admin Cost Trackers cleanly")
    func demoSimulatesAdminCostTrackers() async {
        let fetcher = DemoBalanceFetcher(simulatedLatencyMilliseconds: 0)
        let presets = Dictionary(uniqueKeysWithValues: PresetCatalog.loadBuiltInPresets().map { ($0.id, $0) })

        let openAI = TrackedAccount.from(preset: presets["openai-admin-costs"]!)
        let openAIResult = await fetcher.testConnection(for: openAI, apiKey: "")
        #expect(openAIResult.snapshot.status == .ok)
        #expect((openAIResult.snapshot.used ?? 0) > 0)
        #expect(openAIResult.snapshot.extraSpendText == "MTD spend")

        var budgetedClaude = TrackedAccount.from(preset: presets["anthropic-admin-costs"]!)
        budgetedClaude.referenceBudget = 100.0
        let claudeResult = await fetcher.testConnection(for: budgetedClaude, apiKey: "")
        #expect(claudeResult.snapshot.status == .ok)
        #expect(claudeResult.snapshot.total == 100.0)
        #expect(abs((claudeResult.snapshot.remaining ?? 0) + (claudeResult.snapshot.used ?? 0) - 100.0) < 0.01)
    }
}
#endif
