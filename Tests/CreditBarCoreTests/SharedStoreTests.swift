import Foundation
import Testing
@testable import CreditBarCore

@Suite("SharedStore & Formatting Tests")
struct SharedStoreTests {
    @Test("Saves and reloads state cleanly to disk")
    func roundTripPersistence() throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("creditbar-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = SharedStore(fileURL: tmpDir.appendingPathComponent("state.json"))
        let preset = PresetCatalog.loadBuiltInPresets().first { $0.id == "openuncensored" }!
        let account = TrackedAccount.from(preset: preset)
        let snapshot = BalanceSnapshot(accountID: account.id, remaining: 9.42, currency: "USD", status: .ok)

        let state = SharedAppState(
            accounts: [account],
            snapshots: [account.id: snapshot],
            history: [BalanceHistoryPoint(accountID: account.id, remaining: 9.42, currency: "USD")]
        )

        try store.saveState(state)
        let loaded = store.loadState()

        #expect(loaded.accounts.count == 1)
        #expect(loaded.accounts.first?.presetID == "openuncensored")
        #expect(loaded.snapshots[account.id]?.remaining == 9.42)
        #expect(loaded.history.count == 1)
    }

    @Test("Calculates daily burn rate ignoring top-up spikes")
    func burnRateCalculation() {
        let id = UUID()
        let now = Date()
        let points = [
            BalanceHistoryPoint(accountID: id, remaining: 10.0, currency: "USD", timestamp: now.addingTimeInterval(-3 * 86_400)),
            BalanceHistoryPoint(accountID: id, remaining: 7.0, currency: "USD", timestamp: now.addingTimeInterval(-2 * 86_400)), // -3
            BalanceHistoryPoint(accountID: id, remaining: 27.0, currency: "USD", timestamp: now.addingTimeInterval(-1 * 86_400)), // +20 top-up (ignored)
            BalanceHistoryPoint(accountID: id, remaining: 24.0, currency: "USD", timestamp: now) // -3
        ]

        let rate = SharedStore.estimatedDailyBurnRate(for: id, history: points, windowDays: 7, now: now)
        #expect(rate != nil)
        // Total drop = 6.0 across 3 days => 2.0 / day
        #expect(abs((rate ?? 0) - 2.0) < 0.01)
    }

    @Test("Built-in preset catalog loads expected presets")
    func presetCatalogLoads() {
        let presets = PresetCatalog.loadBuiltInPresets()
        let ids = Set(presets.map(\.id))

        #expect(ids.contains("openuncensored"))
        #expect(ids.contains("openrouter-credits"))
        #expect(ids.contains("deepseek"))
        #expect(ids.contains("nanogpt"))
        #expect(ids.contains("custom-json"))
    }

    @Test("Distinguishes API totals, optional user reference budgets, and open-ended prepaid wallets")
    func ceilingAndPaceResolution() {
        let id = UUID()

        // 1. Open-ended prepaid wallet without reference budget -> no ceiling / no bar
        let prepaid = BalanceSnapshot(accountID: id, remaining: 8.42, total: nil, used: nil, currency: "USD", status: .ok)
        #expect(prepaid.ceiling(referenceBudget: nil) == .none)
        #expect(prepaid.remainingFraction(referenceBudget: nil) == nil)

        // 2. Prepaid wallet with optional user reference budget -> uses reference budget & clamps at 1.0
        #expect(prepaid.ceiling(referenceBudget: 20.0) == .referenceBudget(20.0))
        #expect(abs((prepaid.remainingFraction(referenceBudget: 20.0) ?? 0) - 0.421) < 0.001)
        #expect(prepaid.remainingFraction(referenceBudget: 5.0) == 1.0)

        // 3. API-reported total always takes precedence over user reference budget
        let apiCapped = BalanceSnapshot(accountID: id, remaining: 30.0, total: 50.0, used: 20.0, currency: "USD", status: .ok)
        #expect(apiCapped.ceiling(referenceBudget: 100.0) == .apiTotal(50.0))
        #expect(apiCapped.remainingFraction(referenceBudget: 100.0) == 0.6)

        // 4. Pace summary formatting
        let days = SharedStore.estimatedDaysRemaining(remaining: 8.42, dailyBurnRate: 0.26)
        #expect(days == 32)
        let pace = BalanceFormatter.paceSummary(dailyBurnRate: 0.26, daysRemaining: days, currency: "USD")
        #expect(pace == "-$0.26/d · ~32d")
    }

    @Test("Resolves writable Application Support path when App Group entitlement is absent")
    func defaultStateURLAvoidsUnentitledGroupContainer() {
        #expect(SharedStore.hasAppGroupEntitlement(SharedConstants.appGroupID) == false)
        let resolved = SharedStore.resolveDefaultStateURL()
        #expect(!resolved.path.contains("Group Containers"))
        #expect(resolved.path.hasSuffix("/Library/Application Support/CreditBar/creditbar-state.json"))
    }

    @Test("Formats exact local reset times and exports valid balance history CSV")
    func exactResetAndCSVExport() {
        var cal = Calendar(identifier: .gregorian)
        let utc = TimeZone(secondsFromGMT: 0)!
        cal.timeZone = utc

        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 10, minute: 0))!
        let laterToday = cal.date(from: DateComponents(year: 2026, month: 12, day: 27, hour: 16, minute: 30))!
        let tomorrow = cal.date(from: DateComponents(year: 2026, month: 12, day: 28, hour: 9, minute: 15))!
        let nextWeek = cal.date(from: DateComponents(year: 2027, month: 1, day: 5, hour: 8, minute: 0))!

        #expect(BalanceFormatter.exactResetTime(laterToday, now: now, calendar: cal, timeZone: utc) == "Today 16:30")
        #expect(BalanceFormatter.exactResetTime(tomorrow, now: now, calendar: cal, timeZone: utc) == "Tomorrow 09:15")
        #expect(BalanceFormatter.exactResetTime(nextWeek, now: now, calendar: cal, timeZone: utc) == "Jan 5 08:00")
        #expect(BalanceFormatter.exactResetTime(now.addingTimeInterval(-60), now: now, calendar: cal, timeZone: utc) == nil)

        let preset = PresetCatalog.loadBuiltInPresets().first { $0.id == "openuncensored" }!
        let account = TrackedAccount.from(preset: preset, displayName: "OpenUncensored, Personal")
        let point = BalanceHistoryPoint(accountID: account.id, remaining: 14.25, currency: "USD", timestamp: now)
        let csv = String(decoding: BalanceFormatter.exportHistoryCSV(accounts: [account], snapshots: [:], history: [point]), as: UTF8.self)
        #expect(csv.hasPrefix("timestamp,provider,category,metric,currency,value\n"))
        #expect(csv.contains("\"OpenUncensored, Personal\",Prepaid API,prepaid_balance,USD,14.2500"))
    }

    @Test("Skips Keychain storage for local CLI and Antigravity subscriptions while keeping Keychain for API keys and OAuth")
    func usesKeychainSecretRules() {
        let agy = TrackedAccount.subscription(provider: .antigravity, authMode: .localApp)
        let localCodex = TrackedAccount.subscription(provider: .chatgpt, authMode: .localApp)
        let oauthClaude = TrackedAccount.subscription(provider: .claude, authMode: .oauth)
        let manualZAI = TrackedAccount.subscription(provider: .zai, authMode: .manualToken)
        let apiCredit = TrackedAccount.from(preset: PresetCatalog.loadBuiltInPresets().first { $0.id == "openuncensored" }!)

        #expect(agy.usesKeychainSecret == false)
        #expect(localCodex.usesKeychainSecret == false)
        #expect(oauthClaude.usesKeychainSecret == true)
        #expect(manualZAI.usesKeychainSecret == true)
        #expect(apiCredit.usesKeychainSecret == true)
    }

    @Test("Distinguishes non-interactive Keychain lock from unlocked secret and persists keychainApprovalNeeded")
    func secretStoreNonInteractiveProbeAndStateFlag() throws {
        let id = UUID()
        let store = InMemorySecretStore(initial: [id: "ou-secret-key"], lockedIDs: [id])

        let silent = store.loadSecretResult(for: id, allowInteraction: false)
        #expect(silent.requiresInteraction == true)
        #expect(silent.value == nil)

        let unlocked = store.loadSecretResult(for: id, allowInteraction: true)
        #expect(unlocked == .found("ou-secret-key"))

        // Once unlocked, subsequent non-interactive probes succeed silently
        #expect(store.loadSecretResult(for: id, allowInteraction: false) == .found("ou-secret-key"))

        // SharedAppState persists keychainApprovalNeeded and decodes legacy JSON cleanly
        let legacyJSON = Data(#"{"accounts":[],"snapshots":[],"history":[],"customPresets":[],"preferences":{},"updatedAt":"2026-12-27T00:00:00Z"}"#.utf8)
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        let decodedLegacy = try dec.decode(SharedAppState.self, from: legacyJSON)
        #expect(decodedLegacy.keychainApprovalNeeded == false)
    }

    @Test("Consolidates all provider secrets into one Keychain vault item with a single unlock prompt")
    func singleKeychainVaultConsolidationAndSinglePrompt() throws {
        final class MockKeychainBackend: KeychainBackend, @unchecked Sendable {
            private let lock = NSLock()
            var items: [String: Data] = [:]
            var lockedAccounts: Set<String> = []
            var interactiveReadCount = 0

            func readItem(service: String, account: String, allowInteraction: Bool) -> KeychainReadOutcome {
                lock.lock()
                defer { lock.unlock() }
                guard let data = items[account] else { return .notFound }
                if lockedAccounts.contains(account) {
                    guard allowInteraction else { return .interactionRequired(-25308) }
                    interactiveReadCount += 1
                    lockedAccounts.remove(account)
                }
                return .found(data)
            }

            func writeItem(service: String, account: String, data: Data) throws {
                lock.lock()
                defer { lock.unlock() }
                items[account] = data
                lockedAccounts.remove(account)
            }

            func deleteItem(service: String, account: String) throws {
                lock.lock()
                defer { lock.unlock() }
                items.removeValue(forKey: account)
                lockedAccounts.remove(account)
            }
        }

        let backend = MockKeychainBackend()
        let id1 = UUID()
        let id2 = UUID()
        let id3 = UUID()

        let writerStore = KeychainSecretStore(service: "com.creditbar.test", backend: backend)
        try writerStore.saveSecret("sk-openuncensored-1", for: id1)
        try writerStore.saveSecret("sk-openrouter-2", for: id2)
        try writerStore.saveSecret("sk-deepseek-3", for: id3)

        // All 3 keys live in ONE single Keychain vault item.
        #expect(backend.items.keys.sorted() == [KeychainSecretStore.vaultAccountKey])

        // Simulate app binary rebuild locking the single vault item on next launch.
        backend.lockedAccounts = [KeychainSecretStore.vaultAccountKey]
        let relaunchedStore = KeychainSecretStore(service: "com.creditbar.test", backend: backend)

        // Silent probe detects lock without prompting.
        #expect(relaunchedStore.loadSecretResult(for: id1, allowInteraction: false).requiresInteraction == true)
        #expect(backend.interactiveReadCount == 0)

        // Unlocking all 3 accounts requires strictly 1 interactive macOS prompt total!
        let remainingLocked = relaunchedStore.unlockAll(knownAccountIDs: [id1, id2, id3])
        #expect(remainingLocked.isEmpty)
        #expect(backend.interactiveReadCount == 1)

        // All 3 keys now resolve silently from RAM/rebound vault with zero extra prompts.
        #expect(relaunchedStore.loadSecretResult(for: id1, allowInteraction: false) == .found("sk-openuncensored-1"))
        #expect(relaunchedStore.loadSecretResult(for: id2, allowInteraction: false) == .found("sk-openrouter-2"))
        #expect(relaunchedStore.loadSecretResult(for: id3, allowInteraction: false) == .found("sk-deepseek-3"))
        #expect(backend.interactiveReadCount == 1)
    }

    @Test("Migrates legacy per-account Keychain items into the single vault and cleans up old items")
    func legacyPerAccountKeychainMigration() throws {
        final class LegacyMockBackend: KeychainBackend, @unchecked Sendable {
            private let lock = NSLock()
            var items: [String: Data] = [:]

            func readItem(service: String, account: String, allowInteraction: Bool) -> KeychainReadOutcome {
                lock.lock()
                defer { lock.unlock() }
                if let data = items[account] { return .found(data) }
                return .notFound
            }

            func writeItem(service: String, account: String, data: Data) throws {
                lock.lock()
                defer { lock.unlock() }
                items[account] = data
            }

            func deleteItem(service: String, account: String) throws {
                lock.lock()
                defer { lock.unlock() }
                items.removeValue(forKey: account)
            }
        }

        let backend = LegacyMockBackend()
        let id1 = UUID()
        let id2 = UUID()
        backend.items[id1.uuidString] = Data("legacy-key-1".utf8)
        backend.items[id2.uuidString] = Data("legacy-key-2".utf8)

        let store = KeychainSecretStore(service: "com.creditbar.test", backend: backend)
        let locked = store.unlockAll(knownAccountIDs: [id1, id2])

        #expect(locked.isEmpty)
        #expect(backend.items.keys.sorted() == [KeychainSecretStore.vaultAccountKey])
        #expect(store.loadSecretResult(for: id1, allowInteraction: false) == .found("legacy-key-1"))
        #expect(store.loadSecretResult(for: id2, allowInteraction: false) == .found("legacy-key-2"))
    }

    @Test("TrackedAccount.subscription preserves isEnabled and createdAt on edits")
    func subscriptionFactoryPreservesVisibilityAndTimestamp() {
        let past = Date(timeIntervalSince1970: 1_700_000_000)
        let hidden = TrackedAccount.subscription(
            provider: .claude,
            displayName: "Claude Work",
            authMode: .oauth,
            isEnabled: false,
            isPinnedToMenuBar: false,
            createdAt: past
        )

        #expect(hidden.isEnabled == false)
        #expect(hidden.createdAt == past)
        #expect(hidden.displayName == "Claude Work")
    }

    @Test("Computes auto-refresh delay from lastSyncDate so overdue intervals refresh immediately")
    func autoRefreshStalenessDelayCalculation() {
        let now = Date(timeIntervalSince1970: 1_766_900_000)

        // Never synced -> refresh immediately (0s)
        #expect(SharedStore.nextAutoRefreshDelay(lastSyncDate: nil, intervalMinutes: 15, now: now) == 0)

        // Synced 13 minutes ago, interval changed to 5 minutes -> overdue -> refresh immediately (0s)
        let thirteenMinAgo = now.addingTimeInterval(-13 * 60)
        #expect(SharedStore.nextAutoRefreshDelay(lastSyncDate: thirteenMinAgo, intervalMinutes: 5, now: now) == 0)

        // Synced 2 minutes ago, interval is 5 minutes -> wait remaining 3 minutes (180s)
        let twoMinAgo = now.addingTimeInterval(-2 * 60)
        #expect(SharedStore.nextAutoRefreshDelay(lastSyncDate: twoMinAgo, intervalMinutes: 5, now: now) == 180)

        // Synced 15 minutes ago, interval is 15 minutes -> due now (0s)
        let fifteenMinAgo = now.addingTimeInterval(-15 * 60)
        #expect(SharedStore.nextAutoRefreshDelay(lastSyncDate: fifteenMinAgo, intervalMinutes: 15, now: now) == 0)
    }

    @Test("KeychainSecretStore serializes concurrent vault mutations without losing keys")
    func concurrentVaultMutationsPreserveAllSecrets() async throws {
        final class ThreadSafeMockBackend: KeychainBackend, @unchecked Sendable {
            private let lock = NSLock()
            var items: [String: Data] = [:]

            func readItem(service: String, account: String, allowInteraction: Bool) -> KeychainReadOutcome {
                lock.lock()
                defer { lock.unlock() }
                if let data = items[account] { return .found(data) }
                return .notFound
            }

            func writeItem(service: String, account: String, data: Data) throws {
                // Brief yield to maximize race overlap if caller forgot to serialize read-modify-write.
                Thread.sleep(forTimeInterval: 0.002)
                lock.lock()
                items[account] = data
                lock.unlock()
            }

            func deleteItem(service: String, account: String) throws {
                lock.lock()
                items.removeValue(forKey: account)
                lock.unlock()
            }
        }

        let backend = ThreadSafeMockBackend()
        let store = KeychainSecretStore(service: "com.creditbar.concurrent", backend: backend)
        let pairs = (0..<16).map { idx in (UUID(), "secret-\(idx)") }

        try await withThrowingTaskGroup(of: Void.self) { group in
            for (id, secret) in pairs {
                group.addTask {
                    try store.saveSecret(secret, for: id)
                }
            }
            try await group.waitForAll()
        }

        // Verify both cached reads and fresh cold reads from the persisted vault contain every single secret.
        let coldStore = KeychainSecretStore(service: "com.creditbar.concurrent", backend: backend)
        for (id, expected) in pairs {
            #expect(store.loadSecretResult(for: id, allowInteraction: false) == .found(expected))
            #expect(coldStore.loadSecretResult(for: id, allowInteraction: false) == .found(expected))
        }
    }

    @Test("Parses threshold inputs safely and caps extreme runway estimates")
    func thresholdInputParsingAndRunwayCap() {
        #expect(BalanceFormatter.parseThresholdInput("") == (true, nil))
        #expect(BalanceFormatter.parseThresholdInput("   ") == (true, nil))
        #expect(BalanceFormatter.parseThresholdInput("$1,250.50") == (true, 1250.50))
        #expect(BalanceFormatter.parseThresholdInput("15%") == (true, 15.0))
        #expect(BalanceFormatter.parseThresholdInput("¥20") == (true, 20.0))
        #expect(BalanceFormatter.parseThresholdInput("abc") == (false, nil))
        #expect(BalanceFormatter.parseThresholdInput("-5") == (false, nil))
        #expect(BalanceFormatter.parseThresholdInput("NaN") == (false, nil))
        #expect(BalanceFormatter.parseThresholdInput("Infinity") == (false, nil))

        // Huge remaining / tiny burn rate must cap safely instead of trapping Int conversion
        #expect(SharedStore.estimatedDaysRemaining(remaining: 1e15, dailyBurnRate: 0.002) == 9999)
    }

    @Test("Backs up corrupt state file, decodes unknown future enums forgivingly, and isolates burn rate by currency")
    func corruptBackupForgivingDecodingAndCurrencyBurnRate() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CreditBarRecovery-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        // 1. Corrupt JSON triggers backup before returning empty state
        let stateURL = dir.appendingPathComponent("creditbar-state.json")
        try Data("{corrupt-json".utf8).write(to: stateURL)
        let store = SharedStore(fileURL: stateURL)
        let empty = store.loadState()
        #expect(empty.accounts.isEmpty)
        let backupURL = try #require(store.lastCorruptBackupURL)
        #expect(FileManager.default.fileExists(atPath: backupURL.path))
        #expect(try String(contentsOf: backupURL, encoding: .utf8) == "{corrupt-json")

        // 2. Unknown future enum values in preferences & one bad account item never wipe valid accounts
        let validAccount = TrackedAccount(
            displayName: "DeepSeek",
            presetID: "deepseek",
            endpointURL: "https://api.deepseek.com/user/balance"
        )
        let isoEncoder = JSONEncoder()
        isoEncoder.dateEncodingStrategy = .iso8601
        let validAccountJSON = String(data: try isoEncoder.encode(validAccount), encoding: .utf8)!
        let futureStateJSON = """
        {
          "accounts": [\(validAccountJSON), {"id": "not-a-uuid", "displayName": "Future Broken"}],
          "preferences": {
            "theme": "futureSepia",
            "menuBarLayoutStyle": "futureRibbon",
            "quotaMetricStyle": "futureMode",
            "popoverDensity": "ultra",
            "gaugeColorStyle": "neon"
          }
        }
        """
        try Data(futureStateJSON.utf8).write(to: stateURL)
        let recovered = SharedStore(fileURL: stateURL).loadState()
        #expect(recovered.accounts.count == 1)
        #expect(recovered.accounts.first?.displayName == "DeepSeek")
        #expect(recovered.preferences.theme == .system)
        #expect(recovered.preferences.menuBarLayoutStyle == .labeledTwoLine)

        // 3. Burn rate isolates currency switches (CNY -> USD)
        let now = Date()
        let accID = UUID()
        let mixedHistory = [
            BalanceHistoryPoint(accountID: accID, remaining: 100.0, currency: "CNY", timestamp: now.addingTimeInterval(-3 * 86_400)),
            BalanceHistoryPoint(accountID: accID, remaining: 12.0, currency: "USD", timestamp: now.addingTimeInterval(-2 * 86_400)),
            BalanceHistoryPoint(accountID: accID, remaining: 10.0, currency: "USD", timestamp: now)
        ]
        let usdRate = try #require(SharedStore.estimatedDailyBurnRate(for: accID, history: mixedHistory, windowDays: 7, now: now))
        // Dropped $2.00 over 2 days = $1.00/day (CNY 100.0 point must NOT create an $88/day spike!)
        #expect(abs(usdRate - 1.0) < 0.05)
    }

    @Test("KeychainSecretStore uses writeItem for routine saves, rebindItem on interactive unlock, and deletes while locked")
    func keychainAtomicWriteRebindAndLockedDelete() throws {
        final class TrackingBackend: KeychainBackend, @unchecked Sendable {
            private let lock = NSLock()
            var items: [String: Data] = [:]
            var requireInteractiveRead = false
            var writeCount = 0
            var rebindCount = 0

            func readItem(service: String, account: String, allowInteraction: Bool) -> KeychainReadOutcome {
                lock.lock()
                defer { lock.unlock() }
                guard let data = items[account] else { return .notFound }
                if requireInteractiveRead && !allowInteraction {
                    return .interactionRequired(errSecInteractionNotAllowed)
                }
                return .found(data)
            }

            func writeItem(service: String, account: String, data: Data) throws {
                lock.lock()
                writeCount += 1
                items[account] = data
                lock.unlock()
            }

            func rebindItem(service: String, account: String, data: Data) throws {
                lock.lock()
                rebindCount += 1
                requireInteractiveRead = false
                items[account] = data
                lock.unlock()
            }

            func deleteItem(service: String, account: String) throws {
                lock.lock()
                items.removeValue(forKey: account)
                lock.unlock()
            }
        }

        let backend = TrackingBackend()
        let id1 = UUID()
        let id2 = UUID()

        let writer = KeychainSecretStore(service: "com.creditbar.atomic", backend: backend)
        try writer.saveSecret("key-1", for: id1)
        try writer.saveSecret("key-2", for: id2)
        #expect(backend.writeCount == 2)
        #expect(backend.rebindCount == 0)

        // Simulate new build where vault is locked, then user deletes id1 -> unlocks, rebinds once, and removes id1 cleanly
        backend.requireInteractiveRead = true
        let relaunched = KeychainSecretStore(service: "com.creditbar.atomic", backend: backend)
        try relaunched.deleteSecret(for: id1)
        #expect(backend.rebindCount == 1)
        #expect(relaunched.loadSecretResult(for: id1, allowInteraction: false) == .notFound)
        #expect(relaunched.loadSecretResult(for: id2, allowInteraction: false) == .found("key-2"))
    }

    @Test("Never persists raw response previews or sensitive custom headers/bodies to disk or preset exports (A04)")
    func stripsSensitiveDataBeforePersistenceAndExport() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CreditBarPrivacy-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let rawMarker = "RAW_RESPONSE_SECRET_MARKER_991"
        let headerMarker = "CUSTOM_HEADER_SECRET_MARKER_992"
        let bodyMarker = "CUSTOM_BODY_SECRET_MARKER_993"

        let account = TrackedAccount(
            displayName: "Custom Secret API",
            presetID: "custom-json",
            method: .post,
            endpointURL: "https://api.example.com/v1/balance",
            extraHeaders: [
                "Accept": "application/json",
                "X-Internal-Token": headerMarker
            ],
            requestBody: #"{"secret":"\#(bodyMarker)"}"#
        )
        let snap = BalanceSnapshot(
            accountID: account.id,
            remaining: 42.0,
            currency: "USD",
            status: .ok,
            rawResponsePreview: #"{"balance":42,"token":"\#(rawMarker)"}"#
        )
        let customPreset = ProviderPreset(
            id: "custom-secret",
            name: "Custom Secret",
            category: "Custom",
            method: .post,
            endpointURL: "https://api.example.com/v1/balance",
            extraHeaders: ["Accept": "application/json", "X-Internal-Token": headerMarker],
            requestBody: #"{"secret":"\#(bodyMarker)"}"#,
            remainingPaths: ["balance"]
        )

        let stateURL = dir.appendingPathComponent("creditbar-state.json")
        let store = SharedStore(fileURL: stateURL)
        try store.saveState(SharedAppState(
            accounts: [account],
            snapshots: [account.id: snap],
            customPresets: [customPreset]
        ))

        let onDisk = try String(contentsOf: stateURL, encoding: .utf8)
        #expect(!onDisk.contains(rawMarker))
        #expect(!onDisk.contains(headerMarker))
        #expect(!onDisk.contains(bodyMarker))

        let exported = String(decoding: try PresetCatalog.encodePresets([customPreset]), as: UTF8.self)
        #expect(!exported.contains(headerMarker))
        #expect(!exported.contains(bodyMarker))

        // Sensitive URL query credentials (e.g. ?api_key=mockquery) must also be stripped from disk & export
        let queryMarker = "mockquery-\(UUID().uuidString)"
        let queryAccount = TrackedAccount(
            displayName: "QuerySecret",
            presetID: "custom-json",
            endpointURL: "https://wallet.invalid/balance?api_key=\(queryMarker)&format=json"
        )
        let queryPreset = ProviderPreset(
            id: "qa-query-preset",
            name: "QueryPreset",
            endpointURL: queryAccount.endpointURL
        )
        try store.saveState(SharedAppState(accounts: [queryAccount], customPresets: [queryPreset]))
        let queryDiskText = try String(contentsOf: stateURL, encoding: .utf8)
        let queryExportText = String(decoding: try PresetCatalog.encodePresets([queryPreset]), as: UTF8.self)
        #expect(!queryDiskText.contains(queryMarker))
        #expect(!queryExportText.contains(queryMarker))
        #expect(queryDiskText.contains("format=json"))
        let restoredURL = PresetCatalog.restoringSensitiveQueryItems(
            queryAccount.sensitiveRequestConfig.sensitiveQueryItems,
            into: PresetCatalog.sanitizedEndpointURLForPlaintext(queryAccount.endpointURL)
        )
        #expect(restoredURL.contains("api_key=\(queryMarker)"))
    }

    @Test("Protects Keychain vault from corrupt overwrites, failed ACL rebind loss, and failed last-item delete (A05, A06)")
    func keychainCorruptProtectionRebindRecoveryAndDeleteFailure() throws {
        final class FaultInjectingBackend: KeychainBackend, @unchecked Sendable {
            private let lock = NSLock()
            var items: [String: Data] = [:]
            var requireInteractiveForPrimary = false
            var failRebindAfterDelete = false
            var failVaultDelete = false
            var failBackupDelete = false

            func readItem(service: String, account: String, allowInteraction: Bool) -> KeychainReadOutcome {
                lock.lock()
                defer { lock.unlock() }
                guard let data = items[account] else { return .notFound }
                if account == KeychainSecretStore.vaultAccountKey && requireInteractiveForPrimary && !allowInteraction {
                    return .interactionRequired(errSecInteractionNotAllowed)
                }
                return .found(data)
            }

            func writeItem(service: String, account: String, data: Data) throws {
                lock.lock()
                items[account] = data
                lock.unlock()
            }

            func rebindItem(service: String, account: String, data: Data) throws {
                lock.lock()
                defer { lock.unlock() }
                if failRebindAfterDelete {
                    // Simulate SecItemDelete succeeding followed by SecItemAdd failing!
                    items.removeValue(forKey: account)
                    throw SecretStoreError.keychainFailure(errSecAuthFailed)
                }
                items[account] = data
                requireInteractiveForPrimary = false
            }

            func deleteItem(service: String, account: String) throws {
                lock.lock()
                defer { lock.unlock() }
                if failVaultDelete && account == KeychainSecretStore.vaultAccountKey {
                    throw SecretStoreError.keychainFailure(errSecAuthFailed)
                }
                if failBackupDelete && account == KeychainSecretStore.vaultBackupAccountKey {
                    throw SecretStoreError.keychainFailure(errSecAuthFailed)
                }
                items.removeValue(forKey: account)
            }
        }

        // 1. A05: Corrupt vault JSON must throw corruptVault and preserve original bytes untouched
        let corruptBackend = FaultInjectingBackend()
        let corruptBytes = Data("{corrupted-vault-bytes".utf8)
        corruptBackend.items[KeychainSecretStore.vaultAccountKey] = corruptBytes
        let corruptStore = KeychainSecretStore(service: "com.creditbar.corrupt", backend: corruptBackend)
        do {
            try corruptStore.saveSecret("new-secret", for: UUID())
            Issue.record("Expected SecretStoreError.corruptVault")
        } catch SecretStoreError.corruptVault {
            // Expected
        }
        #expect(corruptBackend.items[KeychainSecretStore.vaultAccountKey] == corruptBytes)

        // 2. A05: Rebind fails after deleting primary vault -> fresh KeychainSecretStore recovers keys from backup!
        let rebindBackend = FaultInjectingBackend()
        let keyID = UUID()
        let initialStore = KeychainSecretStore(service: "com.creditbar.rebind", backend: rebindBackend)
        try initialStore.saveSecret("precious-key", for: keyID)
        rebindBackend.requireInteractiveForPrimary = true
        rebindBackend.failRebindAfterDelete = true

        let unlockedStore = KeychainSecretStore(service: "com.creditbar.rebind", backend: rebindBackend)
        #expect(unlockedStore.loadSecretResult(for: keyID, allowInteraction: true) == .found("precious-key"))
        // Primary was deleted by the failed rebind, yet a brand-new cold store must still recover the key!
        #expect(rebindBackend.items[KeychainSecretStore.vaultAccountKey] == nil)
        let recoveredStore = KeychainSecretStore(service: "com.creditbar.rebind", backend: rebindBackend)
        #expect(recoveredStore.loadSecretResult(for: keyID, allowInteraction: false) == .found("precious-key"))

        // 3. A06: Failing to delete the last vault item throws and keeps cache consistent with storage
        let deleteFailBackend = FaultInjectingBackend()
        let onlyID = UUID()
        let delStore = KeychainSecretStore(service: "com.creditbar.deletefail", backend: deleteFailBackend)
        try delStore.saveSecret("only-secret", for: onlyID)
        deleteFailBackend.failVaultDelete = true
        do {
            try delStore.deleteSecret(for: onlyID)
            Issue.record("Expected deleteSecret to throw when backend refuses deleting the last vault item")
        } catch SecretStoreError.keychainFailure {
            // Expected
        }
        #expect(delStore.loadSecretResult(for: onlyID, allowInteraction: false) == .found("only-secret"))

        // 4. A05/A06: Even if deleting the leftover rebind backup fails, deleting all keys must NEVER resurrect them on cold read
        let backupStickyBackend = FaultInjectingBackend()
        let idA = UUID()
        let idB = UUID()
        let stickyInit = KeychainSecretStore(service: "com.creditbar.sticky", backend: backupStickyBackend)
        try stickyInit.saveSecret("synthetic-a", for: idA)
        try stickyInit.saveSecret("synthetic-b", for: idB)
        backupStickyBackend.requireInteractiveForPrimary = true
        backupStickyBackend.failRebindAfterDelete = true
        _ = KeychainSecretStore(service: "com.creditbar.sticky", backend: backupStickyBackend).loadSecret(for: idA)
        backupStickyBackend.requireInteractiveForPrimary = false
        backupStickyBackend.failBackupDelete = true

        let coldRecovered = KeychainSecretStore(service: "com.creditbar.sticky", backend: backupStickyBackend)
        #expect(coldRecovered.loadSecret(for: idA) == "synthetic-a")
        #expect(coldRecovered.loadSecret(for: idB) == "synthetic-b")
        try coldRecovered.deleteSecret(for: idA)
        try coldRecovered.deleteSecret(for: idB)

        let afterDeletes = KeychainSecretStore(service: "com.creditbar.sticky", backend: backupStickyBackend)
        #expect(afterDeletes.loadSecret(for: idA) == nil)
        #expect(afterDeletes.loadSecret(for: idB) == nil)
    }

    @Test("Preserves full 7-day history span across 673 15-min polls and records currency switches immediately (B03)")
    func tieredHistoryRetentionAndCurrencyDedup() throws {
        let accountID = UUID()
        let start = Date(timeIntervalSince1970: 1_770_000_000)
        var history: [BalanceHistoryPoint] = []

        for step in 0...672 {
            let ts = start.addingTimeInterval(Double(step) * 900.0)
            let snap = BalanceSnapshot(
                accountID: accountID,
                remaining: 50.0,
                currency: "USD",
                status: .ok,
                fetchedAt: ts
            )
            history = SharedStore.appendingHistory(from: snap, into: history, minimumInterval: 600, retentionDays: 30)
        }

        let first = try #require(history.first)
        let last = try #require(history.last)
        #expect(history.count <= 500)
        // Must cover virtually the entire 7-day span (604,800s) rather than truncating to 5.2 days!
        let spanDays = last.timestamp.timeIntervalSince(first.timestamp) / 86_400.0
        #expect(spanDays >= 6.9)

        // Switching USD 50.0 -> CNY 50.0 within 60 seconds must NOT be skipped by numeric deduplication
        let cnySnap = BalanceSnapshot(
            accountID: accountID,
            remaining: 50.0,
            currency: "CNY",
            status: .ok,
            fetchedAt: last.timestamp.addingTimeInterval(60)
        )
        let afterSwitch = SharedStore.appendingHistory(from: cnySnap, into: history, minimumInterval: 600, retentionDays: 30)
        #expect(afterSwitch.last?.currency == "CNY")
    }
}
