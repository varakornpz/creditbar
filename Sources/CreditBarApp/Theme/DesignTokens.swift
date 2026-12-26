import SwiftUI
import CreditBarCore

enum CreditBarTheme {
    /// Restrained single primary accent (emerald) + semantic states only.
    static let healthy = Color(hex: "#10B981")
    static let warning = Color(hex: "#D97706")
    static let danger = Color(hex: "#DC2626")
    static let muted = Color.secondary
    /// Neutral monochrome icon ink matching OpenUsage's restrained macOS look.
    static let iconInk = Color.primary.opacity(0.76)

    static func color(for status: SnapshotStatus?) -> Color {
        guard let status else { return .secondary }
        switch status {
        case .ok:
            return healthy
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

extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r, g, b: Double
        switch cleaned.count {
        case 6:
            r = Double((int >> 16) & 0xFF) / 255.0
            g = Double((int >> 8) & 0xFF) / 255.0
            b = Double(int & 0xFF) / 255.0
        default:
            r = 0.06
            g = 0.72
            b = 0.51
        }
        self.init(red: r, green: g, blue: b)
    }
}

struct StatusDot: View {
    let status: SnapshotStatus?
    var size: CGFloat = 7

    var body: some View {
        Circle()
            .fill(CreditBarTheme.color(for: status))
            .frame(width: size, height: size)
    }
}

struct HairlineSurfaceModifier: ViewModifier {
    var cornerRadius: CGFloat = 10

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
            )
    }
}

extension View {
    func hairlineSurface(cornerRadius: CGFloat = 10) -> some View {
        modifier(HairlineSurfaceModifier(cornerRadius: cornerRadius))
    }
}
