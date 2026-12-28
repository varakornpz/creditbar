#if DEBUG || CREDITBAR_DEMO
import Foundation

/// Completely isolated demo fixtures and offline simulated fetcher.
/// Never touches real user Keychain entries, real `creditbar-state.json`, or the network.
public enum DemoFixtures {
    public static func makeInitialState(now: Date = Date()) -> SharedAppState {
        let presets = PresetCatalog.loadBuiltInPresets()
        func preset(_ id: String) -> ProviderPreset {
            presets.first { $0.id == id } ?? presets[0]
        }

        // Subscriptions (ChatGPT Plus, Claude Pro, Antigravity)
        let chatGPT = TrackedAccount.subscription(
            provider: .chatgpt,
            displayName: "ChatGPT",
            authMode: .oauth,
            accountEmail: "demo@example.com",
            isPinnedToMenuBar: true,
            lowQuotaThresholdPercent: 15.0,
            sortOrder: 0
        )

        let claude = TrackedAccount.subscription(
            provider: .claude,
            displayName: "Claude",
            authMode: .oauth,
            accountEmail: "demo@example.com",
            isPinnedToMenuBar: true,
            lowQuotaThresholdPercent: 15.0,
            sortOrder: 1
        )

        let antigravity = TrackedAccount.subscription(
            provider: .antigravity,
            displayName: "Antigravity",
            authMode: .localApp,
            accountEmail: "demo@example.com",
            isPinnedToMenuBar: true,
            lowQuotaThresholdPercent: 15.0,
            sortOrder: 2
        )

        // Prepaid & Capped API Credits
        let openUncensored = TrackedAccount.from(
            preset: preset("openuncensored"),
            displayName: "OpenUncensored",
            sortOrder: 3
        )

        var openRouter = TrackedAccount.from(
            preset: preset("openrouter-credits"),
            displayName: "OpenRouter Main",
            sortOrder: 4
        )
        openRouter.isPinnedToMenuBar = true

        let deepSeek = TrackedAccount.from(
            preset: preset("deepseek"),
            displayName: "DeepSeek API",
            sortOrder: 5
        )

        var nanoGPT = TrackedAccount.from(
            preset: preset("nanogpt"),
            displayName: "NanoGPT Prepaid",
            sortOrder: 6
        )
        nanoGPT.referenceBudget = 20.0

        let accounts = [chatGPT, claude, antigravity, openUncensored, openRouter, deepSeek, nanoGPT]

        let chatGPTSessionReset = now.addingTimeInterval(3 * 3600 + 18 * 60)
        let chatGPTWeeklyReset = now.addingTimeInterval(4 * 86_400 + 6 * 3600)
        let claudeSessionReset = now.addingTimeInterval(1 * 3600 + 42 * 60)
        let claudeWeeklyReset = now.addingTimeInterval(5 * 86_400 + 2 * 3600)
        let agySessionReset = now.addingTimeInterval(2 * 3600 + 50 * 60)
        let agyWeeklyReset = now.addingTimeInterval(6 * 86_400)

        let snapshots: [UUID: BalanceSnapshot] = [
            chatGPT.id: BalanceSnapshot(
                accountID: chatGPT.id,
                status: .ok,
                httpStatusCode: 200,
                matchedRemainingPath: "rate_limit.primary_window.used_percent",
                rawResponsePreview: #"{"plan_type": "plus", "rate_limit": {"primary_window": {"used_percent": 24, "limit_window_seconds": 18000}, "secondary_window": {"used_percent": 38, "limit_window_seconds": 604800}}}"#,
                fetchedAt: now,
                planName: "Plus",
                quotaWindows: [
                    QuotaWindow(
                        id: "session",
                        label: "Session",
                        usedPercent: 24,
                        resetsAt: chatGPTSessionReset,
                        periodSeconds: 18_000
                    ),
                    QuotaWindow(
                        id: "weekly",
                        label: "Weekly",
                        usedPercent: 38,
                        resetsAt: chatGPTWeeklyReset,
                        periodSeconds: 604_800
                    )
                ]
            ),
            claude.id: BalanceSnapshot(
                accountID: claude.id,
                status: .ok,
                httpStatusCode: 200,
                matchedRemainingPath: "five_hour.utilization",
                rawResponsePreview: #"{"five_hour": {"utilization": 58}, "seven_day": {"utilization": 22}, "extra_usage": {"is_enabled": true, "used_credits": 240, "monthly_limit": 2000, "currency": "USD"}}"#,
                fetchedAt: now,
                planName: "Pro",
                quotaWindows: [
                    QuotaWindow(
                        id: "session",
                        label: "Session",
                        usedPercent: 58,
                        resetsAt: claudeSessionReset,
                        periodSeconds: 18_000
                    ),
                    QuotaWindow(
                        id: "weekly",
                        label: "Weekly",
                        usedPercent: 22,
                        resetsAt: claudeWeeklyReset,
                        periodSeconds: 604_800
                    )
                ],
                extraSpendText: "Extra usage $2.40 / $20.00"
            ),
            antigravity.id: BalanceSnapshot(
                accountID: antigravity.id,
                status: .ok,
                httpStatusCode: nil,
                matchedRemainingPath: "command.data.groups[].buckets[].remaining_fraction",
                rawResponsePreview: #"{"status": "SUCCESS", "command": {"name": "usage", "data": {"groups": [{"buckets": [{"id": "gemini-5h", "window": "5h", "remaining_fraction": 0.84}, {"id": "3p-5h", "window": "5h", "remaining_fraction": 0.68}, {"id": "gemini-weekly", "window": "weekly", "remaining_fraction": 0.74}]}]}}}"#,
                fetchedAt: now,
                planName: "AI Pro",
                quotaWindows: [
                    QuotaWindow(
                        id: "gemini-5h",
                        label: "Gemini 5h",
                        usedPercent: 16,
                        resetsAt: agySessionReset,
                        periodSeconds: 18_000
                    ),
                    QuotaWindow(
                        id: "3p-5h",
                        label: "Claude / 3P 5h",
                        usedPercent: 32,
                        resetsAt: agySessionReset,
                        periodSeconds: 18_000
                    ),
                    QuotaWindow(
                        id: "gemini-weekly",
                        label: "Gemini Weekly",
                        usedPercent: 26,
                        resetsAt: agyWeeklyReset,
                        periodSeconds: 604_800
                    )
                ]
            ),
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
            if account.isSubscription {
                let bundle = SubscriptionTokenBundle(
                    accessToken: "demo-oauth-\(account.subscriptionProvider?.rawValue ?? "sub")",
                    refreshToken: "demo-refresh-token",
                    accountLabel: account.accountEmail ?? "demo@example.com"
                )
                secrets[account.id] = bundle.encodedString()
                continue
            }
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
/// Handles prepaid API JSON endpoints (via `JSONPathExtractor`) and all 15 subscription providers.
public final class DemoBalanceFetcher: BalanceFetching, @unchecked Sendable {
    private let lock = NSLock()
    private var simulatedBalances: [UUID: Double]
    private var simulatedTotals: [UUID: Double]
    private var simulatedSubscriptionWindows: [UUID: [QuotaWindow]]
    private var simulatedPlans: [UUID: String]
    private var simulatedExtraSpend: [UUID: String]
    private let simulatedLatencyNanoseconds: UInt64

    public init(
        initialSnapshots: [UUID: BalanceSnapshot] = [:],
        simulatedLatencyMilliseconds: UInt64 = 180
    ) {
        self.simulatedBalances = [:]
        self.simulatedTotals = [:]
        self.simulatedSubscriptionWindows = [:]
        self.simulatedPlans = [:]
        self.simulatedExtraSpend = [:]
        self.simulatedLatencyNanoseconds = simulatedLatencyMilliseconds * 1_000_000
        self.seed(from: initialSnapshots)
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
        simulatedSubscriptionWindows = [:]
        simulatedPlans = [:]
        simulatedExtraSpend = [:]
        for (id, snap) in snapshots {
            if let remaining = snap.remaining {
                simulatedBalances[id] = remaining
            }
            if let total = snap.total {
                simulatedTotals[id] = total
            }
            if let windows = snap.quotaWindows {
                simulatedSubscriptionWindows[id] = windows
            }
            if let plan = snap.planName {
                simulatedPlans[id] = plan
            }
            if let extra = snap.extraSpendText {
                simulatedExtraSpend[id] = extra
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

    public func resetDemoSubscription(accountID: UUID) {
        lock.lock()
        defer { lock.unlock() }
        if let existing = simulatedSubscriptionWindows[accountID] {
            simulatedSubscriptionWindows[accountID] = existing.map { win in
                QuotaWindow(
                    id: win.id,
                    label: win.label,
                    usedPercent: 8,
                    resetsAt: win.resetsAt,
                    periodSeconds: win.periodSeconds,
                    detailText: win.detailText
                )
            }
        }
    }

    private func simulate(for account: TrackedAccount, deductUsage: Bool) async -> ConnectionTestResult {
        if simulatedLatencyNanoseconds > 0 {
            try? await Task.sleep(nanoseconds: simulatedLatencyNanoseconds)
        }

        if account.isSubscription {
            return simulateSubscription(for: account, deductUsage: deductUsage)
        }

        if account.isAdminCostTracker {
            return simulateAdminCostTracker(for: account, deductUsage: deductUsage)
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

    private func simulateSubscription(for account: TrackedAccount, deductUsage: Bool) -> ConnectionTestResult {
        let now = Date()
        let provider = account.subscriptionProvider ?? .chatgpt

        let (windows, plan, extra): ([QuotaWindow], String, String?) = lock.withLock {
            var current = simulatedSubscriptionWindows[account.id] ?? defaultDemoWindows(for: provider, now: now)
            if deductUsage {
                current = current.enumerated().map { idx, win in
                    let delta = idx == 0 ? 4.0 : 1.5
                    let nextUsed = min(100.0, win.usedPercent + delta)
                    return QuotaWindow(
                        id: win.id,
                        label: win.label,
                        usedPercent: nextUsed,
                        resetsAt: win.resetsAt,
                        periodSeconds: win.periodSeconds,
                        detailText: win.detailText
                    )
                }
            }
            simulatedSubscriptionWindows[account.id] = current
            let resolvedPlan = simulatedPlans[account.id] ?? defaultDemoPlan(for: provider)
            simulatedPlans[account.id] = resolvedPlan
            return (current, resolvedPlan, simulatedExtraSpend[account.id])
        }

        let status = SubscriptionUsageParser.computeSubscriptionStatus(
            windows: account.visibleQuotaWindows(from: windows),
            lowThresholdPercent: account.lowBalanceThreshold
        )
        let previewObj: [String: Any] = [
            "provider": provider.rawValue,
            "plan": plan,
            "windows": windows.map { [
                "label": $0.label,
                "used_percent": Int($0.usedPercent.rounded()),
                "remaining_percent": Int($0.remainingPercent.rounded())
            ] }
        ]
        let previewData = (try? JSONSerialization.data(withJSONObject: previewObj, options: [.prettyPrinted, .sortedKeys])) ?? Data()
        let pretty = String(data: previewData, encoding: .utf8) ?? "{}"

        let snap = BalanceSnapshot(
            accountID: account.id,
            status: status,
            httpStatusCode: 200,
            matchedRemainingPath: "\(provider.rawValue).quota",
            rawResponsePreview: pretty,
            fetchedAt: now,
            planName: plan,
            quotaWindows: windows,
            extraSpendText: extra
        )
        return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: [])
    }

    private func simulateAdminCostTracker(for account: TrackedAccount, deductUsage: Bool) -> ConnectionTestResult {
        let now = Date()
        let isAnthropic = account.presetID == "anthropic-admin-costs"
            || account.endpointURL.localizedCaseInsensitiveContains("/v1/organizations/cost_report")

        let spend: Double = lock.withLock {
            let current = simulatedBalances[account.id] ?? (isAnthropic ? 18.45 : 34.80)
            let next = deductUsage ? ((current + (isAnthropic ? 0.65 : 1.10)) * 100).rounded() / 100 : current
            simulatedBalances[account.id] = next
            return next
        }

        let startTS = Int(BalanceFetcher.startOfCurrentUTCMonth(now: now).timeIntervalSince1970)
        let endTS = Int(now.timeIntervalSince1970)
        let payloadObj: [String: Any]
        if isAnthropic {
            payloadObj = [
                "data": [[
                    "starting_at": ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(startTS))),
                    "ending_at": ISO8601DateFormatter().string(from: now),
                    "results": [[
                        "amount": String(format: "%.2f", spend * 100.0),
                        "currency": "USD"
                    ]]
                ]],
                "has_more": false
            ]
        } else {
            payloadObj = [
                "object": "page",
                "data": [[
                    "object": "bucket",
                    "start_time": startTS,
                    "end_time": endTS,
                    "results": [[
                        "object": "organization.costs.result",
                        "amount": [
                            "value": spend,
                            "currency": "usd"
                        ]
                    ]]
                ]],
                "has_more": false
            ]
        }

        let data = (try? JSONSerialization.data(withJSONObject: payloadObj, options: [.sortedKeys])) ?? Data("{}".utf8)
        let pretty = JSONPathExtractor.prettyPrint(data: data)
        let snap = BalanceFetcher.makeAdminCostSnapshot(
            account: account,
            monthlySpend: spend,
            currency: "USD",
            httpStatusCode: 200,
            rawResponsePreview: pretty,
            fetchedAt: now
        )
        let discovered = (try? JSONSerialization.jsonObject(with: data))
            .map { JSONPathExtractor.discoverNumericFields(in: $0) } ?? []
        return ConnectionTestResult(snapshot: snap, prettyJSON: pretty, discoveredNumericFields: discovered)
    }

    private func defaultDemoWindows(for provider: SubscriptionProvider, now: Date) -> [QuotaWindow] {
        switch provider {
        case .chatgpt:
            return [
                QuotaWindow(id: "session", label: "Session", usedPercent: 24, resetsAt: now.addingTimeInterval(3 * 3600 + 15 * 60), periodSeconds: 18_000),
                QuotaWindow(id: "weekly", label: "Weekly", usedPercent: 38, resetsAt: now.addingTimeInterval(4 * 86_400 + 6 * 3600), periodSeconds: 604_800)
            ]
        case .claude:
            return [
                QuotaWindow(id: "session", label: "Session", usedPercent: 46, resetsAt: now.addingTimeInterval(2 * 3600 + 10 * 60), periodSeconds: 18_000),
                QuotaWindow(id: "weekly", label: "Weekly", usedPercent: 28, resetsAt: now.addingTimeInterval(5 * 86_400), periodSeconds: 604_800)
            ]
        case .antigravity:
            return [
                QuotaWindow(id: "gemini-5h", label: "Gemini 5h", usedPercent: 16, resetsAt: now.addingTimeInterval(2 * 3600 + 50 * 60), periodSeconds: 18_000),
                QuotaWindow(id: "3p-5h", label: "Claude / 3P 5h", usedPercent: 32, resetsAt: now.addingTimeInterval(2 * 3600 + 50 * 60), periodSeconds: 18_000),
                QuotaWindow(id: "gemini-weekly", label: "Gemini Weekly", usedPercent: 26, resetsAt: now.addingTimeInterval(6 * 86_400), periodSeconds: 604_800)
            ]
        case .cursor:
            return [
                QuotaWindow(id: "plan", label: "Plan usage", usedPercent: 34, resetsAt: now.addingTimeInterval(14 * 86_400), periodSeconds: 2_592_000)
            ]
        case .copilot:
            return [
                QuotaWindow(id: "premium", label: "Premium", usedPercent: 29, resetsAt: now.addingTimeInterval(19 * 86_400), periodSeconds: 2_592_000, detailText: "213 / 300 left")
            ]
        case .gemini:
            return [
                QuotaWindow(id: "pro", label: "Gemini Pro", usedPercent: 22, resetsAt: now.addingTimeInterval(11 * 3600), periodSeconds: 86_400),
                QuotaWindow(id: "flash", label: "Gemini Flash", usedPercent: 10, resetsAt: now.addingTimeInterval(11 * 3600), periodSeconds: 86_400)
            ]
        case .grok:
            return [
                QuotaWindow(id: "weekly", label: "Weekly", usedPercent: 31, resetsAt: now.addingTimeInterval(4 * 86_400), periodSeconds: 604_800)
            ]
        case .opencode:
            return [
                QuotaWindow(id: "session", label: "Session", usedPercent: 18, resetsAt: now.addingTimeInterval(4 * 3600), periodSeconds: 18_000),
                QuotaWindow(id: "weekly", label: "Weekly", usedPercent: 27, resetsAt: now.addingTimeInterval(5 * 86_400), periodSeconds: 604_800)
            ]
        case .amp:
            return [
                QuotaWindow(id: "agent", label: "Agent usage", usedPercent: 25, resetsAt: now.addingTimeInterval(21 * 86_400), periodSeconds: 2_592_000, detailText: "$15.00 / $20.00 left")
            ]
        case .devin:
            return [
                QuotaWindow(id: "daily", label: "Daily", usedPercent: 20, resetsAt: now.addingTimeInterval(9 * 3600), periodSeconds: 86_400),
                QuotaWindow(id: "weekly", label: "Weekly", usedPercent: 35, resetsAt: now.addingTimeInterval(4 * 86_400), periodSeconds: 604_800)
            ]
        case .kiro:
            return [
                QuotaWindow(id: "monthly", label: "Monthly", usedPercent: 36, resetsAt: now.addingTimeInterval(16 * 86_400), periodSeconds: 2_592_000, detailText: "320 / 500 credits left")
            ]
        case .zai:
            return [
                QuotaWindow(id: "session-18000", label: "Session", usedPercent: 28, resetsAt: now.addingTimeInterval(3 * 3600), periodSeconds: 18_000),
                QuotaWindow(id: "weekly-604800", label: "Weekly", usedPercent: 19, resetsAt: now.addingTimeInterval(5 * 86_400), periodSeconds: 604_800)
            ]
        case .minimax:
            return [
                QuotaWindow(id: "session", label: "Session", usedPercent: 24, resetsAt: now.addingTimeInterval(3 * 3600 + 20 * 60), periodSeconds: 18_000),
                QuotaWindow(id: "weekly", label: "Weekly", usedPercent: 15, resetsAt: now.addingTimeInterval(5 * 86_400), periodSeconds: 604_800)
            ]
        case .kimi:
            return [
                QuotaWindow(id: "session", label: "Session", usedPercent: 30, resetsAt: now.addingTimeInterval(2 * 3600 + 40 * 60), periodSeconds: 18_000),
                QuotaWindow(id: "weekly", label: "Weekly", usedPercent: 21, resetsAt: now.addingTimeInterval(4 * 86_400), periodSeconds: 604_800)
            ]
        case .ollama:
            return [
                QuotaWindow(id: "session", label: "Session", usedPercent: 19, resetsAt: now.addingTimeInterval(3 * 3600), periodSeconds: 18_000),
                QuotaWindow(id: "weekly", label: "Weekly", usedPercent: 26, resetsAt: now.addingTimeInterval(4 * 86_400), periodSeconds: 604_800)
            ]
        }
    }

    private func defaultDemoPlan(for provider: SubscriptionProvider) -> String {
        switch provider {
        case .chatgpt: return "Plus"
        case .claude: return "Pro"
        case .antigravity: return "AI Pro"
        case .cursor: return "Pro"
        case .copilot: return "Pro"
        case .gemini: return "Standard"
        case .grok: return "SuperGrok"
        case .opencode: return "Go"
        case .amp: return "Megawatt"
        case .devin: return "Core"
        case .kiro: return "Pro"
        case .zai: return "GLM Pro"
        case .minimax: return "Coding Plan"
        case .kimi: return "Allegro"
        case .ollama: return "Pro"
        }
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
                "balance_usd": roundedRemaining,
                "remaining_usd": roundedRemaining,
                "currency": currency.lowercased()
            ]
        default:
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
#endif
