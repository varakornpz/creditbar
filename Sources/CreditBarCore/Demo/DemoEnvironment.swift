import Foundation

/// Completely isolated demo fixtures and offline simulated fetcher.
/// Never touches real user Keychain entries, real `creditbar-state.json`, or the network.
public enum DemoFixtures {
    public static func makeInitialState(now: Date = Date()) -> SharedAppState {
        let presets = PresetCatalog.loadBuiltInPresets()
        func preset(_ id: String) -> ProviderPreset {
            presets.first { $0.id == id } ?? presets[0]
        }

        let openUncensored = TrackedAccount.from(
            preset: preset("openuncensored"),
            displayName: "OpenUncensored",
            sortOrder: 0
        )

        var openRouter = TrackedAccount.from(
            preset: preset("openrouter-credits"),
            displayName: "OpenRouter Main",
            sortOrder: 1
        )
        openRouter.isPinnedToMenuBar = true

        let deepSeek = TrackedAccount.from(
            preset: preset("deepseek"),
            displayName: "DeepSeek API",
            sortOrder: 2
        )

        var nanoGPT = TrackedAccount.from(
            preset: preset("nanogpt"),
            displayName: "NanoGPT Prepaid",
            sortOrder: 3
        )
        nanoGPT.referenceBudget = 20.0

        let accounts = [openUncensored, openRouter, deepSeek, nanoGPT]

        let snapshots: [UUID: BalanceSnapshot] = [
            openUncensored.id: BalanceSnapshot(
                accountID: openUncensored.id,
                remaining: 8.42,
                total: nil,
                used: nil,
                currency: "USD",
                status: .ok,
                httpStatusCode: 200,
                matchedRemainingPath: "balance",
                rawResponsePreview: #"{"balance": 8.42, "currency": "USD"}"#,
                fetchedAt: now
            ),
            openRouter.id: BalanceSnapshot(
                accountID: openRouter.id,
                remaining: 31.65,
                total: 50.0,
                used: 18.35,
                currency: "USD",
                status: .ok,
                httpStatusCode: 200,
                matchedRemainingPath: "data.total_credits - data.total_usage",
                rawResponsePreview: #"{"data": {"total_credits": 50.0, "total_usage": 18.35}}"#,
                fetchedAt: now
            ),
            deepSeek.id: BalanceSnapshot(
                accountID: deepSeek.id,
                remaining: 1.38,
                total: nil,
                used: nil,
                currency: "USD",
                status: .lowBalance,
                httpStatusCode: 200,
                matchedRemainingPath: "balance_infos[0].total_balance",
                rawResponsePreview: #"{"is_available": true, "balance_infos": [{"currency": "USD", "total_balance": "1.38"}]}"#,
                fetchedAt: now
            ),
            nanoGPT.id: BalanceSnapshot(
                accountID: nanoGPT.id,
                remaining: 14.90,
                total: nil,
                used: nil,
                currency: "USD",
                status: .ok,
                httpStatusCode: 200,
                matchedRemainingPath: "usd_balance",
                rawResponsePreview: #"{"usd_balance": "14.90"}"#,
                fetchedAt: now
            )
        ]

        var history: [BalanceHistoryPoint] = []
        let series: [(UUID, [Double])] = [
            (openUncensored.id, [10.00, 9.75, 9.40, 9.12, 8.85, 8.60, 8.42]),
            (openRouter.id, [46.20, 43.90, 41.10, 38.45, 35.80, 33.40, 31.65]),
            (deepSeek.id, [5.00, 4.30, 3.65, 2.95, 2.30, 1.82, 1.38]),
            (nanoGPT.id, [19.40, 18.50, 17.80, 17.10, 16.40, 15.55, 14.90])
        ]

        for (accountID, values) in series {
            for (idx, val) in values.enumerated() {
                let dayOffset = -(values.count - 1 - idx)
                let date = now.addingTimeInterval(Double(dayOffset) * 86_400)
                history.append(
                    BalanceHistoryPoint(
                        accountID: accountID,
                        remaining: val,
                        currency: "USD",
                        timestamp: date
                    )
                )
            }
        }

        return SharedAppState(
            accounts: accounts,
            snapshots: snapshots,
            history: history,
            customPresets: [],
            preferences: AppPreferences(),
            updatedAt: now
        )
    }

    public static func makeInitialSecretStore(for accounts: [TrackedAccount]) -> InMemorySecretStore {
        var secrets: [UUID: String] = [:]
        for account in accounts {
            switch account.presetID {
            case "openuncensored":
                secrets[account.id] = "ou-demo-preview-key"
            case "openrouter-credits", "openrouter-key":
                secrets[account.id] = "sk-or-v1-demo-preview-key"
            default:
                secrets[account.id] = "sk-demo-preview-key"
            }
        }
        return InMemorySecretStore(initial: secrets)
    }
}

/// Offline simulated `BalanceFetching` implementation used exclusively while Demo Mode is active.
/// Produces realistic JSON payloads matching each preset's schema and runs them through the real
/// `JSONPathExtractor`, so Refresh, burn-rate charts, and Test Connection all work offline without errors.
public final class DemoBalanceFetcher: BalanceFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var simulatedBalances: [UUID: Double]
    private var simulatedTotals: [UUID: Double]
    private let simulatedLatencyNanoseconds: UInt64

    public init(
        initialSnapshots: [UUID: BalanceSnapshot] = [:],
        simulatedLatencyMilliseconds: UInt64 = 180
    ) {
        var balances: [UUID: Double] = [:]
        var totals: [UUID: Double] = [:]
        for (id, snap) in initialSnapshots {
            if let remaining = snap.remaining {
                balances[id] = remaining
            }
            if let total = snap.total {
                totals[id] = total
            }
        }
        self.simulatedBalances = balances
        self.simulatedTotals = totals
        self.simulatedLatencyNanoseconds = simulatedLatencyMilliseconds * 1_000_000
    }

    public func fetchBalance(for account: TrackedAccount, apiKey: String) async -> BalanceSnapshot {
        await simulate(for: account, deductUsage: true).snapshot
    }

    public func testConnection(for account: TrackedAccount, apiKey: String) async -> ConnectionTestResult {
        await simulate(for: account, deductUsage: false)
    }

    public func seed(from snapshots: [UUID: BalanceSnapshot]) {
        lock.lock()
        defer { lock.unlock() }
        simulatedBalances = [:]
        simulatedTotals = [:]
        for (id, snap) in snapshots {
            if let remaining = snap.remaining {
                simulatedBalances[id] = remaining
            }
            if let total = snap.total {
                simulatedTotals[id] = total
            }
        }
    }

    public func topUp(accountID: UUID, amount: Double) -> Double {
        lock.lock()
        defer { lock.unlock() }
        let current = simulatedBalances[accountID] ?? 0
        let updated = current + max(amount, 0)
        simulatedBalances[accountID] = updated
        if let total = simulatedTotals[accountID] {
            simulatedTotals[accountID] = total + max(amount, 0)
        }
        return updated
    }

    private func simulate(for account: TrackedAccount, deductUsage: Bool) async -> ConnectionTestResult {
        if simulatedLatencyNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: simulatedLatencyNanoseconds)
        }

        let now = Date()
        let (balance, total) = nextValues(for: account, deductUsage: deductUsage)
        let payloadData = makeSimulatedPayload(for: account, remaining: balance, total: total)
        let pretty = JSONPathExtractor.prettyPrint(data: payloadData)

        guard let jsonObject = try? JSONSerialization.jsonObject(with: payloadData) else {
            let snap = BalanceSnapshot(
                accountID: account.id,
                currency: account.defaultCurrency,
                status: .parseError,
                errorMessage: "Demo payload generation failed.",
                fetchedAt: now
            )
            return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
        }

        // Exercise the exact same JSONPathExtractor rules used in Live Mode
        let discovered = JSONPathExtractor.discoverNumericFields(in: jsonObject)
        let totalMatch = JSONPathExtractor.extractFirstDouble(from: jsonObject, paths: account.totalPaths)
        let usedMatch = JSONPathExtractor.extractFirstDouble(from: jsonObject, paths: account.usedPaths)
        let directMatch = JSONPathExtractor.extractFirstDouble(from: jsonObject, paths: account.remainingPaths)
        let currencyMatch = JSONPathExtractor.extractFirstString(from: jsonObject, paths: account.currencyPaths)

        let resolvedCurrency = (currencyMatch?.value ?? account.defaultCurrency).uppercased()
        var resolvedRemaining = directMatch?.value
        var matchedPath = directMatch?.path

        if resolvedRemaining == nil, let t = totalMatch?.value, let u = usedMatch?.value {
            resolvedRemaining = max(t - u, 0)
            matchedPath = "\(totalMatch!.path) - \(usedMatch!.path)"
        }

        guard let remaining = resolvedRemaining else {
            let snap = BalanceSnapshot(
                accountID: account.id,
                total: totalMatch?.value,
                used: usedMatch?.value,
                currency: resolvedCurrency,
                status: .parseError,
                errorMessage: "Demo response received, but configured JSONPath did not match. Pick a field from the inspector below.",
                httpStatusCode: 200,
                rawResponsePreview: pretty,
                fetchedAt: now
            )
            return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: discovered)
        }

        let status: SnapshotStatus
        if remaining <= 0.0001 {
            status = .depleted
        } else if let threshold = account.lowBalanceThreshold, remaining <= threshold {
            status = .lowBalance
        } else {
            status = .ok
        }

        let snap = BalanceSnapshot(
            accountID: account.id,
            remaining: remaining,
            total: totalMatch?.value,
            used: usedMatch?.value,
            currency: resolvedCurrency,
            status: status,
            errorMessage: nil,
            httpStatusCode: 200,
            matchedRemainingPath: matchedPath,
            rawResponsePreview: pretty,
            fetchedAt: now
        )
        return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: discovered)
    }

    private func nextValues(for account: TrackedAccount, deductUsage: Bool) -> (remaining: Double, total: Double?) {
        lock.lock()
        defer { lock.unlock() }

        let initialBalance = simulatedBalances[account.id] ?? 12.50
        let total = simulatedTotals[account.id]
            ?? (account.totalPaths.isEmpty ? nil : max(initialBalance + 10.0, 25.0))

        guard deductUsage else {
            simulatedBalances[account.id] = initialBalance
            if let total { simulatedTotals[account.id] = total }
            return (initialBalance, total)
        }

        // Deterministic-feeling small deduction per manual refresh so charts & burn rate visibly move
        let step: Double
        switch account.presetID {
        case "openrouter-credits", "openrouter-key":
            step = 0.14
        case "deepseek":
            step = 0.05
        case "nanogpt":
            step = 0.09
        default:
            step = 0.07
        }

        let nextRemaining = max(((initialBalance - step) * 100).rounded() / 100, 0)
        simulatedBalances[account.id] = nextRemaining
        if let total { simulatedTotals[account.id] = total }
        return (nextRemaining, total)
    }

    private func makeSimulatedPayload(for account: TrackedAccount, remaining: Double, total: Double?) -> Data {
        let roundedRemaining = (remaining * 100).rounded() / 100
        let currency = account.defaultCurrency.uppercased()

        let object: [String: Any]
        switch account.presetID {
        case "openrouter-credits":
            let tot = max(total ?? 50.0, roundedRemaining)
            let used = max(((tot - roundedRemaining) * 100).rounded() / 100, 0)
            object = [
                "data": [
                    "total_credits": tot,
                    "total_usage": used
                ]
            ]
        case "openrouter-key":
            let tot = max(total ?? 25.0, roundedRemaining)
            let used = max(((tot - roundedRemaining) * 100).rounded() / 100, 0)
            object = [
                "data": [
                    "name": account.displayName,
                    "limit": tot,
                    "limit_remaining": roundedRemaining,
                    "usage": used
                ]
            ]
        case "deepseek":
            object = [
                "is_available": roundedRemaining > 0,
                "balance_infos": [
                    [
                        "currency": currency,
                        "total_balance": String(format: "%.2f", roundedRemaining),
                        "granted_balance": "0.00",
                        "topped_up_balance": String(format: "%.2f", roundedRemaining)
                    ]
                ]
            ]
        case "siliconflow-global", "siliconflow-cn":
            object = [
                "code": 20000,
                "status": true,
                "data": [
                    "balance": String(format: "%.2f", roundedRemaining),
                    "totalBalance": String(format: "%.2f", roundedRemaining)
                ]
            ]
        case "moonshot-ai", "moonshot-cn":
            object = [
                "code": 0,
                "status": true,
                "data": [
                    "available_balance": roundedRemaining,
                    "cash_balance": roundedRemaining,
                    "voucher_balance": 0.0
                ]
            ]
        case "nanogpt":
            object = [
                "usd_balance": String(format: "%.2f", roundedRemaining)
            ]
        case "oneapi-proxy":
            let tot = max(total ?? 25.0, roundedRemaining)
            let used = max(((tot - roundedRemaining) * 100).rounded() / 100, 0)
            object = [
                "total_granted": tot,
                "total_used": used,
                "total_available": roundedRemaining
            ]
        case "openuncensored":
            object = [
                "balance": roundedRemaining,
                "currency": currency
            ]
        default:
            // For custom endpoints, synthesize a payload matching the user's first remaining path when simple
            if let firstPath = account.remainingPaths.first, !firstPath.isEmpty, !firstPath.contains("[") {
                object = buildNestedDictionary(path: firstPath, leafValue: roundedRemaining, currency: currency)
            } else {
                object = [
                    "balance": roundedRemaining,
                    "currency": currency
                ]
            }
        }

        return (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
    }

    private func buildNestedDictionary(path: String, leafValue: Double, currency: String) -> [String: Any] {
        let cleaned = path.hasPrefix("$.") ? String(path.dropFirst(2)) : path
        let keys = cleaned.split(separator: ".").map(String.init)
        guard !keys.isEmpty else {
            return ["balance": leafValue, "currency": currency]
        }
        var current: Any = leafValue
        for key in keys.reversed() {
            current = [key: current]
        }
        var root = (current as? [String: Any]) ?? ["balance": leafValue]
        if root["currency"] == nil {
            root["currency"] = currency
        }
        return root
    }
}
