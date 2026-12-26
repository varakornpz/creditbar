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

    /// Aggregates total remaining balance grouped by currency code across enabled accounts.
    public static func totalsByCurrency(
        accounts: [TrackedAccount],
        snapshots: [UUID: BalanceSnapshot]
    ) -> [(currency: String, total: Double)] {
        var totals: [String: Double] = [:]
        for account in accounts where account.isEnabled {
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
