import SwiftUI
import Charts
import CreditBarCore

struct AccountDetailPanel: View {
    @Environment(CreditBarStore.self) private var store
    let account: TrackedAccount
    let onEdit: () -> Void

    @State private var showingRawJSON = false
    @State private var showingDeleteConfirm = false

    private var snapshot: BalanceSnapshot? { store.snapshots[account.id] }
    private var history: [BalanceHistoryPoint] { store.historyPoints(for: account.id, days: 30) }
    private var burnRate: Double? { store.dailyBurnRate(for: account.id) }
    private var runwayDays: Int? { store.estimatedDaysRemaining(for: account.id) }
    private var preset: ProviderPreset? { store.allPresets.first { $0.id == account.presetID } }

    var body: some View {
        VStack(spacing: 0) {
            headerBlock
                .padding(.horizontal, 16)
                .padding(.vertical, 12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if account.isSubscription {
                        subscriptionQuotasBlock
                        subscriptionDetailsBlock
                    } else {
                        balanceMetricsBlock
                        historyChartBlock
                        endpointDetailsBlock
                    }

                    if let raw = snapshot?.rawResponsePreview, !raw.isEmpty {
                        rawResponseBlock(raw)
                    }
                }
                .padding(16)
                .suppressAppKitScrollBars()
            }
            .cleanScrollIndicators()
            .clipped()

            Divider()

            actionsBlock
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .confirmationDialog(
            "Remove \(account.displayName)?",
            isPresented: $showingDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Delete provider & credentials", role: .destructive) {
                store.deleteAccount(id: account.id)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the stored token/key from macOS Keychain and clears its local history.")
        }
    }

    // MARK: - Header

    private var headerBlock: some View {
        HStack(alignment: .center, spacing: 12) {
            ProviderMarkView(
                account: account,
                size: 24,
                inset: 0.04,
                tint: CreditBarTheme.iconInk
            )
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(account.displayName)
                        .font(.headline)
                        .lineLimit(1)
                    if let plan = snapshot?.planName, !plan.isEmpty {
                        Text(plan)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule().fill(Color.primary.opacity(0.07)))
                    }
                }
                HStack(spacing: 5) {
                    StatusDot(status: snapshot?.status, size: 6.5)
                    Text(CreditBarTheme.statusLabel(for: snapshot?.status, isSubscription: account.isSubscription))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("·")
                        .foregroundStyle(.tertiary)
                    Text(
                        account.isSubscription
                            ? (account.subscriptionProvider?.authModeLabel(for: account.subscriptionAuthMode ?? .oauth)
                                ?? account.subscriptionAuthMode?.label
                                ?? "Subscription")
                            : account.category
                    )
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 4)

            Button {
                Task { await store.refreshAccount(id: account.id) }
            } label: {
                if store.refreshingAccountIDs.contains(account.id) {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(store.refreshingAccountIDs.contains(account.id))
            .help("Refresh now")
        }
    }

    // MARK: - Subscription Quotas

    private var subscriptionQuotasBlock: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Usage Quotas")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            if let windows = snapshot?.quotaWindows, !windows.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(windows) { window in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(window.displayTitle)
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                                Text("\(BalanceFormatter.formatPercent(window.remainingPercent)) left")
                                    .font(.subheadline.weight(.semibold))
                                    .monospacedDigit()
                            }

                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.08))
                                    Capsule()
                                        .fill(CreditBarTheme.quotaGaugeColor(
                                            remainingPercent: window.remainingPercent,
                                            lowThreshold: account.lowBalanceThreshold ?? 15.0,
                                            style: store.preferences.gaugeColorStyle
                                        ))
                                        .frame(width: max(4, geo.size.width * window.remainingFraction))
                                }
                            }
                            .frame(height: 5.5)

                            HStack {
                                Text("\(BalanceFormatter.formatPercent(window.usedPercent)) used")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                                if let detail = window.detailText {
                                    Text("· \(detail)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let reset = BalanceFormatter.resetCountdown(until: window.resetsAt) {
                                    Text(reset)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .monospacedDigit()
                                }
                            }
                        }
                    }

                    if let extra = snapshot?.extraSpendText, !extra.isEmpty {
                        Divider()
                        HStack {
                            Text("Additional usage")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text(extra)
                                .font(.caption.weight(.medium))
                                .monospacedDigit()
                        }
                    }
                }
            } else if snapshot?.isError == true {
                errorCallout(snapshot?.errorMessage ?? "Authentication error")
            } else {
                Text("No quota data synced yet. Click Refresh or Edit to sign in.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .hairlineSurface(cornerRadius: 10)
    }

    private var subscriptionDetailsBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Connection Details")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                detailRow("Provider", account.subscriptionProvider?.displayName ?? account.displayName)
                if let plan = snapshot?.planName {
                    detailRow("Plan", plan)
                }
                if let email = account.accountEmail, !email.isEmpty {
                    detailRow("Account", email)
                }
                detailRow(
                    "Auth mode",
                    account.subscriptionProvider?.authModeLabel(for: account.subscriptionAuthMode ?? .oauth)
                        ?? account.subscriptionAuthMode?.label
                        ?? "Browser OAuth"
                )
                detailRow("Last synced", BalanceFormatter.relativeTime(from: snapshot?.fetchedAt))
                if let threshold = account.lowBalanceThreshold {
                    detailRow("Low alert", "Below \(Int(threshold.rounded()))% remaining")
                }
            }
            .padding(12)
            .hairlineSurface(cornerRadius: 10)
        }
    }

    // MARK: - API Credit Metrics

    private var balanceMetricsBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Remaining Balance")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(BalanceFormatter.format(snapshot?.remaining, currency: snapshot?.currency ?? account.defaultCurrency))
                    .font(.system(size: 27, weight: .semibold))
                    .monospacedDigit()
                Text(snapshot?.currency ?? account.defaultCurrency)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            let currency = snapshot?.currency ?? account.defaultCurrency
            let ceiling = snapshot?.ceiling(referenceBudget: account.referenceBudget) ?? .none

            switch ceiling {
            case .apiTotal(let total):
                if let fraction = snapshot?.remainingFraction(referenceBudget: nil) {
                    VStack(alignment: .leading, spacing: 4) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.08))
                                Capsule()
                                    .fill(CreditBarTheme.gaugeColor(for: snapshot?.status))
                                    .frame(width: max(4, geo.size.width * fraction))
                            }
                        }
                        .frame(height: 5)

                        HStack {
                            if let used = snapshot?.used {
                                Text("Used \(BalanceFormatter.format(used, currency: currency))")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            Spacer()
                            Text("Loaded / Limit \(BalanceFormatter.format(total, currency: currency))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                }
            case .referenceBudget(let ref):
                if let fraction = snapshot?.remainingFraction(referenceBudget: ref) {
                    VStack(alignment: .leading, spacing: 4) {
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule().fill(Color.primary.opacity(0.08))
                                Capsule()
                                    .fill(CreditBarTheme.gaugeColor(for: snapshot?.status))
                                    .frame(width: max(4, geo.size.width * fraction))
                            }
                        }
                        .frame(height: 5)

                        HStack {
                            Text("\(Int((fraction * 100).rounded()))% of reference")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                            Spacer()
                            Text("Ref. budget \(BalanceFormatter.format(ref, currency: currency))")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                }
            case .none:
                Text("Prepaid wallet · no fixed cap")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if let error = snapshot?.errorMessage {
                errorCallout(error)
            }

            Divider()

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("7-day pace")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if let rate = burnRate {
                        Text("\(BalanceFormatter.format(rate, currency: currency))/day")
                            .font(.subheadline.weight(.medium))
                            .monospacedDigit()
                    } else {
                        Text("Collecting data")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Spacer()

                VStack(alignment: .trailing, spacing: 2) {
                    Text("Est. runway")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if let days = runwayDays {
                        Text("~\(days) days")
                            .font(.subheadline.weight(.medium))
                            .monospacedDigit()
                    } else {
                        Text("—")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(14)
        .hairlineSurface(cornerRadius: 10)
    }

    private var historyChartBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Balance History")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            if history.count >= 2 {
                Chart(history) { point in
                    AreaMark(
                        x: .value("Date", point.timestamp),
                        y: .value("Balance", point.remaining)
                    )
                    .foregroundStyle(
                        LinearGradient(
                            colors: [
                                CreditBarTheme.gaugeColor(for: snapshot?.status).opacity(0.16),
                                CreditBarTheme.gaugeColor(for: snapshot?.status).opacity(0.0)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .interpolationMethod(.monotone)

                    LineMark(
                        x: .value("Date", point.timestamp),
                        y: .value("Balance", point.remaining)
                    )
                    .foregroundStyle(CreditBarTheme.gaugeColor(for: snapshot?.status))
                    .lineStyle(StrokeStyle(lineWidth: 1.75))
                    .interpolationMethod(.monotone)
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3))
                }
                .frame(height: 124)
                .padding(12)
                .hairlineSurface(cornerRadius: 10)
            } else {
                Text("History appears after two or more balance syncs.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .hairlineSurface(cornerRadius: 10)
            }
        }
    }

    private var endpointDetailsBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Endpoint Configuration")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                detailRow("Request", "\(account.method.rawValue) \(account.endpointURL)")
                detailRow("Auth header", account.authHeaderName.isEmpty ? "None" : "\(account.authHeaderName): \(account.authHeaderPrefix)•••")
                detailRow("Matched path", snapshot?.matchedRemainingPath ?? account.remainingPaths.joined(separator: ", "))
                detailRow("Last synced", BalanceFormatter.relativeTime(from: snapshot?.fetchedAt))
                if let threshold = account.lowBalanceThreshold {
                    detailRow("Low alert", "Below \(BalanceFormatter.format(threshold, currency: account.defaultCurrency))")
                }
                if let ref = account.referenceBudget, ref > 0 {
                    detailRow("Ref. budget", "\(BalanceFormatter.format(ref, currency: account.defaultCurrency)) (optional)")
                }
            }
            .padding(12)
            .hairlineSurface(cornerRadius: 10)
        }
    }

    // MARK: - Shared Helpers

    private func errorCallout(_ message: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(CreditBarTheme.danger)
                .font(.caption)
            Text(message)
                .font(.caption)
                .foregroundStyle(CreditBarTheme.danger)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(CreditBarTheme.danger.opacity(0.09))
        )
    }

    private func detailRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 82, alignment: .leading)
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func rawResponseBlock(_ raw: String) -> some View {
        FullRowDisclosure(
            title: "Last JSON Response",
            cardStyle: false,
            isExpanded: $showingRawJSON
        ) {
            ScrollView([.horizontal, .vertical]) {
                Text(raw)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .suppressAppKitScrollBars()
            }
            .cleanScrollIndicators()
            .frame(maxHeight: 160)
            .hairlineSurface(cornerRadius: 8)
        }
    }

    private var actionsBlock: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button(action: onEdit) {
                    Label(account.isSubscription ? "Edit / Sign In" : "Edit & Test", systemImage: "slider.horizontal.3")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    store.togglePin(for: account.id)
                } label: {
                    Label(account.isPinnedToMenuBar ? "Unpin" : "Pin", systemImage: account.isPinnedToMenuBar ? "pin.slash" : "pin")
                }
                .buttonStyle(.bordered)
            }

            HStack(spacing: 8) {
                if store.isDemoMode {
                    if account.isSubscription {
                        Button {
                            store.simulateDemoQuotaReset(accountID: account.id)
                        } label: {
                            Label("Reset quota", systemImage: "arrow.counterclockwise")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    } else {
                        Button {
                            store.simulateDemoTopUp(accountID: account.id, amount: 10.0)
                        } label: {
                            Label("+$10 top-up", systemImage: "plus.circle")
                                .font(.caption)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                } else if let docsString = (account.isSubscription ? account.subscriptionProvider?.docsURL : preset?.docsURL),
                          let url = URL(string: docsString) {
                    Link(destination: url) {
                        Label(account.isSubscription ? "Usage & Plan" : "Top-up / Docs", systemImage: "arrow.up.right.square")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button(account.isEnabled ? "Pause" : "Resume") {
                    store.toggleEnabled(for: account.id)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Spacer()

                Button(role: .destructive) {
                    showingDeleteConfirm = true
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help("Delete provider")
            }
        }
    }
}
