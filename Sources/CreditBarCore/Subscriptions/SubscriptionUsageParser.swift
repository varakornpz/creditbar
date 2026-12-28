import Foundation

/// Pure, stateless parsers turning raw provider HTTP / CLI responses into normalized `BalanceSnapshot`s
/// with structured `QuotaWindow` entries.
public enum SubscriptionUsageParser {

    // MARK: - ChatGPT / Codex

    /// Parses `GET https://chatgpt.com/backend-api/wham/usage` responses.
    public static func parseChatGPTUsage(
        data: Data,
        httpStatusCode: Int = 200,
        headers: [String: String] = [:],
        account: TrackedAccount,
        now: Date = Date()
    ) -> BalanceSnapshot {
        let pretty = JSONPathExtractor.prettyPrint(data: data)
        guard let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return parseError(account: account, message: "ChatGPT usage response was not valid JSON.", httpStatus: httpStatusCode, pretty: pretty, now: now)
        }

        let lowerHeaders = Dictionary(
            headers.map { ($0.key.lowercased(), $0.value) },
            uniquingKeysWith: { _, new in new }
        )
        let headerPrimary = parseNumber(lowerHeaders["x-codex-primary-used-percent"])
        let headerSecondary = parseNumber(lowerHeaders["x-codex-secondary-used-percent"])

        let rateLimit = body["rate_limit"] as? [String: Any]
        var windows: [QuotaWindow] = []

        let rawPrimary = rateLimit?["primary_window"] as? [String: Any]
        let rawSecondary = rateLimit?["secondary_window"] as? [String: Any]

        let candidates: [(slot: Int, obj: [String: Any], used: Double)] = [
            (0, rawPrimary, headerPrimary),
            (1, rawSecondary, headerSecondary)
        ].compactMap { slot, obj, headerVal in
            let dict = obj ?? [:]
            guard let used = parseNumber(dict["used_percent"]) ?? headerVal else { return nil }
            return (slot, dict, clampPercent(used))
        }

        let sessionTarget = 18_000
        let weekTarget = 604_800

        let sessionWindow = candidates.first { parseInt($0.obj["limit_window_seconds"]) == sessionTarget }
            ?? candidates.first { $0.slot == 0 && parseInt($0.obj["limit_window_seconds"]) != weekTarget }
        let weeklyWindow = candidates.first { parseInt($0.obj["limit_window_seconds"]) == weekTarget }
            ?? candidates.first { $0.slot == 1 && parseInt($0.obj["limit_window_seconds"]) != sessionTarget }

        if let s = sessionWindow {
            windows.append(QuotaWindow(
                id: "session",
                label: "Session",
                usedPercent: s.used,
                resetsAt: parseUnixOrRelativeReset(s.obj, now: now),
                periodSeconds: parseInt(s.obj["limit_window_seconds"]) ?? sessionTarget
            ))
        }
        if let w = weeklyWindow {
            windows.append(QuotaWindow(
                id: "weekly",
                label: "Weekly",
                usedPercent: w.used,
                resetsAt: parseUnixOrRelativeReset(w.obj, now: now),
                periodSeconds: parseInt(w.obj["limit_window_seconds"]) ?? weekTarget
            ))
        }

        var extraSpendText: String?
        if let credits = body["credits"] as? [String: Any],
           parseBool(credits["has_credits"]) != false,
           let bal = parseNumber(credits["balance"]),
           bal > 0 {
            let dollars = bal * 0.04
            extraSpendText = "\(Int(bal.rounded(.down))) credits (\(BalanceFormatter.format(dollars, currency: "USD")))"
        }

        let planName = formatChatGPTPlan(body["plan_type"] as? String)
        guard !windows.isEmpty || extraSpendText != nil else {
            return parseError(account: account, message: "Connected to ChatGPT, but no active quota windows were returned for this plan.", httpStatus: httpStatusCode, pretty: pretty, now: now, planName: planName)
        }

        return okSnapshot(
            account: account,
            windows: windows,
            planName: planName,
            extraSpendText: extraSpendText,
            matchedPath: "rate_limit.primary_window.used_percent",
            httpStatus: httpStatusCode,
            pretty: pretty,
            now: now
        )
    }

    // MARK: - Claude

    /// Parses `GET https://api.anthropic.com/api/oauth/usage` responses.
    public static func parseClaudeUsage(
        data: Data,
        planName: String? = nil,
        httpStatusCode: Int = 200,
        account: TrackedAccount,
        now: Date = Date()
    ) -> BalanceSnapshot {
        let pretty = JSONPathExtractor.prettyPrint(data: data)
        guard let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return parseError(account: account, message: "Claude usage response was not valid JSON.", httpStatus: httpStatusCode, pretty: pretty, now: now, planName: planName)
        }

        var windows: [QuotaWindow] = []

        if let fiveHour = body["five_hour"] as? [String: Any],
           let used = parseNumber(fiveHour["utilization"]) {
            windows.append(QuotaWindow(
                id: "session",
                label: "Session",
                usedPercent: clampPercent(used),
                resetsAt: parseFlexibleDate(fiveHour["resets_at"]),
                periodSeconds: 18_000
            ))
        }

        if let sevenDay = body["seven_day"] as? [String: Any],
           let used = parseNumber(sevenDay["utilization"]) {
            windows.append(QuotaWindow(
                id: "weekly",
                label: "Weekly",
                usedPercent: clampPercent(used),
                resetsAt: parseFlexibleDate(sevenDay["resets_at"]),
                periodSeconds: 604_800
            ))
        }

        if let sonnet = body["seven_day_sonnet"] as? [String: Any],
           let used = parseNumber(sonnet["utilization"]) {
            windows.append(QuotaWindow(
                id: "sonnet",
                label: "Sonnet",
                usedPercent: clampPercent(used),
                resetsAt: parseFlexibleDate(sonnet["resets_at"]),
                periodSeconds: 604_800
            ))
        }

        var extraSpendText: String?
        if let extra = body["extra_usage"] as? [String: Any],
           parseBool(extra["is_enabled"]) == true {
            let currency = (extra["currency"] as? String) ?? "USD"
            let decimals = parseNumber(extra["decimal_places"]) ?? 2
            let divisor = pow(10.0, decimals)
            let used = (parseNumber(extra["used_credits"]) ?? 0) / divisor
            if let monthlyLimit = parseNumber(extra["monthly_limit"]), monthlyLimit > 0 {
                let limit = monthlyLimit / divisor
                extraSpendText = "Extra usage \(BalanceFormatter.format(used, currency: currency)) / \(BalanceFormatter.format(limit, currency: currency))"
            } else if used > 0 {
                extraSpendText = "Extra usage \(BalanceFormatter.format(used, currency: currency))"
            }
        }

        guard !windows.isEmpty else {
            return parseError(account: account, message: "Connected to Claude, but no usage windows were returned.", httpStatus: httpStatusCode, pretty: pretty, now: now, planName: planName)
        }

        return okSnapshot(
            account: account,
            windows: windows,
            planName: planName,
            extraSpendText: extraSpendText,
            matchedPath: "five_hour.utilization",
            httpStatus: httpStatusCode,
            pretty: pretty,
            now: now
        )
    }

    public static func formatClaudePlan(organizationType: String?, rateLimitTier: String?) -> String? {
        guard let org = organizationType?.trimmingCharacters(in: .whitespacesAndNewlines), !org.isEmpty else {
            return nil
        }
        let cleaned = org.hasPrefix("claude_") ? String(org.dropFirst("claude_".count)) : org
        guard !cleaned.isEmpty else { return nil }
        let base = titleCase(cleaned)
        let tier = (rateLimitTier ?? "").lowercased()
        if base == "Ultra" || (base == "Max" && (tier.contains("ultra") || tier.contains("20x"))) {
            return "Max 20x"
        }
        if base == "Max" && tier.contains("5x") {
            return "Max 5x"
        }
        return base
    }

    // MARK: - Antigravity (`agy usage --json`)

    /// Parses official `agy usage --json` CLI output.
    public static func parseAntigravityUsage(
        data: Data,
        account: TrackedAccount,
        now: Date = Date()
    ) -> BalanceSnapshot {
        let pretty = JSONPathExtractor.prettyPrint(data: data)
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              (root["status"] as? String) == "SUCCESS",
              let command = root["command"] as? [String: Any],
              (command["name"] as? String) == "usage",
              let cmdData = command["data"] as? [String: Any],
              let groups = cmdData["groups"] as? [[String: Any]] else {
            return parseError(account: account, message: "Unexpected output from Antigravity CLI (agy usage --json).", httpStatus: nil, pretty: pretty, now: now)
        }

        let orderedSpecs: [(id: String, label: String, window: String, period: Int)] = [
            ("gemini-5h", "Gemini 5h", "5h", 18_000),
            ("gemini-weekly", "Gemini Weekly", "weekly", 604_800),
            ("gemini-argon-wtu-weekly", "Argon Weekly", "weekly", 604_800),
            ("3p-5h", "Claude / 3P 5h", "5h", 18_000),
            ("3p-weekly", "Claude / 3P Weekly", "weekly", 604_800)
        ]

        var byID: [String: QuotaWindow] = [:]
        for group in groups {
            guard let buckets = group["buckets"] as? [[String: Any]] else { continue }
            for bucket in buckets {
                guard let id = bucket["id"] as? String,
                      parseBool(bucket["disabled"]) != true,
                      let spec = orderedSpecs.first(where: { $0.id == id }),
                      let remainingFraction = parseNumber(bucket["remaining_fraction"]),
                      (0.0...1.0).contains(remainingFraction) else {
                    continue
                }
                if let win = bucket["window"] as? String, win != spec.window {
                    continue
                }
                let rawReset = parseFlexibleDate(bucket["reset_time"])
                // agy reports Unix epoch (1970-01-01T00:00:00Z) for an untouched window.
                let resetsAt = rawReset.flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil }
                byID[id] = QuotaWindow(
                    id: id,
                    label: spec.label,
                    usedPercent: clampPercent((1.0 - remainingFraction) * 100.0),
                    resetsAt: resetsAt,
                    periodSeconds: spec.period
                )
            }
        }

        let windows = orderedSpecs.compactMap { byID[$0.id] }
        guard !windows.isEmpty else {
            return parseError(account: account, message: "Antigravity CLI returned no active quota buckets.", httpStatus: nil, pretty: pretty, now: now)
        }

        return okSnapshot(
            account: account,
            windows: windows,
            planName: nil,
            extraSpendText: nil,
            matchedPath: "command.data.groups[].buckets[].remaining_fraction",
            httpStatus: nil,
            pretty: pretty,
            now: now
        )
    }

    // MARK: - Cursor

    /// Parses `GET https://cursor.com/api/usage-summary` or `POST GetCurrentPeriodUsage` responses.
    public static func parseCursorUsage(
        data: Data,
        httpStatusCode: Int = 200,
        account: TrackedAccount,
        now: Date = Date()
    ) -> BalanceSnapshot {
        let pretty = JSONPathExtractor.prettyPrint(data: data)
        guard let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return parseError(account: account, message: "Cursor usage response was not valid JSON.", httpStatus: httpStatusCode, pretty: pretty, now: now)
        }

        var windows: [QuotaWindow] = []
        var extraSpendText: String?

        let resetsAt = parseFlexibleDate(body["billingCycleEnd"])
        let planName = (body["membershipType"] as? String).map(titleCase)
            ?? (body["planName"] as? String).map(titleCase)

        if let individual = body["individualUsage"] as? [String: Any] {
            if let plan = individual["plan"] as? [String: Any] {
                if let totalUsed = parseNumber(plan["totalPercentUsed"]) {
                    windows.append(QuotaWindow(
                        id: "plan",
                        label: "Plan usage",
                        usedPercent: clampPercent(totalUsed),
                        resetsAt: resetsAt,
                        periodSeconds: 2_592_000
                    ))
                }
                if let autoUsed = parseNumber(plan["autoPercentUsed"]), autoUsed > 0 || windows.isEmpty {
                    windows.append(QuotaWindow(
                        id: "auto",
                        label: "Cursor models",
                        usedPercent: clampPercent(autoUsed),
                        resetsAt: resetsAt,
                        periodSeconds: 2_592_000
                    ))
                }
                if let apiUsed = parseNumber(plan["apiPercentUsed"]), apiUsed > 0 {
                    windows.append(QuotaWindow(
                        id: "api",
                        label: "Other models",
                        usedPercent: clampPercent(apiUsed),
                        resetsAt: resetsAt,
                        periodSeconds: 2_592_000
                    ))
                }
            }
            if let onDemand = individual["onDemand"] as? [String: Any],
               parseBool(onDemand["enabled"]) != false,
               let usedCents = parseNumber(onDemand["used"]) {
                let usedDollars = usedCents / 100.0
                if let limitCents = parseNumber(onDemand["limit"]), limitCents > 0 {
                    let limitDollars = limitCents / 100.0
                    extraSpendText = "On-demand \(BalanceFormatter.format(usedDollars, currency: "USD")) / \(BalanceFormatter.format(limitDollars, currency: "USD"))"
                } else if usedDollars > 0 {
                    extraSpendText = "On-demand \(BalanceFormatter.format(usedDollars, currency: "USD"))"
                }
            }
        }

        if windows.isEmpty, let planUsage = body["planUsage"] as? [String: Any] {
            if let totalPct = parseNumber(planUsage["totalPercentUsed"]) {
                windows.append(QuotaWindow(
                    id: "plan",
                    label: "Plan usage",
                    usedPercent: clampPercent(totalPct),
                    resetsAt: resetsAt,
                    periodSeconds: 2_592_000
                ))
            } else if let limit = parseNumber(planUsage["limit"]), limit > 0 {
                let spent: Double?
                if let explicitSpend = parseNumber(planUsage["totalSpend"]), explicitSpend >= 0 {
                    spent = explicitSpend
                } else if let explicitRemaining = parseNumber(planUsage["remaining"]), explicitRemaining >= 0 {
                    spent = max(0, limit - explicitRemaining)
                } else {
                    spent = nil
                }
                if let spent {
                    let pct = clampPercent((spent / limit) * 100.0)
                    windows.append(QuotaWindow(
                        id: "plan",
                        label: "Plan usage",
                        usedPercent: pct,
                        resetsAt: resetsAt,
                        periodSeconds: 2_592_000,
                        detailText: "\(BalanceFormatter.format(spent / 100.0, currency: "USD")) / \(BalanceFormatter.format(limit / 100.0, currency: "USD"))"
                    ))
                }
            }
        }

        guard !windows.isEmpty else {
            return parseError(account: account, message: "Connected to Cursor, but no active plan usage meter was found.", httpStatus: httpStatusCode, pretty: pretty, now: now, planName: planName)
        }

        return okSnapshot(
            account: account,
            windows: windows,
            planName: planName,
            extraSpendText: extraSpendText,
            matchedPath: "individualUsage.plan.totalPercentUsed",
            httpStatus: httpStatusCode,
            pretty: pretty,
            now: now
        )
    }

    // MARK: - GitHub Copilot

    /// Parses `GET https://api.github.com/copilot_internal/user` responses.
    public static func parseCopilotUsage(
        data: Data,
        httpStatusCode: Int = 200,
        account: TrackedAccount,
        now: Date = Date()
    ) -> BalanceSnapshot {
        let pretty = JSONPathExtractor.prettyPrint(data: data)
        guard let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return parseError(account: account, message: "GitHub Copilot response was not valid JSON.", httpStatus: httpStatusCode, pretty: pretty, now: now)
        }

        let planName = (body["copilot_plan"] as? String).map(titleCase)
        let resetsAt = parseFlexibleDate(body["quota_reset_date"])
            ?? parseFlexibleDate(body["limited_user_reset_date"])

        var windows: [QuotaWindow] = []
        var extraSpendText: String?

        if let snapshots = body["quota_snapshots"] as? [String: Any] {
            if let premium = snapshots["premium_interactions"] as? [String: Any] {
                if let win = copilotWindow(id: "premium", label: "Premium", raw: premium, resetsAt: resetsAt) {
                    windows.append(win)
                }
                if parseBool(premium["overage_permitted"]) == true,
                   let overage = parseNumber(premium["overage_count"]), overage > 0 {
                    extraSpendText = "Extra requests: \(Int(overage.rounded()))"
                }
            }
            if let chat = snapshots["chat"] as? [String: Any],
               let win = copilotWindow(id: "chat", label: "Chat", raw: chat, resetsAt: resetsAt) {
                windows.append(win)
            }
            if let completions = snapshots["completions"] as? [String: Any],
               let win = copilotWindow(id: "completions", label: "Completions", raw: completions, resetsAt: resetsAt) {
                windows.append(win)
            }
        }

        if windows.isEmpty,
           let limited = body["limited_user_quotas"] as? [String: Any],
           let monthly = body["monthly_quotas"] as? [String: Any] {
            for (key, label) in [("chat", "Chat"), ("completions", "Completions")] {
                if let total = parseNumber(monthly[key]), total > 0,
                   let remaining = parseNumber(limited[key]) {
                    let used = max(0, total - remaining)
                    let usedPct = clampPercent((used / total) * 100.0)
                    windows.append(QuotaWindow(
                        id: key,
                        label: label,
                        usedPercent: usedPct,
                        resetsAt: resetsAt,
                        periodSeconds: 2_592_000,
                        detailText: "\(Int(remaining.rounded())) / \(Int(total.rounded())) left"
                    ))
                }
            }
        }

        guard !windows.isEmpty else {
            return parseError(account: account, message: "Copilot quota data is unavailable for this GitHub account.", httpStatus: httpStatusCode, pretty: pretty, now: now, planName: planName)
        }

        return okSnapshot(
            account: account,
            windows: windows,
            planName: planName,
            extraSpendText: extraSpendText,
            matchedPath: "quota_snapshots.premium_interactions.percent_remaining",
            httpStatus: httpStatusCode,
            pretty: pretty,
            now: now
        )
    }

    // MARK: - Gemini CLI (Google Cloud Code Assist)

    /// Parses `POST https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota`.
    public static func parseGeminiUsage(
        data: Data,
        planName: String? = nil,
        httpStatusCode: Int = 200,
        account: TrackedAccount,
        now: Date = Date()
    ) -> BalanceSnapshot {
        let pretty = JSONPathExtractor.prettyPrint(data: data)
        guard let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let buckets = body["buckets"] as? [[String: Any]], !buckets.isEmpty else {
            return parseError(account: account, message: "Gemini CLI returned no quota buckets.", httpStatus: httpStatusCode, pretty: pretty, now: now, planName: planName)
        }

        // Group lowest remainingFraction per modelId
        var perModel: [String: (fraction: Double, resetAt: Date?)] = [:]
        for bucket in buckets {
            guard let modelID = bucket["modelId"] as? String,
                  let fraction = parseNumber(bucket["remainingFraction"]) else {
                continue
            }
            let clamped = min(max(fraction, 0), 1)
            let reset = parseFlexibleDate(bucket["resetTime"])
            if let existing = perModel[modelID], clamped >= existing.fraction {
                continue
            }
            perModel[modelID] = (clamped, reset)
        }

        func pickTier(id: String, label: String, predicate: (String) -> Bool) -> QuotaWindow? {
            let matching = perModel
                .filter { predicate($0.key.lowercased()) }
                .sorted { $0.key < $1.key }
            guard let lowest = matching.min(by: { $0.value.fraction < $1.value.fraction }) else {
                return nil
            }
            return QuotaWindow(
                id: id,
                label: label,
                usedPercent: clampPercent((1.0 - lowest.value.fraction) * 100.0),
                resetsAt: lowest.value.resetAt,
                periodSeconds: 86_400
            )
        }

        var windows: [QuotaWindow] = []
        if let pro = pickTier(id: "pro", label: "Gemini Pro", predicate: { $0.contains("pro") }) {
            windows.append(pro)
        }
        if let flash = pickTier(id: "flash", label: "Gemini Flash", predicate: { $0.contains("flash") && !$0.contains("flash-lite") }) {
            windows.append(flash)
        }
        if let lite = pickTier(id: "flash-lite", label: "Flash Lite", predicate: { $0.contains("flash-lite") }) {
            windows.append(lite)
        }
        if windows.isEmpty, let anyLowest = perModel.min(by: { $0.value.fraction < $1.value.fraction }) {
            windows.append(QuotaWindow(
                id: "daily",
                label: "Daily",
                usedPercent: clampPercent((1.0 - anyLowest.value.fraction) * 100.0),
                resetsAt: anyLowest.value.resetAt,
                periodSeconds: 86_400
            ))
        }

        guard !windows.isEmpty else {
            return parseError(account: account, message: "No readable Gemini model quotas were found.", httpStatus: httpStatusCode, pretty: pretty, now: now, planName: planName)
        }

        return okSnapshot(
            account: account,
            windows: windows,
            planName: planName,
            extraSpendText: nil,
            matchedPath: "buckets[].remainingFraction",
            httpStatus: httpStatusCode,
            pretty: pretty,
            now: now
        )
    }

    // MARK: - Grok / xAI

    /// Parses `GET https://cli-chat-proxy.grok.com/v1/billing?format=credits`.
    public static func parseGrokUsage(
        data: Data,
        planName: String? = nil,
        httpStatusCode: Int = 200,
        account: TrackedAccount,
        now: Date = Date()
    ) -> BalanceSnapshot {
        let pretty = JSONPathExtractor.prettyPrint(data: data)
        guard let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return parseError(account: account, message: "Grok usage response was not valid JSON.", httpStatus: httpStatusCode, pretty: pretty, now: now, planName: planName)
        }

        if httpStatusCode == 412,
           let err = body["error"] as? String,
           err.localizedCaseInsensitiveContains("no personal team") {
            return parseError(account: account, message: "Grok team accounts have no personal quota.", httpStatus: httpStatusCode, pretty: pretty, now: now, planName: planName)
        }

        guard let config = body["config"] as? [String: Any],
              let period = config["currentPeriod"] as? [String: Any],
              let start = parseFlexibleDate(period["start"]),
              let end = parseFlexibleDate(period["end"]),
              end > start else {
            return parseError(account: account, message: "Grok billing config did not include an active usage period.", httpStatus: httpStatusCode, pretty: pretty, now: now, planName: planName)
        }

        // Proto-JSON omits 0-valued numeric fields, so absent creditUsagePercent means 0% used.
        let usedPercent = clampPercent(parseNumber(config["creditUsagePercent"]) ?? 0)
        let periodType = (period["type"] as? String) ?? ""
        let label = periodType == "USAGE_PERIOD_TYPE_WEEKLY" ? "Weekly" : "Period"
        let periodSeconds = max(1, Int(end.timeIntervalSince(start).rounded()))

        let windows = [
            QuotaWindow(
                id: "weekly",
                label: label,
                usedPercent: usedPercent,
                resetsAt: end,
                periodSeconds: periodSeconds
            )
        ]

        var extraSpendText: String?
        if let capObj = config["onDemandCap"] as? [String: Any],
           let capCents = parseNumber(capObj["val"]), capCents > 0 {
            extraSpendText = "Pay-as-you-go cap \(BalanceFormatter.format(capCents / 100.0, currency: "USD"))"
        }

        return okSnapshot(
            account: account,
            windows: windows,
            planName: planName,
            extraSpendText: extraSpendText,
            matchedPath: "config.creditUsagePercent",
            httpStatus: httpStatusCode,
            pretty: pretty,
            now: now
        )
    }

    // MARK: - OpenCode Go

    /// Parses `GET https://opencode.ai/zen/go/v1/usage`.
    public static func parseOpenCodeUsage(
        data: Data,
        planName: String? = nil,
        httpStatusCode: Int = 200,
        account: TrackedAccount,
        now: Date = Date()
    ) -> BalanceSnapshot {
        let pretty = JSONPathExtractor.prettyPrint(data: data)
        guard let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let usage = body["usage"] as? [String: Any] else {
            return parseError(account: account, message: "OpenCode Go usage response was not valid JSON.", httpStatus: httpStatusCode, pretty: pretty, now: now, planName: planName)
        }

        var windows: [QuotaWindow] = []
        let specs: [(key: String, id: String, label: String, period: Int, dropPlaceholder: Bool)] = [
            ("rolling", "session", "Session", 18_000, true),
            ("weekly", "weekly", "Weekly", 604_800, false),
            ("monthly", "monthly", "Monthly", 2_592_000, false)
        ]

        for spec in specs {
            guard let obj = usage[spec.key] as? [String: Any],
                  let pct = parseNumber(obj["percent"]) else { continue }
            let used = clampPercent(pct)
            var resetsAt = parseFlexibleDate(obj["resetsAt"])
            if spec.dropPlaceholder, used == 0, let r = resetsAt {
                let distance = abs(r.timeIntervalSince(now) - TimeInterval(spec.period))
                if distance <= 2.0 {
                    resetsAt = nil
                }
            }
            windows.append(QuotaWindow(
                id: spec.id,
                label: spec.label,
                usedPercent: used,
                resetsAt: resetsAt,
                periodSeconds: spec.period
            ))
        }

        guard !windows.isEmpty else {
            return parseError(account: account, message: "OpenCode Go returned no usage windows.", httpStatus: httpStatusCode, pretty: pretty, now: now, planName: planName)
        }

        return okSnapshot(
            account: account,
            windows: windows,
            planName: planName,
            extraSpendText: nil,
            matchedPath: "usage.rolling.percent",
            httpStatus: httpStatusCode,
            pretty: pretty,
            now: now
        )
    }

    public static func parseOpenCodePlan(from data: Data) -> String? {
        guard let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let product = body["product"] as? String else { return nil }
        switch product.lowercased() {
        case "go": return "Go"
        case "go-plus": return "Go Plus"
        case "go-teams": return "Go Teams"
        default: return titleCase(product)
        }
    }

    // MARK: - Amp

    /// Parses `POST https://ampcode.com/api/internal?userDisplayBalanceInfo`.
    public static func parseAmpUsage(
        data: Data,
        httpStatusCode: Int = 200,
        account: TrackedAccount,
        now: Date = Date()
    ) -> BalanceSnapshot {
        let pretty = JSONPathExtractor.prettyPrint(data: data)
        guard let rawText = extractAmpDisplayText(from: data) else {
            return parseError(account: account, message: "Amp did not return a display balance summary.", httpStatus: httpStatusCode, pretty: pretty, now: now)
        }

        var planName: String?
        var windows: [QuotaWindow] = []
        var extraSpendText: String?

        if let match = firstRegexMatch(#"Amp ([^\n]+?) Tier: agent usage \$([0-9.,]+) of \$([0-9.,]+) remaining([^\n]*)"#, in: rawText),
           let left = parseFormattedNumber(match[2]),
           let limit = parseFormattedNumber(match[3]),
           limit > 0 {
            planName = match[1].trimmingCharacters(in: .whitespacesAndNewlines)
            let rest = match[4]
            let period = parseAmpBillingPeriod(in: rest)
            let periodSec = period.map { max(1, Int($0.end.timeIntervalSince($0.start).rounded())) }
            let usedPct = clampPercent(((limit - left) / limit) * 100.0)
            windows.append(QuotaWindow(
                id: "agent",
                label: "Agent usage",
                usedPercent: usedPct,
                resetsAt: period?.end,
                periodSeconds: periodSec ?? 2_592_000,
                detailText: "\(BalanceFormatter.format(left, currency: "USD")) / \(BalanceFormatter.format(limit, currency: "USD")) left"
            ))

            if let orb = firstRegexMatch(#"orb usage ([0-9.,]+)h of ([0-9.,]+)h"#, in: rest),
               let orbLeft = parseFormattedNumber(orb[1]),
               let orbLimit = parseFormattedNumber(orb[2]),
               orbLimit > 0 {
                windows.append(QuotaWindow(
                    id: "orb",
                    label: "Orb hours",
                    usedPercent: clampPercent(((orbLimit - orbLeft) / orbLimit) * 100.0),
                    resetsAt: period?.end,
                    periodSeconds: periodSec ?? 2_592_000,
                    detailText: "\(String(format: "%.1f", orbLeft))h / \(String(format: "%.0f", orbLimit))h left"
                ))
            }
        }

        if let freeDollars = firstRegexMatch(#"Amp Free: \$([0-9.,]+)\s*/\s*\$([0-9.,]+) remaining"#, in: rawText),
           let left = parseFormattedNumber(freeDollars[1]),
           let limit = parseFormattedNumber(freeDollars[2]),
           limit > 0 {
            windows.append(QuotaWindow(
                id: "free",
                label: "Amp Free",
                usedPercent: clampPercent(((limit - left) / limit) * 100.0),
                resetsAt: nil,
                periodSeconds: 86_400,
                detailText: "\(BalanceFormatter.format(left, currency: "USD")) / \(BalanceFormatter.format(limit, currency: "USD")) left"
            ))
            if planName == nil { planName = "Free" }
        } else if let freePct = firstRegexMatch(#"Amp Free: ([0-9.]+)% remaining"#, in: rawText),
                  let leftPct = Double(freePct[1]) {
            windows.append(QuotaWindow(
                id: "free",
                label: "Amp Free",
                usedPercent: clampPercent(100.0 - leftPct),
                resetsAt: nil,
                periodSeconds: 86_400
            ))
            if planName == nil { planName = "Free" }
        }

        if let credits = firstRegexMatch(#"Individual credits: \$([0-9.,]+) remaining"#, in: rawText),
           let left = parseFormattedNumber(credits[1]) {
            extraSpendText = "Individual credits: \(BalanceFormatter.format(left, currency: "USD")) left"
        }

        guard !windows.isEmpty || extraSpendText != nil else {
            return parseError(account: account, message: "Could not parse Amp usage summary.", httpStatus: httpStatusCode, pretty: pretty, now: now, planName: planName)
        }

        return okSnapshot(
            account: account,
            windows: windows,
            planName: planName,
            extraSpendText: extraSpendText,
            matchedPath: "result.displayText",
            httpStatus: httpStatusCode,
            pretty: pretty,
            now: now
        )
    }

    public static func extractAmpEmail(from data: Data) -> String? {
        guard let text = extractAmpDisplayText(from: data),
              let match = firstRegexMatch(#"Signed in as ([^\s(]+)"#, in: text) else {
            return nil
        }
        return match[1]
    }

    private static func extractAmpDisplayText(from data: Data) -> String? {
        guard let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let result = body["result"] as? [String: Any],
              let text = result["displayText"] as? String else {
            return nil
        }
        return text.replacingOccurrences(of: "**", with: "")
    }

    private static func parseAmpBillingPeriod(in text: String) -> (start: Date, end: Date)? {
        guard let match = firstRegexMatch(#"period (\d{4}-\d{2}-\d{2}) to (\d{4}-\d{2}-\d{2})"#, in: text),
              let start = parseFlexibleDate(match[1]),
              let end = parseFlexibleDate(match[2]),
              end > start else {
            return nil
        }
        return (start, end)
    }

    // MARK: - Devin

    /// Parses `POST .../SeatManagementService/GetUserStatus`.
    public static func parseDevinUsage(
        data: Data,
        httpStatusCode: Int = 200,
        account: TrackedAccount,
        now: Date = Date()
    ) -> BalanceSnapshot {
        let pretty = JSONPathExtractor.prettyPrint(data: data)
        guard let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let userStatus = body["userStatus"] as? [String: Any] else {
            return parseError(account: account, message: "Devin user status response was not valid JSON.", httpStatus: httpStatusCode, pretty: pretty, now: now)
        }

        let planStatus = (userStatus["planStatus"] as? [String: Any]) ?? [:]
        let planInfo = (planStatus["planInfo"] as? [String: Any]) ?? [:]
        let planName = (planInfo["planName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hideDaily = parseBool(planInfo["hideDailyQuota"]) == true

        func extractQuota(remainingKey: String, resetKey: String) -> (remaining: Double, resetsAt: Date?)? {
            let resetAt = parseFlexibleDate(planStatus[resetKey])
            if let value = planStatus[remainingKey] {
                guard let rem = parseNumber(value) else { return nil }
                return (clampPercent(rem), resetAt)
            }
            return resetAt.map { (0.0, $0) }
        }

        let daily = extractQuota(remainingKey: "dailyQuotaRemainingPercent", resetKey: "dailyQuotaResetAtUnix")
        let weekly = extractQuota(remainingKey: "weeklyQuotaRemainingPercent", resetKey: "weeklyQuotaResetAtUnix")

        var windows: [QuotaWindow] = []
        if hideDaily {
            if let shown = weekly ?? daily.map({ (remaining: $0.remaining, resetsAt: nil) }) {
                windows.append(QuotaWindow(
                    id: "weekly",
                    label: "Weekly",
                    usedPercent: clampPercent(100.0 - shown.remaining),
                    resetsAt: shown.resetsAt,
                    periodSeconds: 604_800
                ))
            }
        } else {
            if let daily {
                windows.append(QuotaWindow(
                    id: "daily",
                    label: "Daily",
                    usedPercent: clampPercent(100.0 - daily.remaining),
                    resetsAt: daily.resetsAt,
                    periodSeconds: 86_400
                ))
            }
            if let weekly {
                windows.append(QuotaWindow(
                    id: "weekly",
                    label: "Weekly",
                    usedPercent: clampPercent(100.0 - weekly.remaining),
                    resetsAt: weekly.resetsAt,
                    periodSeconds: 604_800
                ))
            }
        }

        var extraSpendText: String?
        if let micros = parseNumber(planStatus["overageBalanceMicros"]), micros > 0 {
            extraSpendText = "Extra balance: \(BalanceFormatter.format(micros / 1_000_000.0, currency: "USD"))"
        }

        guard !windows.isEmpty || extraSpendText != nil else {
            return parseError(account: account, message: "Devin reports no quota for this account.", httpStatus: httpStatusCode, pretty: pretty, now: now, planName: planName)
        }

        return okSnapshot(
            account: account,
            windows: windows,
            planName: planName,
            extraSpendText: extraSpendText,
            matchedPath: "userStatus.planStatus.weeklyQuotaRemainingPercent",
            httpStatus: httpStatusCode,
            pretty: pretty,
            now: now
        )
    }

    // MARK: - Kiro (AWS CodeWhisperer)

    /// Parses `AmazonCodeWhispererService.GetUsageLimits`.
    public static func parseKiroUsage(
        data: Data,
        httpStatusCode: Int = 200,
        account: TrackedAccount,
        now: Date = Date()
    ) -> BalanceSnapshot {
        let pretty = JSONPathExtractor.prettyPrint(data: data)
        guard let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let list = body["usageBreakdownList"] as? [[String: Any]],
              let credit = list.first(where: { ($0["resourceType"] as? String) == "CREDIT" }) else {
            return parseError(account: account, message: "Kiro response did not include a CREDIT breakdown.", httpStatus: httpStatusCode, pretty: pretty, now: now)
        }

        guard let planLimit = parseNumber(credit["usageLimitWithPrecision"]), planLimit >= 0,
              let totalUsed = parseNumber(credit["currentUsageWithPrecision"]), totalUsed >= 0 else {
            return parseError(account: account, message: "Kiro response was missing credit limit or usage.", httpStatus: httpStatusCode, pretty: pretty, now: now)
        }

        let overageUsed = max(0, parseNumber(credit["currentOveragesWithPrecision"]) ?? 0)
        let planUsed = max(0, totalUsed - overageUsed)
        let resetsAt = parseFlexibleDate(credit["nextDateReset"] ?? body["nextDateReset"])

        var windows: [QuotaWindow] = []
        if planLimit > 0 {
            let remaining = max(0, planLimit - planUsed)
            let usedPct = clampPercent((planUsed / planLimit) * 100.0)
            windows.append(QuotaWindow(
                id: "monthly",
                label: "Monthly",
                usedPercent: usedPct,
                resetsAt: resetsAt,
                periodSeconds: 2_592_000,
                detailText: "\(formatCompactCount(remaining)) / \(formatCompactCount(planLimit)) credits left"
            ))
        }

        if let bonuses = credit["bonuses"] as? [[String: Any]] {
            for (idx, bonus) in bonuses.enumerated() {
                guard let used = parseNumber(bonus["currentUsageWithPrecision"] ?? bonus["currentUsage"]),
                      let limit = parseNumber(bonus["usageLimitWithPrecision"] ?? bonus["usageLimit"]),
                      limit > 0 else { continue }
                let label = (bonus["displayName"] as? String)
                    ?? (bonus["description"] as? String)
                    ?? "Bonus"
                let remaining = max(0, limit - used)
                windows.append(QuotaWindow(
                    id: "bonus-\(idx)",
                    label: label,
                    usedPercent: clampPercent((used / limit) * 100.0),
                    resetsAt: parseFlexibleDate(bonus["expiresAt"]),
                    periodSeconds: nil,
                    detailText: "\(formatCompactCount(remaining)) / \(formatCompactCount(limit)) left"
                ))
            }
        }

        var extraSpendText: String?
        if let charges = parseNumber(credit["overageCharges"]), charges > 0 {
            let currency = (credit["currency"] as? String) ?? "USD"
            extraSpendText = "Overage \(BalanceFormatter.format(charges, currency: currency))"
        } else if overageUsed > 0 {
            extraSpendText = "Overage \(formatCompactCount(overageUsed)) credits"
        }

        let planName = (body["subscriptionInfo"] as? [String: Any])?["subscriptionTitle"] as? String

        guard !windows.isEmpty else {
            return parseError(account: account, message: "Kiro reported zero plan credits.", httpStatus: httpStatusCode, pretty: pretty, now: now, planName: planName)
        }

        return okSnapshot(
            account: account,
            windows: windows,
            planName: planName,
            extraSpendText: extraSpendText,
            matchedPath: "usageBreakdownList[CREDIT].currentUsageWithPrecision",
            httpStatus: httpStatusCode,
            pretty: pretty,
            now: now
        )
    }

    // MARK: - Z.AI (GLM Coding Plan)

    /// Parses `GET https://api.z.ai/api/monitor/usage/quota/limit`.
    public static func parseZAIUsage(
        data: Data,
        planName: String? = nil,
        httpStatusCode: Int = 200,
        account: TrackedAccount,
        now: Date = Date()
    ) -> BalanceSnapshot {
        let pretty = JSONPathExtractor.prettyPrint(data: data)
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return parseError(account: account, message: "Z.AI quota response was not valid JSON.", httpStatus: httpStatusCode, pretty: pretty, now: now, planName: planName)
        }

        if parseBool(root["success"]) == false {
            let msg = (root["msg"] as? String) ?? "Z.AI rejected the quota request."
            let code = parseInt(root["code"])
            let isAuthFailure = code == 401
                || (code.map { (1001...1004).contains($0) } ?? false)
                || msg.localizedCaseInsensitiveContains("auth")
                || msg.localizedCaseInsensitiveContains("token")
            if isAuthFailure {
                return BalanceSnapshot(
                    accountID: account.id,
                    status: .authError,
                    errorMessage: "Z.AI API key rejected (\(code.map(String.init) ?? "auth error")): \(msg)",
                    httpStatusCode: code == 401 ? 401 : httpStatusCode,
                    rawResponsePreview: pretty,
                    fetchedAt: now,
                    planName: planName
                )
            }
            return parseError(account: account, message: msg, httpStatus: httpStatusCode, pretty: pretty, now: now, planName: planName)
        }

        let container = (root["data"] as? [String: Any]) ?? root
        guard let limits = container["limits"] as? [[String: Any]] else {
            return parseError(account: account, message: "Z.AI response was missing quota limits.", httpStatus: httpStatusCode, pretty: pretty, now: now, planName: planName)
        }

        var windows: [QuotaWindow] = []
        for entry in limits {
            let type = (entry["type"] as? String) ?? (entry["name"] as? String) ?? ""
            if type == "TOKENS_LIMIT" || type == "CREDIT_LIMIT" {
                guard let unit = parseInt(entry["unit"]),
                      let number = parseNumber(entry["number"]), number > 0,
                      let pct = parseNumber(entry["percentage"]) else { continue }
                let unitSeconds: Double
                switch unit {
                case 3: unitSeconds = 3600
                case 4: unitSeconds = 86_400
                case 6: unitSeconds = 604_800
                case 5: unitSeconds = 2_592_000
                default: continue
                }
                let durationSec = max(1, Int((unitSeconds * number).rounded()))
                let label: String
                if durationSec < 86_400 {
                    label = "Session"
                } else if durationSec < 604_800 {
                    label = "Daily"
                } else if durationSec < 2_592_000 {
                    label = "Weekly"
                } else {
                    label = "Monthly"
                }
                let resetsAt = parseFlexibleDate(entry["nextResetTime"])
                windows.append(QuotaWindow(
                    id: "\(label.lowercased())-\(durationSec)",
                    label: label,
                    usedPercent: clampPercent(pct),
                    resetsAt: resetsAt,
                    periodSeconds: durationSec
                ))
            } else if type == "TIME_LIMIT",
                      let used = parseNumber(entry["currentValue"]),
                      let limit = parseNumber(entry["usage"]),
                      limit > 0 {
                let remaining = max(0, limit - used)
                windows.append(QuotaWindow(
                    id: "web-searches",
                    label: "Web searches",
                    usedPercent: clampPercent((used / limit) * 100.0),
                    resetsAt: parseFlexibleDate(entry["nextResetTime"]),
                    periodSeconds: 2_592_000,
                    detailText: "\(Int(remaining.rounded())) / \(Int(limit.rounded())) left"
                ))
            }
        }

        guard !windows.isEmpty else {
            return parseError(account: account, message: "No active GLM Coding Plan limits found on this Z.AI account.", httpStatus: httpStatusCode, pretty: pretty, now: now, planName: planName)
        }

        return okSnapshot(
            account: account,
            windows: windows,
            planName: planName,
            extraSpendText: nil,
            matchedPath: "data.limits[].percentage",
            httpStatus: httpStatusCode,
            pretty: pretty,
            now: now
        )
    }

    public static func parseZAIPlan(from data: Data) -> String? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let list = root["data"] as? [[String: Any]],
              let first = list.first,
              let name = (first["productName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else {
            return nil
        }
        return name
    }

    // MARK: - MiniMax Coding Plan

    /// Parses `GET https://api.minimax.io/v1/token_plan/remains` or `/v1/api/openplatform/coding_plan/remains`.
    public static func parseMiniMaxUsage(
        data: Data,
        httpStatusCode: Int = 200,
        account: TrackedAccount,
        now: Date = Date()
    ) -> BalanceSnapshot {
        let pretty = JSONPathExtractor.prettyPrint(data: data)
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return parseError(account: account, message: "MiniMax usage response was not valid JSON.", httpStatus: httpStatusCode, pretty: pretty, now: now)
        }

        if let baseResp = root["base_resp"] as? [String: Any],
           let code = parseInt(baseResp["status_code"]), code != 0 {
            let msg = (baseResp["status_msg"] as? String) ?? "MiniMax error \(code)"
            if code == 1004 || code == 2049 || msg.localizedCaseInsensitiveContains("invalid") || msg.localizedCaseInsensitiveContains("token") {
                return BalanceSnapshot(
                    accountID: account.id,
                    status: .authError,
                    errorMessage: "MiniMax API key rejected: \(msg)",
                    httpStatusCode: httpStatusCode,
                    rawResponsePreview: pretty,
                    fetchedAt: now
                )
            }
            return parseError(account: account, message: msg, httpStatus: httpStatusCode, pretty: pretty, now: now)
        }

        let remainsList = (root["model_remains"] as? [[String: Any]])
            ?? ((root["data"] as? [String: Any])?["model_remains"] as? [[String: Any]])
            ?? []
        guard !remainsList.isEmpty else {
            return parseError(account: account, message: "MiniMax response did not contain any model_remains quota entries.", httpStatus: httpStatusCode, pretty: pretty, now: now)
        }

        // Prefer the primary MiniMax text/coding model, or the entry with the lowest remaining quota.
        func intervalUsedPercent(_ entry: [String: Any]) -> Double? {
            if let remPct = parseNumber(entry["current_interval_remaining_percent"]) {
                return clampPercent(100.0 - remPct)
            }
            if let usedPct = parseNumber(entry["current_interval_used_percent"]) {
                return clampPercent(usedPct)
            }
            if let total = parseNumber(entry["current_interval_total_count"]), total > 0,
               let remaining = parseNumber(entry["current_interval_usage_count"]) {
                // Note: MiniMax's `current_*_usage_count` reports REMAINING quota count.
                let used = max(0, total - remaining)
                return clampPercent((used / total) * 100.0)
            }
            return nil
        }

        func weeklyUsedPercent(_ entry: [String: Any]) -> Double? {
            if let remPct = parseNumber(entry["current_weekly_remaining_percent"]) {
                return clampPercent(100.0 - remPct)
            }
            if let usedPct = parseNumber(entry["current_weekly_used_percent"]) {
                return clampPercent(usedPct)
            }
            if let total = parseNumber(entry["current_weekly_total_count"]), total > 0,
               let remaining = parseNumber(entry["current_weekly_usage_count"]) {
                let used = max(0, total - remaining)
                return clampPercent((used / total) * 100.0)
            }
            return nil
        }

        let chosen = remainsList.max { (intervalUsedPercent($0) ?? -1) < (intervalUsedPercent($1) ?? -1) } ?? remainsList[0]
        var windows: [QuotaWindow] = []

        if let usedPct = intervalUsedPercent(chosen) {
            let endDate = parseFlexibleDate(chosen["end_time"])
                ?? parseNumber(chosen["remains_time"]).flatMap { ms in
                    ms > 0 ? now.addingTimeInterval(ms / 1000.0) : nil
                }
            var detail: String?
            if let total = parseNumber(chosen["current_interval_total_count"]), total > 0,
               let rem = parseNumber(chosen["current_interval_usage_count"]) {
                detail = "\(Int(rem.rounded())) / \(Int(total.rounded())) left"
            }
            windows.append(QuotaWindow(
                id: "session",
                label: "Session",
                usedPercent: usedPct,
                resetsAt: endDate,
                periodSeconds: 18_000,
                detailText: detail
            ))
        }

        if let weekUsed = weeklyUsedPercent(chosen) {
            let endDate = parseFlexibleDate(chosen["weekly_end_time"])
                ?? parseNumber(chosen["weekly_remains_time"]).flatMap { ms in
                    ms > 0 ? now.addingTimeInterval(ms / 1000.0) : nil
                }
            var detail: String?
            if let total = parseNumber(chosen["current_weekly_total_count"]), total > 0,
               let rem = parseNumber(chosen["current_weekly_usage_count"]) {
                detail = "\(Int(rem.rounded())) / \(Int(total.rounded())) left"
            }
            windows.append(QuotaWindow(
                id: "weekly",
                label: "Weekly",
                usedPercent: weekUsed,
                resetsAt: endDate,
                periodSeconds: 604_800,
                detailText: detail
            ))
        }

        guard !windows.isEmpty else {
            return parseError(account: account, message: "Could not read interval or weekly quota from MiniMax.", httpStatus: httpStatusCode, pretty: pretty, now: now)
        }

        let planName = (root["current_subscribe_title"] as? String)
            ?? ((root["data"] as? [String: Any])?["current_subscribe_title"] as? String)
            ?? "Coding Plan"

        return okSnapshot(
            account: account,
            windows: windows,
            planName: planName,
            extraSpendText: nil,
            matchedPath: "model_remains[0].current_interval_usage_count",
            httpStatus: httpStatusCode,
            pretty: pretty,
            now: now
        )
    }

    // MARK: - Kimi Code

    /// Parses `GET https://api.kimi.ai/coding/v1/usages` or `https://api.kimi.com/coding/v1/usages`.
    public static func parseKimiCodeUsage(
        data: Data,
        httpStatusCode: Int = 200,
        account: TrackedAccount,
        now: Date = Date()
    ) -> BalanceSnapshot {
        let pretty = JSONPathExtractor.prettyPrint(data: data)
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return parseError(account: account, message: "Kimi Code usage response was not valid JSON.", httpStatus: httpStatusCode, pretty: pretty, now: now)
        }

        var planName: String?
        if let user = root["user"] as? [String: Any],
           let membership = user["membership"] as? [String: Any],
           let level = membership["level"] as? String,
           !level.isEmpty, level != "LEVEL_UNSPECIFIED" {
            switch level {
            case "LEVEL_FREE": planName = "Adagio"
            case "LEVEL_TRIAL": planName = "Andante"
            case "LEVEL_BASIC": planName = "Moderato"
            case "LEVEL_INTERMEDIATE": planName = "Allegretto"
            case "LEVEL_ADVANCED": planName = "Allegro"
            default: planName = titleCase(level.replacingOccurrences(of: "LEVEL_", with: ""))
            }
        }

        var windows: [QuotaWindow] = []

        // Ratio pools (`usages.limit_5h`, `limit_7d`, `limit_month_total`)
        if let pools = root["usages"] as? [String: Any] {
            let poolSpecs: [(key: String, id: String, label: String, period: Int)] = [
                ("limit_5h", "session", "Session", 18_000),
                ("limit_7d", "weekly", "Weekly", 604_800),
                ("limit_month_total", "monthly", "Monthly", 2_592_000)
            ]
            for spec in poolSpecs {
                if let pool = pools[spec.key] as? [String: Any],
                   let usedRatio = parseNumber(pool["used_ratio"]), usedRatio >= 0 {
                    let pct = usedRatio <= 1.0 ? usedRatio * 100.0 : usedRatio
                    windows.append(QuotaWindow(
                        id: spec.id,
                        label: spec.label,
                        usedPercent: clampPercent(pct),
                        resetsAt: parseFlexibleDate(pool["reset_time"]),
                        periodSeconds: spec.period
                    ))
                }
            }
        }

        // Legacy count-based fields (`limits[0].detail` for 5h rate limit, `usage` for weekly)
        if !windows.contains(where: { $0.id == "session" }),
           let limits = root["limits"] as? [[String: Any]],
           let firstLimit = limits.first,
           let detail = firstLimit["detail"] as? [String: Any],
           let win = parseKimiCountWindow(id: "session", label: "Session", detail: detail, periodSeconds: 18_000) {
            windows.insert(win, at: 0)
        }

        if !windows.contains(where: { $0.id == "weekly" }),
           let usageDetail = root["usage"] as? [String: Any],
           let win = parseKimiCountWindow(id: "weekly", label: "Weekly", detail: usageDetail, periodSeconds: 604_800) {
            windows.append(win)
        }

        guard !windows.isEmpty else {
            return parseError(account: account, message: "Kimi Code returned no active quota windows.", httpStatus: httpStatusCode, pretty: pretty, now: now, planName: planName)
        }

        return okSnapshot(
            account: account,
            windows: windows,
            planName: planName,
            extraSpendText: nil,
            matchedPath: "usages.limit_5h.used_ratio",
            httpStatus: httpStatusCode,
            pretty: pretty,
            now: now
        )
    }

    private static func parseKimiCountWindow(
        id: String,
        label: String,
        detail: [String: Any],
        periodSeconds: Int
    ) -> QuotaWindow? {
        guard let limit = parseNumber(detail["limit"]), limit > 0 else { return nil }
        let used: Double
        if let u = parseNumber(detail["used"]), u >= 0 {
            used = u
        } else if let rem = parseNumber(detail["remaining"]), rem >= 0 {
            used = max(0, limit - rem)
        } else {
            return nil
        }
        let remaining = max(0, limit - used)
        return QuotaWindow(
            id: id,
            label: label,
            usedPercent: clampPercent((used / limit) * 100.0),
            resetsAt: parseFlexibleDate(detail["resetTime"] ?? detail["reset_time"]),
            periodSeconds: periodSeconds,
            detailText: "\(Int(remaining.rounded())) / \(Int(limit.rounded())) left"
        )
    }

    // MARK: - Ollama Cloud

    /// Parses `GET https://ollama.com/api/balance`.
    public static func parseOllamaUsage(
        data: Data,
        planName: String? = nil,
        httpStatusCode: Int = 200,
        account: TrackedAccount,
        now: Date = Date()
    ) -> BalanceSnapshot {
        let pretty = JSONPathExtractor.prettyPrint(data: data)
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let included = root["included"] as? [String: Any] else {
            return parseError(account: account, message: "Ollama Cloud balance response was not valid JSON.", httpStatus: httpStatusCode, pretty: pretty, now: now, planName: planName)
        }

        var windows: [QuotaWindow] = []

        if let session = included["session"] as? [String: Any],
           let rem = parseNumber(session["remaining_percent"]) {
            windows.append(QuotaWindow(
                id: "session",
                label: "Session",
                usedPercent: clampPercent(100.0 - rem),
                resetsAt: parseFlexibleDate(session["resets_at"]),
                periodSeconds: 18_000
            ))
        }

        if let weekly = included["weekly"] as? [String: Any],
           let rem = parseNumber(weekly["remaining_percent"]) {
            windows.append(QuotaWindow(
                id: "weekly",
                label: "Weekly",
                usedPercent: clampPercent(100.0 - rem),
                resetsAt: parseFlexibleDate(weekly["resets_at"]),
                periodSeconds: 604_800
            ))
        }

        if let allowance = parseNumber(included["allowance_usd"]), allowance > 0,
           let balance = parseNumber(included["balance_usd"]) {
            let period = included["period"] as? [String: Any]
            let from = parseFlexibleDate(period?["from"])
            let until = parseFlexibleDate(period?["until"])
            var periodSec = 2_592_000
            if let from, let until, until > from {
                periodSec = max(1, Int(until.timeIntervalSince(from).rounded()))
            }
            let used = min(allowance, max(0, allowance - balance))
            windows.append(QuotaWindow(
                id: "monthly",
                label: "Monthly",
                usedPercent: clampPercent((used / allowance) * 100.0),
                resetsAt: until,
                periodSeconds: periodSec,
                detailText: "\(BalanceFormatter.format(max(0, balance), currency: "USD")) / \(BalanceFormatter.format(allowance, currency: "USD")) left"
            ))
        }

        var extraSpendText: String?
        if let purchased = root["purchased"] as? [String: Any],
           let balance = parseNumber(purchased["balance_usd"]), balance > 0 {
            extraSpendText = "Purchased credits: \(BalanceFormatter.format(balance, currency: "USD"))"
        }

        guard !windows.isEmpty || extraSpendText != nil else {
            return parseError(account: account, message: "Ollama Cloud returned no quota meters.", httpStatus: httpStatusCode, pretty: pretty, now: now, planName: planName)
        }

        return okSnapshot(
            account: account,
            windows: windows,
            planName: planName,
            extraSpendText: extraSpendText,
            matchedPath: "included.session.remaining_percent",
            httpStatus: httpStatusCode,
            pretty: pretty,
            now: now
        )
    }

    public static func parseOllamaPlan(from data: Data) -> String? {
        guard let body = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let raw = ((body["Plan"] as? String) ?? (body["plan"] as? String))?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return nil
        }
        return titleCase(raw)
    }

    // MARK: - Shared Helpers

    private static func okSnapshot(
        account: TrackedAccount,
        windows: [QuotaWindow],
        planName: String?,
        extraSpendText: String?,
        matchedPath: String,
        httpStatus: Int?,
        pretty: String,
        now: Date
    ) -> BalanceSnapshot {
        let visibleWindows = account.visibleQuotaWindows(from: windows)
        let status = computeSubscriptionStatus(windows: visibleWindows, lowThresholdPercent: account.lowBalanceThreshold)
        return BalanceSnapshot(
            accountID: account.id,
            status: status,
            httpStatusCode: httpStatus,
            matchedRemainingPath: matchedPath,
            rawResponsePreview: pretty,
            fetchedAt: now,
            planName: planName,
            quotaWindows: windows,
            extraSpendText: extraSpendText
        )
    }

    private static func parseError(
        account: TrackedAccount,
        message: String,
        httpStatus: Int?,
        pretty: String,
        now: Date,
        planName: String? = nil
    ) -> BalanceSnapshot {
        BalanceSnapshot(
            accountID: account.id,
            status: .parseError,
            errorMessage: message,
            httpStatusCode: httpStatus,
            rawResponsePreview: pretty,
            fetchedAt: now,
            planName: planName
        )
    }

    public static func computeSubscriptionStatus(
        windows: [QuotaWindow],
        lowThresholdPercent: Double?
    ) -> SnapshotStatus {
        guard let lowestRemaining = windows.map(\.remainingPercent).min() else {
            return .ok
        }
        if lowestRemaining <= 0.1 {
            return .depleted
        }
        if let threshold = lowThresholdPercent, lowestRemaining <= threshold {
            return .lowBalance
        }
        return .ok
    }

    private static func copilotWindow(
        id: String,
        label: String,
        raw: [String: Any],
        resetsAt: Date?
    ) -> QuotaWindow? {
        let entitlement = parseNumber(raw["entitlement"])
        let remaining = parseNumber(raw["remaining"])
        if parseBool(raw["unlimited"]) == true || entitlement == -1 || remaining == -1 {
            return nil
        }
        if entitlement == 0 { return nil }

        let usedPercent: Double
        if let pctRem = parseNumber(raw["percent_remaining"]) {
            usedPercent = clampPercent(100.0 - pctRem)
        } else if let entitlement, entitlement > 0, let remaining {
            usedPercent = clampPercent(100.0 - (remaining / entitlement) * 100.0)
        } else {
            return nil
        }

        var detail: String?
        if let remaining, let entitlement, entitlement > 0 {
            detail = "\(Int(remaining.rounded())) / \(Int(entitlement.rounded())) left"
        }

        return QuotaWindow(
            id: id,
            label: label,
            usedPercent: usedPercent,
            resetsAt: resetsAt,
            periodSeconds: 2_592_000,
            detailText: detail
        )
    }

    private static func formatChatGPTPlan(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        switch trimmed.lowercased() {
        case "plus": return "Plus"
        case "pro": return "Pro"
        case "prolite": return "Pro 100"
        case "promax": return "Pro 500"
        case "team": return "Team"
        case "enterprise": return "Enterprise"
        case "edu": return "Edu"
        case "free": return "Free"
        case "go": return "Go"
        case "self_serve_business_prolite": return "Business"
        default: return titleCase(trimmed)
        }
    }

    private static func formatCompactCount(_ value: Double) -> String {
        if abs(value - value.rounded()) < 0.05 {
            return String(Int(value.rounded()))
        }
        return String(format: "%.1f", value)
    }

    private static func titleCase(_ raw: String) -> String {
        raw.replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .split(separator: " ")
            .map { part in
                let lower = part.lowercased()
                return lower.prefix(1).uppercased() + lower.dropFirst()
            }
            .joined(separator: " ")
    }

    private static func clampPercent(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 100)
    }

    private static func parseUnixOrRelativeReset(_ window: [String: Any], now: Date) -> Date? {
        if let resetAt = parseNumber(window["reset_at"]) {
            let secs = abs(resetAt) > 1e11 ? resetAt / 1000.0 : resetAt
            return Date(timeIntervalSince1970: secs)
        }
        if let after = parseNumber(window["reset_after_seconds"]), after >= 0 {
            return now.addingTimeInterval(after)
        }
        return nil
    }

    public static func parseFlexibleDate(_ value: Any?) -> Date? {
        if let num = parseNumber(value), num.isFinite, num > 0 {
            let secs = abs(num) > 1e11 ? num / 1000.0 : num
            return Date(timeIntervalSince1970: secs)
        }
        guard let str = value as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let isoFrac = ISO8601DateFormatter()
        isoFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = isoFrac.date(from: trimmed) { return d }

        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]
        if let d = iso.date(from: trimmed) { return d }

        let dayOnly = DateFormatter()
        dayOnly.calendar = Calendar(identifier: .gregorian)
        dayOnly.locale = Locale(identifier: "en_US_POSIX")
        dayOnly.timeZone = TimeZone(secondsFromGMT: 0)
        dayOnly.dateFormat = "yyyy-MM-dd"
        return dayOnly.date(from: trimmed)
    }

    public static func parseNumber(_ value: Any?) -> Double? {
        if value == nil || value is NSNull { return nil }
        if let n = value as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            let d = n.doubleValue
            return d.isFinite ? d : nil
        }
        if value is Bool { return nil }
        if let s = value as? String {
            let cleaned = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty, let d = Double(cleaned), d.isFinite else { return nil }
            return d
        }
        return nil
    }

    private static func parseFormattedNumber(_ raw: String) -> Double? {
        Double(raw.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespacesAndNewlines))
    }

    private static func parseInt(_ value: Any?) -> Int? {
        guard let n = parseNumber(value) else { return nil }
        return Int(n.rounded())
    }

    private static func parseBool(_ value: Any?) -> Bool? {
        if let n = value as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() {
                return n.boolValue
            }
            return nil
        }
        if let b = value as? Bool { return b }
        if let s = value as? String {
            switch s.lowercased() {
            case "true", "1": return true
            case "false", "0": return false
            default: return nil
            }
        }
        return nil
    }

    private static func firstRegexMatch(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        guard let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else {
            return nil
        }
        return (0..<match.numberOfRanges).map { idx in
            let range = match.range(at: idx)
            return range.location == NSNotFound ? "" : ns.substring(with: range)
        }
    }
}
