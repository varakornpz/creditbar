import Foundation

/// Pure, stateless parsers turning raw provider HTTP responses into normalized `BalanceSnapshot`s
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
            return BalanceSnapshot(
                accountID: account.id,
                status: .parseError,
                errorMessage: "ChatGPT usage response was not valid JSON.",
                httpStatusCode: httpStatusCode,
                rawResponsePreview: pretty,
                fetchedAt: now
            )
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

        let sessionTarget = 18_000 // 5 hours
        let weekTarget = 604_800   // 7 days

        // Prefer matching by explicit limit_window_seconds, falling back to slot order.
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

        // Handle accounts that only return additional_rate_limits or credits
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
            return BalanceSnapshot(
                accountID: account.id,
                status: .parseError,
                errorMessage: "Connected to ChatGPT, but no active quota windows were returned for this plan.",
                httpStatusCode: httpStatusCode,
                rawResponsePreview: pretty,
                fetchedAt: now,
                planName: planName
            )
        }

        let status = computeSubscriptionStatus(windows: windows, lowThresholdPercent: account.lowBalanceThreshold)
        return BalanceSnapshot(
            accountID: account.id,
            status: status,
            httpStatusCode: httpStatusCode,
            matchedRemainingPath: "rate_limit.primary_window.used_percent",
            rawResponsePreview: pretty,
            fetchedAt: now,
            planName: planName,
            quotaWindows: windows,
            extraSpendText: extraSpendText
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
            return BalanceSnapshot(
                accountID: account.id,
                status: .parseError,
                errorMessage: "Claude usage response was not valid JSON.",
                httpStatusCode: httpStatusCode,
                rawResponsePreview: pretty,
                fetchedAt: now,
                planName: planName
            )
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
            return BalanceSnapshot(
                accountID: account.id,
                status: .parseError,
                errorMessage: "Connected to Claude, but no usage windows were returned.",
                httpStatusCode: httpStatusCode,
                rawResponsePreview: pretty,
                fetchedAt: now,
                planName: planName
            )
        }

        let status = computeSubscriptionStatus(windows: windows, lowThresholdPercent: account.lowBalanceThreshold)
        return BalanceSnapshot(
            accountID: account.id,
            status: status,
            httpStatusCode: httpStatusCode,
            matchedRemainingPath: "five_hour.utilization",
            rawResponsePreview: pretty,
            fetchedAt: now,
            planName: planName,
            quotaWindows: windows,
            extraSpendText: extraSpendText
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
            return BalanceSnapshot(
                accountID: account.id,
                status: .parseError,
                errorMessage: "Cursor usage response was not valid JSON.",
                httpStatusCode: httpStatusCode,
                rawResponsePreview: pretty,
                fetchedAt: now
            )
        }

        var windows: [QuotaWindow] = []
        var extraSpendText: String?

        let resetsAt = parseFlexibleDate(body["billingCycleEnd"])
        let planName = (body["membershipType"] as? String).map(titleCase)
            ?? (body["planName"] as? String).map(titleCase)

        // Format A: /api/usage-summary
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

        // Format B: Connect RPC GetCurrentPeriodUsage (`planUsage`)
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
                let spent = parseNumber(planUsage["totalSpend"])
                    ?? max(0, limit - (parseNumber(planUsage["remaining"]) ?? limit))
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

        guard !windows.isEmpty else {
            return BalanceSnapshot(
                accountID: account.id,
                status: .parseError,
                errorMessage: "Connected to Cursor, but no active plan usage meter was found.",
                httpStatusCode: httpStatusCode,
                rawResponsePreview: pretty,
                fetchedAt: now,
                planName: planName
            )
        }

        let status = computeSubscriptionStatus(windows: windows, lowThresholdPercent: account.lowBalanceThreshold)
        return BalanceSnapshot(
            accountID: account.id,
            status: status,
            httpStatusCode: httpStatusCode,
            matchedRemainingPath: "individualUsage.plan.totalPercentUsed",
            rawResponsePreview: pretty,
            fetchedAt: now,
            planName: planName,
            quotaWindows: windows,
            extraSpendText: extraSpendText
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
            return BalanceSnapshot(
                accountID: account.id,
                status: .parseError,
                errorMessage: "GitHub Copilot response was not valid JSON.",
                httpStatusCode: httpStatusCode,
                rawResponsePreview: pretty,
                fetchedAt: now
            )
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
            return BalanceSnapshot(
                accountID: account.id,
                status: .parseError,
                errorMessage: "Copilot quota data is unavailable for this GitHub account.",
                httpStatusCode: httpStatusCode,
                rawResponsePreview: pretty,
                fetchedAt: now,
                planName: planName
            )
        }

        let status = computeSubscriptionStatus(windows: windows, lowThresholdPercent: account.lowBalanceThreshold)
        return BalanceSnapshot(
            accountID: account.id,
            status: status,
            httpStatusCode: httpStatusCode,
            matchedRemainingPath: "quota_snapshots.premium_interactions.percent_remaining",
            rawResponsePreview: pretty,
            fetchedAt: now,
            planName: planName,
            quotaWindows: windows,
            extraSpendText: extraSpendText
        )
    }

    // MARK: - Helpers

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
        let threshold = lowThresholdPercent ?? 15.0
        if lowestRemaining <= threshold {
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
        if let num = parseNumber(value), num.isFinite {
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
        if let b = value as? Bool { _ = b; return nil }
        if let n = value as? NSNumber {
            // Avoid treating NSNumber wrapping Bool as a numeric double
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            let d = n.doubleValue
            return d.isFinite ? d : nil
        }
        if let s = value as? String {
            let cleaned = s.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty, let d = Double(cleaned), d.isFinite else { return nil }
            return d
        }
        return nil
    }

    private static func parseInt(_ value: Any?) -> Int? {
        guard let n = parseNumber(value) else { return nil }
        return Int(n.rounded())
    }

    private static func parseBool(_ value: Any?) -> Bool? {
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
}
