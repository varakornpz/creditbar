import Foundation

public enum BalanceFormatter {
    public static func currencySymbol(for code: String) -> String {
        switch code.uppercased() {
        case "USD": return "$"
        case "CNY", "RMB", "JPY": return "¥"
        case "EUR": return "€"
        case "GBP": return "£"
        case "THB": return "฿"
        default: return "\(code.uppercased()) "
        }
    }

    public static func format(_ amount: Double?, currency: String, compact: Bool = false) -> String {
        guard let amount else { return "—" }
        let symbol = currencySymbol(for: currency)
        let absAmount = abs(amount)
        let sign = amount < 0 ? "-" : ""

        if compact {
            if absAmount >= 1000 {
                return String(format: "%@%@%.1fk", sign, symbol, absAmount / 1000.0)
            }
            if absAmount >= 100 {
                return String(format: "%@%@%.0f", sign, symbol, absAmount)
            }
            return String(format: "%@%@%.2f", sign, symbol, absAmount)
        }

        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = absAmount < 1 && absAmount > 0 ? 4 : 2
        let formatted = formatter.string(from: NSNumber(value: absAmount)) ?? String(format: "%.2f", absAmount)
        return "\(sign)\(symbol)\(formatted)"
    }

    public static func formatPercent(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "—" }
        let clamped = min(max(value, 0), 100)
        return "\(Int(clamped.rounded()))%"
    }

    /// Parses user-typed threshold / budget input (e.g. `"$50"`, `"15%"`, `"1,200.50"`, or `""`).
    /// - Returns `(true, nil)` when the field is empty (meaning "clear / disable alert").
    /// - Returns `(true, Double)` for valid non-negative finite numbers.
    /// - Returns `(false, nil)` for malformed or negative text so callers can preserve the previous value instead of wiping it.
    public static func parseThresholdInput(_ raw: String) -> (valid: Bool, value: Double?) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return (true, nil)
        }
        let cleaned = trimmed
            .replacingOccurrences(of: ",", with: "")
            .replacingOccurrences(of: "$", with: "")
            .replacingOccurrences(of: "¥", with: "")
            .replacingOccurrences(of: "€", with: "")
            .replacingOccurrences(of: "£", with: "")
            .replacingOccurrences(of: "฿", with: "")
            .replacingOccurrences(of: "%", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty, let number = Double(cleaned), number.isFinite, number >= 0 else {
            return (false, nil)
        }
        return (true, number)
    }

    public static func relativeTime(from date: Date?, now: Date = Date()) -> String {
        guard let date else { return "Never" }
        let seconds = Int(now.timeIntervalSince(date))
        if seconds < 15 { return "Just now" }
        if seconds < 60 { return "\(seconds)s ago" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m ago" }
        let hours = minutes / 60
        if hours < 24 { return "\(hours)h ago" }
        let days = hours / 24
        return "\(days)d ago"
    }

    /// Formats a future quota reset timestamp as a short duration (e.g. "2h 14m", "4d 6h").
    public static func compactResetCountdown(until date: Date?, now: Date = Date()) -> String? {
        guard let date else { return nil }
        let remaining = Int(date.timeIntervalSince(now))
        if remaining <= 0 { return "now" }
        let minutes = max(1, remaining / 60)
        if minutes < 60 {
            return "\(minutes)m"
        }
        let hours = minutes / 60
        let remMinutes = minutes % 60
        if hours < 24 {
            return remMinutes > 0 ? "\(hours)h \(remMinutes)m" : "\(hours)h"
        }
        let days = hours / 24
        let remHours = hours % 24
        return remHours > 0 ? "\(days)d \(remHours)h" : "\(days)d"
    }

    public static func resetCountdown(until date: Date?, now: Date = Date(), prefix: String = "Resets in ") -> String? {
        guard let short = compactResetCountdown(until: date, now: now) else { return nil }
        if short == "now" { return "Resetting soon" }
        return "\(prefix)\(short)"
    }

    /// Formats a future reset timestamp as a readable local wall-clock time
    /// (e.g. "Today 16:30", "Tomorrow 09:00", "Thu 10:00", or "Jan 28 09:00").
    public static func exactResetTime(
        _ date: Date?,
        now: Date = Date(),
        calendar: Calendar = .current,
        timeZone: TimeZone = .current
    ) -> String? {
        guard let date, date.timeIntervalSince(now) > 0 else { return nil }
        var cal = calendar
        cal.timeZone = timeZone

        let timeFormatter = DateFormatter()
        timeFormatter.locale = Locale(identifier: "en_US_POSIX")
        timeFormatter.timeZone = timeZone
        timeFormatter.dateFormat = "HH:mm"
        let clock = timeFormatter.string(from: date)

        if cal.isDate(date, inSameDayAs: now) {
            return "Today \(clock)"
        }
        if let tomorrow = cal.date(byAdding: .day, value: 1, to: now),
           cal.isDate(date, inSameDayAs: tomorrow) {
            return "Tomorrow \(clock)"
        }
        if date.timeIntervalSince(now) < 6 * 86_400 {
            let dayFormatter = DateFormatter()
            dayFormatter.locale = Locale(identifier: "en_US_POSIX")
            dayFormatter.timeZone = timeZone
            dayFormatter.dateFormat = "EEE"
            return "\(dayFormatter.string(from: date)) \(clock)"
        }
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.timeZone = timeZone
        dateFormatter.dateFormat = "MMM d"
        return "\(dateFormatter.string(from: date)) \(clock)"
    }

    /// Generates an RFC-4180 CSV export of balance history (plus latest snapshot readings for accounts without history).
    public static func exportHistoryCSV(
        accounts: [TrackedAccount],
        snapshots: [UUID: BalanceSnapshot],
        history: [BalanceHistoryPoint]
    ) -> Data {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        let accountMap = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0) })
        var rows: [(Date, String)] = []
        var recordedIDs: Set<UUID> = []

        for point in history {
            guard let account = accountMap[point.accountID] else { continue }
            recordedIDs.insert(account.id)
            let line = [
                csvEscape(iso.string(from: point.timestamp)),
                csvEscape(account.displayName),
                csvEscape(account.category),
                csvEscape(point.currency.uppercased()),
                String(format: "%.4f", point.remaining)
            ].joined(separator: ",")
            rows.append((point.timestamp, line))
        }

        for account in accounts where !account.isSubscription && !recordedIDs.contains(account.id) {
            guard let snap = snapshots[account.id], let remaining = snap.remaining else { continue }
            let line = [
                csvEscape(iso.string(from: snap.fetchedAt)),
                csvEscape(account.displayName),
                csvEscape(account.category),
                csvEscape(snap.currency.uppercased()),
                String(format: "%.4f", remaining)
            ].joined(separator: ",")
            rows.append((snap.fetchedAt, line))
        }

        rows.sort { $0.0 < $1.0 }
        var lines = ["timestamp,provider,category,currency,remaining"]
        lines.append(contentsOf: rows.map(\.1))
        return Data((lines.joined(separator: "\n") + "\n").utf8)
    }

    private static func csvEscape(_ raw: String) -> String {
        if raw.contains(",") || raw.contains("\"") || raw.contains("\n") {
            return "\"\(raw.replacingOccurrences(of: "\"", with: "\"\""))\""
        }
        return raw
    }

    public static func paceSummary(
        dailyBurnRate: Double?,
        daysRemaining: Int?,
        currency: String
    ) -> String? {
        guard let rate = dailyBurnRate, rate > 0.001 else { return nil }
        let rateText = "-\(format(rate, currency: currency, compact: true))/d"
        if let days = daysRemaining {
            let runwayText = days > 365 ? ">1y" : "~\(days)d"
            return "\(rateText) · \(runwayText)"
        }
        return rateText
    }

    /// Aggregates total remaining balance grouped by currency code across enabled API credit accounts.
    /// Excludes spend-only Admin Cost Trackers (without a Reference Budget) so cumulative MTD spend
    /// is never mixed into remaining prepaid cash totals.
    public static func totalsByCurrency(
        accounts: [TrackedAccount],
        snapshots: [UUID: BalanceSnapshot]
    ) -> [(currency: String, total: Double)] {
        var totals: [String: Double] = [:]
        for account in accounts where account.isEnabled && !account.isSubscription && !account.isSpendOnlyTracker {
            guard let snap = snapshots[account.id], let remaining = snap.remaining else { continue }
            totals[snap.currency.uppercased(), default: 0] += remaining
        }
        return totals
            .map { ($0.key, $0.value) }
            .sorted { lhs, rhs in
                if lhs.0 == "USD" { return true }
                if rhs.0 == "USD" { return false }
                return lhs.1 > rhs.1
            }
    }
}
