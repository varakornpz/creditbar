import AppKit
import SwiftUI
import CreditBarCore

/// Native Apple macOS semantic palette.
/// Avoids custom brand-colored chrome; inherits the user's macOS System Accent Color
/// and reserves color strictly for actionable states (low balance/quota, depleted, errors).
enum CreditBarTheme {
    static let healthy = Color(nsColor: .systemGreen)
    static let warning = Color(nsColor: .systemOrange)
    static let danger = Color(nsColor: .systemRed)
    static let muted = Color(nsColor: .secondaryLabelColor)

    /// Restrained monochrome icon ink matching native macOS utilities.
    static let iconInk = Color(nsColor: .secondaryLabelColor)
    /// Crisp Retina hairline separator matching AppKit's native chrome.
    static let hairline = Color(nsColor: .separatorColor)

    static func statusColor(for status: SnapshotStatus?) -> Color {
        guard let status else { return Color(nsColor: .tertiaryLabelColor) }
        switch status {
        case .ok:
            return healthy
        case .lowBalance:
            return warning
        case .depleted, .authError, .networkError, .parseError:
            return danger
        }
    }

    /// Quiet neutral fill for healthy gauges/charts; adapts to user's chosen Appearance bar style.
    static func gaugeColor(for status: SnapshotStatus?, style: GaugeColorStyle = .monochrome) -> Color {
        guard let status else { return Color(nsColor: .tertiaryLabelColor) }
        switch status {
        case .ok:
            switch style {
            case .monochrome:
                return Color.primary.opacity(0.42)
            case .accent:
                return Color.accentColor.opacity(0.85)
            case .semantic:
                return healthy.opacity(0.82)
            }
        case .lowBalance:
            return warning
        case .depleted, .authError, .networkError, .parseError:
            return danger
        }
    }

    /// Gauge color for an individual subscription quota window based on its remaining percentage.
    static func quotaGaugeColor(
        remainingPercent: Double,
        lowThreshold: Double = 15.0,
        style: GaugeColorStyle = .monochrome
    ) -> Color {
        if remainingPercent <= 0.1 {
            return danger
        }
        if remainingPercent <= lowThreshold {
            return warning
        }
        switch style {
        case .monochrome:
            return Color.primary.opacity(0.45)
        case .accent:
            return Color.accentColor.opacity(0.85)
        case .semantic:
            return remainingPercent <= max(lowThreshold + 20.0, 35.0)
                ? warning.opacity(0.9)
                : healthy.opacity(0.82)
        }
    }

    static func statusLabel(for status: SnapshotStatus?, isSubscription: Bool = false) -> String {
        guard let status else { return "Not synced" }
        switch status {
        case .ok: return "Healthy"
        case .lowBalance: return isSubscription ? "Low quota" : "Low balance"
        case .depleted: return isSubscription ? "Limit reached" : "Depleted"
        case .authError: return "Sign-in needed"
        case .networkError: return "Connection error"
        case .parseError: return "Parse error"
        }
    }
}

struct StatusDot: View {
    let status: SnapshotStatus?
    var size: CGFloat = 6

    var body: some View {
        Circle()
            .fill(CreditBarTheme.statusColor(for: status).opacity(status == .ok ? 0.78 : 0.95))
            .frame(width: size, height: size)
    }
}

struct HairlineSurfaceModifier: ViewModifier {
    var cornerRadius: CGFloat = 8

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(CreditBarTheme.hairline.opacity(0.75), lineWidth: 0.5)
            )
    }
}

extension View {
    func hairlineSurface(cornerRadius: CGFloat = 8) -> some View {
        modifier(HairlineSurfaceModifier(cornerRadius: cornerRadius))
    }
}

/// Secondary inline link button (e.g. "Show all") with System Accent tint and crisp macOS hover pill.
struct AccentLinkButton: View {
    let title: String
    let action: () -> Void

    @State private var isHovered = false

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isHovered ? Color.accentColor.opacity(0.12) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}

/// Icon or icon+label utility button with generous hit target and subtle native hover pill.
struct HoverUtilityButton<Label: View>: View {
    var helpText: String? = nil
    let action: () -> Void
    @ViewBuilder let label: () -> Label

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            label()
                .foregroundStyle(isHovered ? .primary : .secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(isHovered ? Color.primary.opacity(0.08) : Color.clear)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .help(helpText ?? "")
    }
}
