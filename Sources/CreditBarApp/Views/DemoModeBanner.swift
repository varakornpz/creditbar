#if CREDITBAR_DEMO
import SwiftUI

/// Subtle, native macOS status strip shown while Demo Mode is active.
struct DemoModeBanner: View {
    @Environment(CreditBarStore.self) private var store
    var compact: Bool = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "flask")
                .font(.system(size: compact ? 11 : 12, weight: .medium))
                .foregroundStyle(.secondary)

            if compact {
                Text("Demo mode")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Text("Demo mode")
                    .font(.caption.weight(.semibold))
                Text("Simulated offline data — real accounts and Keychain keys are untouched.")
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

            Button("Exit") {
                store.exitDemoMode()
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)
        }
        .padding(.horizontal, compact ? 12 : 16)
        .padding(.vertical, compact ? 7 : 8)
        .background(Color(nsColor: .controlBackgroundColor))
        .overlay(alignment: .bottom) {
            Divider()
        }
    }
}
#endif
