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
    /// Uniform 1pt card border that stays solid and unbroken on both 1x external displays and 2x Retina screens.
    static let cardBorder = Color.primary.opacity(0.11)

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
        lowThreshold: Double? = 15.0,
        style: GaugeColorStyle = .monochrome
    ) -> Color {
        if remainingPercent <= 0.5 {
            return danger
        }
        if let lowThreshold, remainingPercent <= lowThreshold {
            return warning
        }
        switch style {
        case .monochrome:
            return Color.primary.opacity(0.45)
        case .accent:
            return Color.accentColor.opacity(0.85)
        case .semantic:
            let warnCeiling = lowThreshold.map { max($0 + 20.0, 35.0) } ?? 35.0
            return remainingPercent <= warnCeiling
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
                    .strokeBorder(CreditBarTheme.cardBorder, lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

extension View {
    func hairlineSurface(cornerRadius: CGFloat = 8) -> some View {
        modifier(HairlineSurfaceModifier(cornerRadius: cornerRadius))
    }

    /// Applies clean scrollbar-free scrolling on SwiftUI ScrollViews.
    func cleanScrollIndicators() -> some View {
        self
            .scrollIndicators(.never)
            .scrollBounceBehavior(.basedOnSize)
    }

    /// Attach inside a `ScrollView`'s content to force AppKit's enclosing `NSScrollView`
    /// into invisible overlay scrollers even when an external mouse forces `.legacy` scrollers.
    func suppressAppKitScrollBars() -> some View {
        background(HideAppKitScrollersBridge().allowsHitTesting(false))
    }
}

private struct HideAppKitScrollersBridge: NSViewRepresentable {
    func makeNSView(context: Context) -> ScrollerHidingNSView {
        ScrollerHidingNSView()
    }

    func updateNSView(_ nsView: ScrollerHidingNSView, context: Context) {
        nsView.applyToEnclosingScrollView()
    }

    final class ScrollerHidingNSView: NSView {
        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleScrollerStyleChange),
                name: NSScroller.preferredScrollerStyleDidChangeNotification,
                object: nil
            )
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        deinit {
            NotificationCenter.default.removeObserver(self)
        }

        @objc private func handleScrollerStyleChange() {
            Task { @MainActor [weak self] in
                self?.applyToEnclosingScrollView()
            }
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            applyToEnclosingScrollView()
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            applyToEnclosingScrollView()
            DispatchQueue.main.async { [weak self] in
                self?.applyToEnclosingScrollView()
            }
        }

        @MainActor
        func applyToEnclosingScrollView() {
            var cursor: NSView? = superview
            while let current = cursor {
                if let scrollView = current as? NSScrollView {
                    scrollView.scrollerStyle = .overlay
                    scrollView.autohidesScrollers = true
                    scrollView.verticalScroller?.isHidden = true
                    scrollView.horizontalScroller?.isHidden = true
                    scrollView.verticalScroller?.alphaValue = 0
                    scrollView.horizontalScroller?.alphaValue = 0
                    break
                }
                cursor = current.superview
            }
        }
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

/// Full-row clickable disclosure section replacing SwiftUI's macOS `DisclosureGroup`,
/// whose default hit target is restricted to the tiny chevron triangle.
struct FullRowDisclosure<Content: View>: View {
    let title: String
    var collapsedSummary: String? = nil
    var cardStyle: Bool = true
    @Binding var isExpanded: Bool
    @ViewBuilder let content: () -> Content

    @State private var isHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(isHovered ? .primary : .secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .frame(width: 12, height: 12)

                    Text(title)
                        .font(.caption.weight(cardStyle ? .semibold : .medium))
                        .foregroundStyle(.primary)

                    Spacer(minLength: 8)

                    if !isExpanded, let collapsedSummary, !collapsedSummary.isEmpty {
                        Text(collapsedSummary)
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .padding(.horizontal, cardStyle ? 13 : 6)
                .padding(.vertical, cardStyle ? 11 : 5)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    Group {
                        if cardStyle {
                            Color.primary.opacity(isHovered ? 0.035 : 0)
                        } else {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(isHovered ? 0.06 : 0))
                        }
                    }
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHovered = $0 }

            if isExpanded {
                if cardStyle {
                    Divider()
                        .opacity(0.55)
                        .padding(.horizontal, 13)
                    content()
                        .padding(.horizontal, 13)
                        .padding(.top, 10)
                        .padding(.bottom, 13)
                } else {
                    content()
                        .padding(.top, 6)
                }
            }
        }
        .modifier(OptionalDisclosureCardModifier(enabled: cardStyle))
    }
}

private struct OptionalDisclosureCardModifier: ViewModifier {
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content
                .hairlineSurface(cornerRadius: 10)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else {
            content
        }
    }
}

/// Calm amber notice shown when macOS Keychain requires re-approving access to saved API keys
/// (for example right after an app update), explaining why macOS prompts for the login password.
struct KeychainApprovalBanner: View {
    let lockedNames: [String]
    var compact: Bool = false
    var isUnlocking: Bool = false
    let onUnlock: () -> Void
    var onEditFirst: (() -> Void)? = nil

    private var providerSummary: String {
        switch lockedNames.count {
        case 0: return "saved API keys"
        case 1: return lockedNames[0]
        case 2: return "\(lockedNames[0]) & \(lockedNames[1])"
        default: return "\(lockedNames[0]) & \(lockedNames.count - 1) others"
        }
    }

    var body: some View {
        HStack(alignment: compact ? .top : .center, spacing: 9) {
            Image(systemName: "lock.shield.fill")
                .font(.system(size: compact ? 13 : 14, weight: .medium))
                .foregroundStyle(CreditBarTheme.warning)
                .padding(.top, compact ? 1 : 0)

            VStack(alignment: .leading, spacing: 2) {
                Text("Keychain approval needed")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)

                Text(
                    compact
                        ? "After an update, macOS asks your login password once to unlock \(providerSummary). Choose Always Allow."
                        : "macOS asks your login password once after updating CreditBar to unlock the Keychain vault for \(providerSummary). Click Unlock and choose Always Allow."
                )
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 6)

            HStack(spacing: 6) {
                if !compact, let onEditFirst {
                    Button("Re-enter key", action: onEditFirst)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .disabled(isUnlocking)
                }

                Button(action: onUnlock) {
                    if isUnlocking {
                        HStack(spacing: 4) {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.7)
                            Text("Unlocking…")
                        }
                    } else {
                        Text("Unlock")
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(compact ? .mini : .small)
                .disabled(isUnlocking)
            }
        }
        .padding(.horizontal, compact ? 11 : 16)
        .padding(.vertical, compact ? 9 : 10)
        .background(CreditBarTheme.warning.opacity(0.11))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(CreditBarTheme.warning.opacity(0.28))
                .frame(height: 1)
        }
    }
}

/// Subtle accent banner shown in the Menu Bar popover whenever the Add/Edit Provider window is
/// already open behind another app (such as a browser during sign-in or API key copy).
struct ActiveEditorResumeBanner: View {
    let title: String
    let subtitle: String
    let isSigningIn: Bool
    let onResume: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 9) {
            ZStack {
                if isSigningIn {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.75)
                } else {
                    Image(systemName: "macwindow")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                }
            }
            .frame(width: 16, height: 16)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Button("Show", action: onResume)
                .buttonStyle(.bordered)
                .controlSize(.mini)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.09))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.accentColor.opacity(0.24))
                .frame(height: 1)
        }
    }
}

/// Calm, non-intrusive update banner displayed in Dashboard and Menu Bar Popover when a newer
/// version of CreditBar is available (respects "Skip This Version" and session dismissal).
struct UpdateAvailableBanner: View {
    let release: UpdateReleaseInfo
    var compact: Bool = false
    var isDownloading: Bool = false
    var downloadedFileURL: URL? = nil
    var errorMessage: String? = nil
    let onPrimaryAction: () -> Void
    var onOpenNotes: (() -> Void)? = nil
    var onSkip: (() -> Void)? = nil
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 9) {
            ZStack {
                if isDownloading {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.75)
                } else {
                    Image(systemName: errorMessage != nil
                          ? "exclamationmark.triangle.fill"
                          : (downloadedFileURL != nil ? "checkmark.circle.fill" : "arrow.down.circle.fill"))
                        .font(.system(size: compact ? 13 : 14, weight: .medium))
                        .foregroundStyle(
                            errorMessage != nil
                                ? CreditBarTheme.danger
                                : (downloadedFileURL != nil ? CreditBarTheme.healthy : Color.accentColor)
                        )
                }
            }
            .frame(width: 16, height: 16)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(
                    errorMessage != nil
                        ? "CreditBar \(release.displayTag) download failed"
                        : (downloadedFileURL != nil
                            ? "CreditBar \(release.displayTag) ready to install"
                            : (compact ? "CreditBar \(release.displayTag) available" : "CreditBar \(release.displayTag) is available"))
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)

                if !compact {
                    if let errorMessage, !errorMessage.isEmpty {
                        Text(errorMessage)
                            .font(.caption2)
                            .foregroundStyle(CreditBarTheme.danger)
                            .lineLimit(1)
                    } else if isDownloading {
                        Text(release.hasChecksum ? "Downloading DMG and verifying SHA-256 checksum…" : "Downloading universal DMG…")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if downloadedFileURL != nil {
                        Text(release.hasChecksum
                             ? "Verified DMG opened. Drag CreditBar into Applications to finish updating."
                             : "DMG opened. Drag CreditBar into Applications to finish updating.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else if let summary = release.shortSummaryLine {
                        Text(summary)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text("Download the universal DMG to update.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 6)

            HStack(spacing: 6) {
                if !compact, let onOpenNotes, !isDownloading {
                    Button("Notes", action: onOpenNotes)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }

                if !compact, let onSkip, downloadedFileURL == nil, !isDownloading {
                    Button("Skip", action: onSkip)
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                }

                Button(action: onPrimaryAction) {
                    if isDownloading {
                        Text("Downloading…")
                    } else if errorMessage != nil {
                        Text(release.hasChecksum ? "Retry" : "Open Release")
                    } else if downloadedFileURL != nil {
                        Text("Open DMG")
                    } else if !release.hasChecksum {
                        Text(compact ? "Release" : "Open Release")
                    } else {
                        Text(compact ? "Update" : "Download")
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(compact ? .mini : .small)
                .disabled(isDownloading)

                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Remind me later")
            }
        }
        .padding(.horizontal, compact ? 11 : 16)
        .padding(.vertical, compact ? 8 : 9)
        .background(Color.accentColor.opacity(0.08))
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.accentColor.opacity(0.22))
                .frame(height: 1)
        }
    }
}

/// Native refresh icon that spins cleanly around the symbol's optical circle center on macOS 15+
/// (using SF Symbols `.rotate.clockwise.byLayer` with smooth forward deceleration and zero reverse
/// rewind), falling back to a fixed-size native spinner on macOS 14.
struct RefreshActionIcon: View {
    let isRefreshing: Bool
    var font: Font = .caption
    var frameSize: CGFloat = 14

    var body: some View {
        ZStack {
            if #available(macOS 15.0, *) {
                Image(systemName: "arrow.clockwise")
                    .font(font)
                    .symbolEffect(
                        .rotate.clockwise.byLayer,
                        options: .repeat(.continuous),
                        isActive: isRefreshing
                    )
            } else if isRefreshing {
                ProgressView()
                    .controlSize(.small)
                    .scaleEffect(0.7)
            } else {
                Image(systemName: "arrow.clockwise")
                    .font(font)
            }
        }
        .frame(width: frameSize, height: frameSize)
    }
}

extension View {
    /// Applies Apple's optical-center continuous clockwise SF Symbol rotation on macOS 15+.
    @ViewBuilder
    func refreshSymbolRotation(isActive: Bool) -> some View {
        if #available(macOS 15.0, *) {
            self.symbolEffect(
                .rotate.clockwise.byLayer,
                options: .repeat(.continuous),
                isActive: isActive
            )
        } else {
            self
        }
    }
}
