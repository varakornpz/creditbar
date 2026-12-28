import Foundation
import Testing
@testable import CreditBarCore

final class MockURLProtocol: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var handler: (@Sendable (URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}

@Suite("BalanceFetcher Tests", .serialized)
struct BalanceFetcherTests {
    private func makeFetcher() -> BalanceFetcher {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockURLProtocol.self]
        return BalanceFetcher(session: URLSession(configuration: config))
    }

    @Test("Computes remaining = total - used for OpenRouter credits")
    func openRouterComputedRemaining() async {
        MockURLProtocol.handler = { request in
            #expect(request.httpMethod == "GET")
            #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer sk-or-test")
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["Content-Type": "application/json"]
            )!
            let body = #"{"data":{"total_credits":50.0,"total_usage":12.5}}"#.data(using: .utf8)!
            return (response, body)
        }

        let account = TrackedAccount(
            displayName: "OpenRouter",
            presetID: "openrouter-credits",
            endpointURL: "https://openrouter.ai/api/v1/credits",
            remainingPaths: [],
            totalPaths: ["data.total_credits"],
            usedPaths: ["data.total_usage"]
        )

        let snap = await makeFetcher().fetchBalance(for: account, apiKey: "sk-or-test")
        #expect(snap.status == .ok)
        #expect(snap.remaining == 37.5)
        #expect(snap.total == 50.0)
        #expect(snap.used == 12.5)
        #expect(snap.currency == "USD")
    }

    @Test("Handles POST with custom x-api-key header (NanoGPT)")
    func nanoGPTPost() async {
        MockURLProtocol.handler = { request in
            #expect(request.httpMethod == "POST")
            #expect(request.value(forHTTPHeaderField: "x-api-key") == "ng-secret")
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            let body = #"{"usd_balance":"1.25"}"#.data(using: .utf8)!
            return (response, body)
        }

        let account = TrackedAccount(
            displayName: "NanoGPT",
            presetID: "nanogpt",
            method: .post,
            endpointURL: "https://nano-gpt.com/api/check-balance",
            authHeaderName: "x-api-key",
            authHeaderPrefix: "",
            requestBody: "{}",
            remainingPaths: ["usd_balance"],
            lowBalanceThreshold: 2.0
        )

        let snap = await makeFetcher().fetchBalance(for: account, apiKey: "ng-secret")
        #expect(snap.status == .lowBalance)
        #expect(snap.remaining == 1.25)
    }

    @Test("Classifies HTTP 401 as authError and HTTP 402 as depleted")
    func statusErrors() async {
        let account = TrackedAccount(
            displayName: "OpenUncensored",
            presetID: "openuncensored",
            endpointURL: "https://api.openuncensored.com/v1/credits",
            remainingPaths: ["balance"]
        )

        MockURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 401, httpVersion: nil, headerFields: nil)!
            return (response, #"{"error":"invalid_api_key"}"#.data(using: .utf8)!)
        }
        let authSnap = await makeFetcher().fetchBalance(for: account, apiKey: "ou-bad")
        #expect(authSnap.status == .authError)

        MockURLProtocol.handler = { request in
            let response = HTTPURLResponse(url: request.url!, statusCode: 402, httpVersion: nil, headerFields: nil)!
            return (response, #"{"error":"insufficient_quota"}"#.data(using: .utf8)!)
        }
        let depletedSnap = await makeFetcher().fetchBalance(for: account, apiKey: "ou-empty")
        #expect(depletedSnap.status == .depleted)
        #expect(depletedSnap.remaining == 0)
    }

    @Test("All built-in API presets parse their real-world live JSON payloads")
    func allBuiltInPresetsParseRealPayloads() async {
        let presets = Dictionary(uniqueKeysWithValues: PresetCatalog.loadBuiltInPresets().map { ($0.id, $0) })
        let fetcher = makeFetcher()

        // 1. OpenUncensored (flat balance_usd AND nested data.balance_usd / remaining_usd)
        let ou = TrackedAccount.from(preset: presets["openuncensored"]!)
        MockURLProtocol.handler = { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, #"{"balance_usd":12.34,"remaining_usd":12.30,"currency":"usd"}"#.data(using: .utf8)!)
        }
        let ouFlat = await fetcher.fetchBalance(for: ou, apiKey: "ou-test")
        #expect(ouFlat.status == .ok)
        #expect(ouFlat.remaining == 12.34)
        #expect(ouFlat.matchedRemainingPath == "balance_usd")
        #expect(ouFlat.currency == "USD")

        MockURLProtocol.handler = { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, #"{"object":"credits","data":{"remaining_usd":4.18,"balance_usd":4.20,"currency":"usd"}}"#.data(using: .utf8)!)
        }
        let ouNested = await fetcher.fetchBalance(for: ou, apiKey: "ou-test")
        #expect(ouNested.status == .ok)
        #expect(ouNested.remaining == 4.20)
        #expect(ouNested.matchedRemainingPath == "data.balance_usd")

        // 2. OpenRouter Key Limit (capped vs uncapped)
        let orKey = TrackedAccount.from(preset: presets["openrouter-key"]!)
        MockURLProtocol.handler = { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, #"{"data":{"limit":10.0,"limit_remaining":6.42,"usage":3.58}}"#.data(using: .utf8)!)
        }
        let orKeySnap = await fetcher.fetchBalance(for: orKey, apiKey: "sk-or-test")
        #expect(orKeySnap.status == .ok)
        #expect(orKeySnap.remaining == 6.42)
        #expect(orKeySnap.total == 10.0)

        MockURLProtocol.handler = { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, #"{"data":{"limit":null,"limit_remaining":null,"usage":3.58}}"#.data(using: .utf8)!)
        }
        let orKeyUnlimited = await fetcher.fetchBalance(for: orKey, apiKey: "sk-or-test")
        #expect(orKeyUnlimited.status == .parseError)
        #expect(orKeyUnlimited.errorMessage?.contains("data.usage") == true)

        // 3. DeepSeek
        let ds = TrackedAccount.from(preset: presets["deepseek"]!)
        MockURLProtocol.handler = { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, #"{"is_available":true,"balance_infos":[{"currency":"CNY","total_balance":"110.00","granted_balance":"10.00","topped_up_balance":"100.00"}]}"#.data(using: .utf8)!)
        }
        let dsSnap = await fetcher.fetchBalance(for: ds, apiKey: "sk-ds")
        #expect(dsSnap.status == .ok)
        #expect(dsSnap.remaining == 110.0)
        #expect(dsSnap.currency == "CNY")

        // 4. SiliconFlow CN (and siliconflow-global is retired)
        #expect(presets["siliconflow-global"] == nil)
        let sf = TrackedAccount.from(preset: presets["siliconflow-cn"]!)
        MockURLProtocol.handler = { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, #"{"code":20000,"status":true,"data":{"balance":"0.88","chargeBalance":"88.00","totalBalance":"88.88"}}"#.data(using: .utf8)!)
        }
        let sfSnap = await fetcher.fetchBalance(for: sf, apiKey: "sk-sf")
        #expect(sfSnap.status == .ok)
        #expect(sfSnap.remaining == 88.88)
        #expect(sfSnap.currency == "CNY")

        // 5. Moonshot Global & CN
        let ms = TrackedAccount.from(preset: presets["moonshot-ai"]!)
        MockURLProtocol.handler = { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, #"{"code":0,"status":true,"data":{"available_balance":49.58894,"voucher_balance":46.58893,"cash_balance":3.00001}}"#.data(using: .utf8)!)
        }
        let msSnap = await fetcher.fetchBalance(for: ms, apiKey: "sk-ms")
        #expect(msSnap.status == .ok)
        #expect(abs((msSnap.remaining ?? 0) - 49.58894) < 0.0001)

        // 6. NanoGPT canonical api.nano-gpt.com host
        let ng = TrackedAccount.from(preset: presets["nanogpt"]!)
        #expect(ng.endpointURL == "https://api.nano-gpt.com/api/check-balance")
        MockURLProtocol.handler = { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, #"{"usd_balance":"129.46956147","nano_balance":"26.71801147"}"#.data(using: .utf8)!)
        }
        let ngSnap = await fetcher.fetchBalance(for: ng, apiKey: "ng-key")
        #expect(ngSnap.status == .ok)
        #expect(abs((ngSnap.remaining ?? 0) - 129.46956147) < 0.0001)

        // 7. OneAPI / NewAPI (modern data.* response)
        let oa = TrackedAccount.from(preset: presets["oneapi-proxy"]!)
        MockURLProtocol.handler = { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, #"{"code":true,"message":"ok","data":{"total_granted":100,"total_used":25,"total_available":75}}"#.data(using: .utf8)!)
        }
        let oaSnap = await fetcher.fetchBalance(for: oa, apiKey: "sk-oa")
        #expect(oaSnap.status == .ok)
        #expect(oaSnap.remaining == 75)
        #expect(oaSnap.total == 100)
        #expect(oaSnap.used == 25)
    }

    @Test("Auto-migrates untouched legacy saved accounts without overwriting custom JSONPaths")
    func legacyAccountMigration() {
        let oldOpenUncensored = TrackedAccount(
            displayName: "OpenUncensored",
            presetID: "openuncensored",
            endpointURL: "https://api.openuncensored.com/v1/credits",
            remainingPaths: ["balance", "credits", "remaining", "usd_balance", "data.balance", "data.credits", "data.remaining"]
        )
        let customOpenUncensored = TrackedAccount(
            displayName: "OpenUncensored Custom",
            presetID: "openuncensored",
            endpointURL: "https://api.openuncensored.com/v1/credits",
            remainingPaths: ["custom_field"]
        )
        let oldNanoGPT = TrackedAccount(
            displayName: "NanoGPT",
            presetID: "nanogpt",
            method: .post,
            endpointURL: "https://nano-gpt.com/api/check-balance",
            remainingPaths: ["usd_balance"]
        )

        let migrated = PresetCatalog.migrateLegacyAccounts([oldOpenUncensored, customOpenUncensored, oldNanoGPT])
        #expect(migrated[0].remainingPaths.first == "balance_usd")
        #expect(migrated[0].remainingPaths.contains("remaining_usd"))
        #expect(migrated[1].remainingPaths == ["custom_field"])
        #expect(migrated[2].endpointURL == "https://api.nano-gpt.com/api/check-balance")
    }

    @Test("Classifies Z.AI HTTP 200 auth error codes (1001-1004) as authError")
    func zaiAuthCodeClassification() {
        let account = TrackedAccount.subscription(provider: .zai, authMode: .manualToken)
        let payload = #"{"code":1001,"msg":"Authentication parameter not received in Header, unable to authenticate","success":false}"#.data(using: .utf8)!
        let snap = SubscriptionUsageParser.parseZAIUsage(data: payload, httpStatusCode: 200, account: account)
        #expect(snap.status == .authError)
    }

    @Test("Fetches and paginates OpenAI Organization Costs API (USD dollars) with and without Ref. budget")
    func openAIAdminCostsAPI() async {
        let presets = Dictionary(uniqueKeysWithValues: PresetCatalog.loadBuiltInPresets().map { ($0.id, $0) })
        let preset = presets["openai-admin-costs"]!
        let account = TrackedAccount.from(preset: preset)
        #expect(account.isAdminCostTracker)
        #expect(account.isSpendOnlyTracker)

        let fetcher = makeFetcher()

        // 1. Multi-page spend summation in USD dollars (no budget -> MTD spend, status ok)
        MockURLProtocol.handler = { req in
            #expect(req.value(forHTTPHeaderField: "Authorization") == "Bearer sk-admin-test")
            let comps = URLComponents(url: req.url!, resolvingAgainstBaseURL: false)!
            let query = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).map { ($0.name, $0.value ?? "") })
            #expect(query["start_time"] != nil)
            #expect(query["bucket_width"] == "1d")
            #expect(query["limit"] == "31")

            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if query["page"] == "page-2" {
                let page2 = #"{"object":"page","data":[{"object":"bucket","results":[{"amount":{"value":"4.50","currency":"usd"}}]}],"has_more":false,"next_page":null}"#
                return (resp, page2.data(using: .utf8)!)
            }
            let page1 = #"{"object":"page","data":[{"object":"bucket","results":[{"amount":{"value":10.25,"currency":"usd"}},{"amount":{"value":2.00,"currency":"usd"}}]},{"object":"bucket","results":[]}],"has_more":true,"next_page":"page-2"}"#
            return (resp, page1.data(using: .utf8)!)
        }

        let mtdSnap = await fetcher.fetchBalance(for: account, apiKey: "sk-admin-test")
        #expect(mtdSnap.status == .ok)
        #expect(abs((mtdSnap.remaining ?? 0) - 16.75) < 0.0001)
        #expect(abs((mtdSnap.used ?? 0) - 16.75) < 0.0001)
        #expect(mtdSnap.total == nil)
        #expect(mtdSnap.currency == "USD")
        #expect(mtdSnap.matchedRemainingPath == "MTD spend")

        // 2. Empty month ($0.00 spend) stays .ok (not .depleted or .parseError)
        MockURLProtocol.handler = { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (resp, #"{"object":"page","data":[],"has_more":false,"next_page":null}"#.data(using: .utf8)!)
        }
        let zeroSnap = await fetcher.fetchBalance(for: account, apiKey: "sk-admin-test")
        #expect(zeroSnap.status == .ok)
        #expect(zeroSnap.remaining == 0)

        // 3. With Ref. budget ($20, low alert $5) -> remaining = $3.25 -> .lowBalance
        var budgeted = account
        budgeted.referenceBudget = 20.0
        budgeted.lowBalanceThreshold = 5.0
        #expect(!budgeted.isSpendOnlyTracker)
        MockURLProtocol.handler = { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            let body = #"{"object":"page","data":[{"object":"bucket","results":[{"amount":{"value":16.75,"currency":"usd"}}]}],"has_more":false,"next_page":null}"#
            return (resp, body.data(using: .utf8)!)
        }
        let budgetSnap = await fetcher.fetchBalance(for: budgeted, apiKey: "sk-admin-test")
        #expect(budgetSnap.status == .lowBalance)
        #expect(abs((budgetSnap.remaining ?? 0) - 3.25) < 0.0001)
        #expect(budgetSnap.total == 20.0)
        #expect(abs((budgetSnap.used ?? 0) - 16.75) < 0.0001)

        // 4. Non-admin project key HTTP 403 surfaces Admin key hint
        MockURLProtocol.handler = { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 403, httpVersion: nil, headerFields: nil)!
            return (resp, #"{"error":{"message":"insufficient permissions"}}"#.data(using: .utf8)!)
        }
        let authErr = await fetcher.fetchBalance(for: account, apiKey: "sk-proj-wrong")
        #expect(authErr.status == .authError)
        #expect(authErr.errorMessage?.contains("sk-admin-") == true)
    }

    @Test("Fetches Anthropic Organization Cost Report API and converts cents strings to USD dollars")
    func anthropicAdminCostsAPI() async {
        let presets = Dictionary(uniqueKeysWithValues: PresetCatalog.loadBuiltInPresets().map { ($0.id, $0) })
        let preset = presets["anthropic-admin-costs"]!
        let account = TrackedAccount.from(preset: preset)
        #expect(account.isAdminCostTracker)
        #expect(account.isSpendOnlyTracker)

        let fetcher = makeFetcher()

        // Anthropic returns lowest currency units (cents): "12550" + "450.50" = 13000.50 cents = $130.005 USD
        MockURLProtocol.handler = { req in
            #expect(req.value(forHTTPHeaderField: "x-api-key") == "sk-ant-admin-test")
            #expect(req.value(forHTTPHeaderField: "anthropic-version") == "2023-06-01")
            let comps = URLComponents(url: req.url!, resolvingAgainstBaseURL: false)!
            let query = Dictionary(uniqueKeysWithValues: (comps.queryItems ?? []).map { ($0.name, $0.value ?? "") })
            #expect(query["starting_at"]?.hasSuffix("T00:00:00Z") == true)
            #expect(query["bucket_width"] == "1d")

            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            let body = #"{"data":[{"starting_at":"2026-12-01T00:00:00Z","results":[{"amount":"12550","currency":"USD"}]},{"starting_at":"2026-12-02T00:00:00Z","results":[{"amount":"450.50","currency":"USD"}]}],"has_more":false,"next_page":null}"#
            return (resp, body.data(using: .utf8)!)
        }

        let mtdSnap = await fetcher.fetchBalance(for: account, apiKey: "sk-ant-admin-test")
        #expect(mtdSnap.status == .ok)
        #expect(abs((mtdSnap.remaining ?? 0) - 130.005) < 0.0001)
        #expect(abs((mtdSnap.used ?? 0) - 130.005) < 0.0001)
        #expect(mtdSnap.currency == "USD")

        // Spend-only Admin Cost Tracker is excluded from combined remaining-cash totalsByCurrency,
        // while a budgeted Admin Cost Tracker + prepaid wallet are summed cleanly.
        let prepaid = TrackedAccount.from(preset: presets["openuncensored"]!)
        var budgetedClaude = account
        budgetedClaude.id = UUID()
        budgetedClaude.referenceBudget = 200.0
        let budgetedSnap = BalanceFetcher.makeAdminCostSnapshot(
            account: budgetedClaude,
            monthlySpend: 130.0,
            currency: "USD"
        )
        let prepaidSnap = BalanceSnapshot(accountID: prepaid.id, remaining: 10.0, currency: "USD", status: .ok)

        let totals = BalanceFormatter.totalsByCurrency(
            accounts: [account, budgetedClaude, prepaid],
            snapshots: [
                account.id: mtdSnap,
                budgetedClaude.id: budgetedSnap,
                prepaid.id: prepaidSnap
            ]
        )
        #expect(totals.count == 1)
        #expect(totals[0].currency == "USD")
        #expect(abs(totals[0].total - 80.0) < 0.0001) // $70 budgeted remaining + $10 prepaid (excludes $130.005 spend-only)
    }

    @Test("DeepSeek smart selector matches preferred currency in multi-currency balance_infos")
    func deepSeekMultiCurrencySelection() throws {
        let dualPayload = """
        {
          "is_available": true,
          "balance_infos": [
            {"currency": "CNY", "total_balance": "0.00"},
            {"currency": "USD", "total_balance": "14.20"}
          ]
        }
        """.data(using: .utf8)!
        let dualObj = try JSONSerialization.jsonObject(with: dualPayload)

        let usdPick = BalanceFetcher.resolveDeepSeekBalanceInfo(from: dualObj, preferredCurrency: "USD")
        #expect(usdPick?.currency == "USD")
        #expect(usdPick?.remaining == 14.20)
        #expect(usdPick?.path == "balance_infos[1].total_balance")

        let cnyPick = BalanceFetcher.resolveDeepSeekBalanceInfo(from: dualObj, preferredCurrency: "CNY")
        #expect(cnyPick?.currency == "CNY")
        #expect(cnyPick?.remaining == 0.0)
        #expect(cnyPick?.path == "balance_infos[0].total_balance")

        // Single-currency CNY account falls back cleanly to CNY even when default preference is USD
        let cnyOnlyPayload = """
        {
          "is_available": true,
          "balance_infos": [
            {"currency": "CNY", "total_balance": "65.50"}
          ]
        }
        """.data(using: .utf8)!
        let cnyOnlyObj = try JSONSerialization.jsonObject(with: cnyOnlyPayload)
        let fallbackPick = BalanceFetcher.resolveDeepSeekBalanceInfo(from: cnyOnlyObj, preferredCurrency: "USD")
        #expect(fallbackPick?.currency == "CNY")
        #expect(fallbackPick?.remaining == 65.50)
    }
}
