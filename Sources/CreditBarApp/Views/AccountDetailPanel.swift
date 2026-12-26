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
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                headerBlock
                balanceMetricsBlock
                historyChartBlock
                endpointDetailsBlock
                if let raw = snapshot?.rawResponsePreview, !raw.isEmpty {
                    rawResponseBlock(raw)
                }
                actionsBlock
            }
            .padding(18)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .confirmationDialog(
            "Remove \(account.displayName)?",
            isPresented: $showingDeleteConfirm,
            titleVisibility: .visible
        ) {
            Button("Delete account and Keychain key", role: .destructive) {
                store.deleteAccount(id: account.id)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes the stored API key from macOS Keychain and clears its local balance history.")
        }
    }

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
                Text(account.displayName)
                    .font(.headline)
                HStack(spacing: 6) {
                    StatusDot(status: snapshot?.status, size: 7)
                    Text(CreditBarTheme.statusLabel(for: snapshot?.status))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("·")
                        .foregroundStyle(.secondary)
                    Text(account.category)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            Spacer()

            Button {
                Task { await store.refreshAccount(id: account.id) }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(store.refreshingAccountIDs.contains(account.id))
            .help("Refresh now")
        }
    }

    private var balanceMetricsBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Remaining balance")
                .font(.caption)
                .foregroundStyle(.secondary)

            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(BalanceFormatter.format(snapshot?.remaining, currency: snapshot?.currency ?? account.defaultCurrency))
                    .font(.system(size: 28, weight: .semibold, design: .rounded))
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
                                    .fill(CreditBarTheme.color(for: snapshot?.status))
                                    .frame(width: max(4, geo.size.width * fraction))
                            }
                        }
                        .frame(height: 6)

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
                                    .fill(CreditBarTheme.color(for: snapshot?.status))
                                    .frame(width: max(4, geo.size.width * fraction))
                            }
                        }
                        .frame(height: 6)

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
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(CreditBarTheme.danger)
                        .font(.caption)
                    Text(error)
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

            Divider()

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("7-day pace")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    if let rate = burnRate {
                        Text("\(BalanceFormatter.format(rate, currency: snapshot?.currency ?? account.defaultCurrency))/day")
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
            Text("Balance history")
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
                                CreditBarTheme.color(for: snapshot?.status).opacity(0.16),
                                CreditBarTheme.color(for: snapshot?.status).opacity(0.0)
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
                    .foregroundStyle(CreditBarTheme.color(for: snapshot?.status))
                    .lineStyle(StrokeStyle(lineWidth: 2))
                    .interpolationMethod(.monotone)
                }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3))
                }
                .frame(height: 130)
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
            Text("Endpoint configuration")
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
        DisclosureGroup("Last JSON response", isExpanded: $showingRawJSON) {
            ScrollView([.horizontal, .vertical]) {
                Text(raw)
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(maxHeight: 170)
            .hairlineSurface(cornerRadius: 8)
            .padding(.top, 4)
        }
        .font(.caption.weight(.medium))
    }

    private var actionsBlock: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Button(action: onEdit) {
                    Label("Edit & test", systemImage: "slider.horizontal.3")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(CreditBarTheme.healthy)

                Button {
                    store.togglePin(for: account.id)
                } label: {
                    Label(account.isPinnedToMenuBar ? "Unpin" : "Pin", systemImage: account.isPinnedToMenuBar ? "pin.slash" : "pin")
                }
                .buttonStyle(.bordered)
            }

            HStack(spacing: 8) {
                if store.isDemoMode {
                    Button {
                        store.simulateDemoTopUp(accountID: account.id, amount: 10.0)
                    } label: {
                        Label("+$10 top-up", systemImage: "plus.circle")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                } else if let docsString = preset?.docsURL, let url = URL(string: docsString) {
                    Link(destination: url) {
                        Label("Top-up / Docs", systemImage: "arrow.up.right.square")
                            .font(.caption)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button(account.isEnabled ? "Pause sync" : "Resume sync") {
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
                .help("Delete account")
            }
        }
    }
}
