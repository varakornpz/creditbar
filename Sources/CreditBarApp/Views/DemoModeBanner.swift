import SwiftUI

struct DemoModeBanner: View {
    @Environment(CreditBarStore.self) private var store
    var compact: Bool = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "flask")
                .font(.system(size: compact ? 11 : 12, weight: .semibold))
                .foregroundStyle(CreditBarTheme.warning)

            if compact {
                Text("Demo mode · Simulated")
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
            } else {
                Text("Demo mode")
                    .font(.caption.weight(.semibold))
                Text("Offline simulated data — real accounts and Keychain keys are untouched.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button("Reset") {
                store.resetDemoMode()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)

            Button("Exit demo") {
                store.exitDemoMode()
            }
            .buttonStyle(.borderedProminent)
            .tint(CreditBarTheme.warning)
            .controlSize(.mini)
        }
        .padding(.horizontal, compact ? 12 : 16)
        .padding(.vertical, compact ? 7 : 8)
        .background(CreditBarTheme.warning.opacity(0.11))
        .overlay(alignment: .bottom) {
            Divider()
        }
    }
}
