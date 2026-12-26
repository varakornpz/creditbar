import AppKit
import SwiftUI
import CreditBarCore

/// Native Apple macOS semantic palette.
/// Avoids custom brand-colored chrome; inherits the user's macOS System Accent Color
/// and reserves color strictly for actionable states (low balance, depleted, errors).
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

    /// Quiet neutral fill for healthy gauges/charts; shifts to semantic color only when attention is needed.
    static func gaugeColor(for status: SnapshotStatus?) -> Color {
        guard let status else { return Color(nsColor: .tertiaryLabelColor) }
        switch status {
        case .ok:
            return Color.primary.opacity(0.45)
        case .lowBalance:
            return warning
        case .depleted, .authError, .networkError, .parseError:
            return danger
        }
    }

    static func statusLabel(for status: SnapshotStatus?) -> String {
        guard let status else { return "Not synced" }
        switch status {
        case .ok: return "Healthy"
        case .lowBalance: return "Low balance"
        case .depleted: return "Depleted"
        case .authError: return "Auth error"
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
