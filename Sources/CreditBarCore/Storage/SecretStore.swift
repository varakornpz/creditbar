import Foundation
import LocalAuthentication
import Security

public enum SecretStoreError: LocalizedError, Sendable {
    case encodingFailed
    case corruptVault
    case keychainFailure(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "Unable to encode secret as UTF-8."
        case .corruptVault:
            return "Stored Keychain vault could not be decoded and was left untouched to prevent data loss."
        case .keychainFailure(let status):
            if let message = SecCopyErrorMessageString(status, nil) as String? {
                return "Keychain error (\(status)): \(message)"
            }
            return "Keychain error (\(status))."
        }
    }
}

/// Outcome of loading a secret from storage, distinguishing missing items from macOS Keychain ACL prompts.
public enum SecretLoadResult: Equatable, Sendable {
    case found(String)
    case notFound
    case interactionRequired(OSStatus)

    public var value: String? {
        if case .found(let secret) = self { return secret }
        return nil
    }

    public var requiresInteraction: Bool {
        if case .interactionRequired = self { return true }
        return false
    }
}

public protocol SecretStoreProtocol: Sendable {
    func saveSecret(_ value: String, for accountID: UUID) throws
    func loadSecret(for accountID: UUID) -> String?
    func loadSecretResult(for accountID: UUID, allowInteraction: Bool) -> SecretLoadResult
    func deleteSecret(for accountID: UUID) throws
    /// Interactively unlocks the secret vault (and migrates any legacy per-account items)
    /// in a single coordinated pass. Returns any account IDs that remain locked (e.g. if denied).
    func unlockAll(knownAccountIDs: [UUID]) -> Set<UUID>
}

public extension SecretStoreProtocol {
    func loadSecret(for accountID: UUID) -> String? {
        loadSecretResult(for: accountID, allowInteraction: true).value
    }

    func unlockAll(knownAccountIDs: [UUID]) -> Set<UUID> {
        var stillLocked: Set<UUID> = []
        for id in knownAccountIDs {
            if loadSecretResult(for: id, allowInteraction: true).requiresInteraction {
                stillLocked.insert(id)
            }
        }
        return stillLocked
    }
}

/// Low-level raw Keychain item read outcome used by `KeychainSecretStore` and unit tests.
public enum KeychainReadOutcome: Equatable, Sendable {
    case found(Data)
    case notFound
    case interactionRequired(OSStatus)
}

/// Abstraction over macOS Security.framework item I/O so vault storage and legacy migration
/// can be verified deterministically in unit tests without modifying the host Keychain.
public protocol KeychainBackend: Sendable {
    func readItem(service: String, account: String, allowInteraction: Bool) -> KeychainReadOutcome
    func writeItem(service: String, account: String, data: Data) throws
    func rebindItem(service: String, account: String, data: Data) throws
    func deleteItem(service: String, account: String) throws
}

public extension KeychainBackend {
    func rebindItem(service: String, account: String, data: Data) throws {
        try writeItem(service: service, account: account, data: data)
    }
}

public final class SystemKeychainBackend: KeychainBackend, Sendable {
    public init() {}

    public func readItem(service: String, account: String, allowInteraction: Bool) -> KeychainReadOutcome {
        let silentContext = LAContext()
        silentContext.interactionNotAllowed = true
        let silentQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationContext as String: silentContext
        ]

        var silentResult: AnyObject?
        let silentStatus = SecItemCopyMatching(silentQuery as CFDictionary, &silentResult)
        if silentStatus == errSecSuccess, let data = silentResult as? Data {
            return .found(data)
        }
        if silentStatus == errSecItemNotFound {
            return .notFound
        }
        if !allowInteraction {
            return .interactionRequired(silentStatus)
        }

        let interactiveQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var interactiveResult: AnyObject?
        let interactiveStatus = SecItemCopyMatching(interactiveQuery as CFDictionary, &interactiveResult)
        if interactiveStatus == errSecSuccess, let data = interactiveResult as? Data {
            return .found(data)
        }
        if interactiveStatus == errSecItemNotFound {
            return .notFound
        }
        return .interactionRequired(interactiveStatus)
    }

    public func writeItem(service: String, account: String, data: Data) throws {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        // Atomic in-place update first so routine writes and OAuth refreshes never risk deleting
        // the consolidated vault if adding fails or the process terminates mid-write.
        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data
        ]
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }

        if updateStatus == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            if addStatus == errSecSuccess {
                return
            }
            if addStatus == errSecDuplicateItem {
                let retryStatus = SecItemUpdate(baseQuery as CFDictionary, attributesToUpdate as CFDictionary)
                if retryStatus == errSecSuccess {
                    return
                }
                throw SecretStoreError.keychainFailure(retryStatus)
            }
            throw SecretStoreError.keychainFailure(addStatus)
        }

        throw SecretStoreError.keychainFailure(updateStatus)
    }

    public func rebindItem(service: String, account: String, data: Data) throws {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]

        // Explicit one-time ACL rebind after interactive unlock on a newly built binary.
        let deleteStatus = SecItemDelete(baseQuery as CFDictionary)
        if deleteStatus == errSecSuccess || deleteStatus == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            if addStatus == errSecSuccess {
                return
            }
            if addStatus != errSecDuplicateItem {
                throw SecretStoreError.keychainFailure(addStatus)
            }
        }

        try writeItem(service: service, account: account, data: data)
    }

    public func deleteItem(service: String, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecretStoreError.keychainFailure(status)
        }
    }
}

/// Native macOS Keychain storage for API keys and OAuth tokens.
///
/// All secrets are consolidated into **one** Keychain vault item (`creditbar-vault-v1`) so macOS
/// asks for your login password at most **once** after an app update — even with many providers.
/// Legacy per-account Keychain items are transparently migrated into the single vault on read/unlock.
public final class KeychainSecretStore: SecretStoreProtocol, @unchecked Sendable {
    public static let vaultAccountKey = "creditbar-vault-v1"
    public static let vaultBackupAccountKey = "creditbar-vault-v1.rebind-backup"

    private let service: String
    private let backend: KeychainBackend
    /// Protects fast in-memory `vaultCache` and `didRebindVaultACL` reads/writes (never held across Keychain prompts).
    private let cacheLock = NSLock()
    /// Serializes vault read-modify-write transactions so concurrent OAuth token refreshes never clobber each other.
    private let mutationLock = NSRecursiveLock()
    /// Loaded vault dictionary (`[accountUUIDString: secret]`), cached for the app session.
    private var vaultCache: [String: String]?
    /// Tracks whether we already rebound the single vault ACL to this binary during this session.
    private var didRebindVaultACL: Bool = false

    public init(
        service: String = "com.creditbar.apikeys",
        backend: KeychainBackend = SystemKeychainBackend()
    ) {
        self.service = service
        self.backend = backend
    }

    public func saveSecret(_ value: String, for accountID: UUID) throws {
        mutationLock.lock()
        defer { mutationLock.unlock() }
        var vault = try ensureVaultLoadedForMutation()
        vault[accountID.uuidString] = value
        try persistVaultLocked(vault)
        // Clean up any legacy per-account Keychain item now that the single vault holds this key.
        try? backend.deleteItem(service: service, account: accountID.uuidString)
    }

    public func loadSecretResult(for accountID: UUID, allowInteraction: Bool) -> SecretLoadResult {
        if let cached = cachedSecret(for: accountID) {
            return .found(cached)
        }

        // 1. Load the consolidated vault item (non-interactively first; interactively if allowed).
        switch loadVaultIfNeeded(allowInteraction: allowInteraction) {
        case .loaded(let vault):
            if let secret = vault[accountID.uuidString] {
                return .found(secret)
            }
            // 2. Seamless legacy migration: check if an older build stored a per-account item.
            switch backend.readItem(service: service, account: accountID.uuidString, allowInteraction: allowInteraction) {
            case .found(let legacyData):
                guard let legacySecret = String(data: legacyData, encoding: .utf8) else {
                    return .notFound
                }
                mutationLock.lock()
                var merged = getVaultCache() ?? vault
                merged[accountID.uuidString] = legacySecret
                let persisted = (try? persistVaultLocked(merged)) != nil
                if !persisted {
                    setVaultCache(merged)
                }
                mutationLock.unlock()
                if persisted {
                    try? backend.deleteItem(service: service, account: accountID.uuidString)
                }
                return .found(legacySecret)
            case .notFound:
                return .notFound
            case .interactionRequired(let status):
                return .interactionRequired(status)
            }
        case .interactionRequired(let status):
            return .interactionRequired(status)
        case .corrupt:
            return .notFound
        }
    }

    public func unlockAll(knownAccountIDs: [UUID]) -> Set<UUID> {
        // 1. Unlock the single consolidated vault first (at most 1 macOS password dialog).
        let vault: [String: String]
        switch loadVaultIfNeeded(allowInteraction: true) {
        case .loaded(let loaded):
            vault = loaded
        case .interactionRequired, .corrupt:
            // User denied unlocking or vault is unreadable — don't spam additional prompts.
            return Set(knownAccountIDs)
        }

        // 2. Fold any remaining legacy per-account items into the single vault so future updates
        // will never trigger per-account Keychain prompts again.
        var migratedPairs: [(UUID, String)] = []
        var stillLocked: Set<UUID> = []

        for id in knownAccountIDs where vault[id.uuidString] == nil {
            switch backend.readItem(service: service, account: id.uuidString, allowInteraction: false) {
            case .notFound:
                continue
            case .found(let data):
                if let secret = String(data: data, encoding: .utf8) {
                    migratedPairs.append((id, secret))
                }
            case .interactionRequired:
                switch backend.readItem(service: service, account: id.uuidString, allowInteraction: true) {
                case .found(let data):
                    if let secret = String(data: data, encoding: .utf8) {
                        migratedPairs.append((id, secret))
                    }
                case .notFound:
                    continue
                case .interactionRequired:
                    stillLocked.insert(id)
                }
            }
        }

        if !migratedPairs.isEmpty {
            mutationLock.lock()
            var merged = getVaultCache() ?? vault
            for (id, secret) in migratedPairs {
                merged[id.uuidString] = secret
            }
            let persisted = (try? persistVaultLocked(merged)) != nil
            if !persisted {
                setVaultCache(merged)
            }
            mutationLock.unlock()

            if persisted {
                for (id, _) in migratedPairs {
                    try? backend.deleteItem(service: service, account: id.uuidString)
                }
            }
        }

        return stillLocked
    }

    public func deleteSecret(for accountID: UUID) throws {
        mutationLock.lock()
        defer { mutationLock.unlock() }
        // Try silent load first, then interactive unlock if locked so user-initiated provider removal
        // actually purges the credential from the consolidated vault instead of leaving it orphaned.
        let vaultOutcome: VaultLoadOutcome
        switch loadVaultIfNeeded(allowInteraction: false) {
        case .loaded(let loaded):
            vaultOutcome = .loaded(loaded)
        case .interactionRequired:
            vaultOutcome = loadVaultIfNeeded(allowInteraction: true)
        case .corrupt:
            throw SecretStoreError.corruptVault
        }

        switch vaultOutcome {
        case .loaded(var vault):
            if vault.removeValue(forKey: accountID.uuidString) != nil {
                if vault.isEmpty {
                    // Delete backup first when present; if Keychain refuses backup deletion, overwrite
                    // both slots with an authoritative empty vault so deleted secrets can never resurrect
                    // on a subsequent cold read. If no backup blocks us, delete the primary item before
                    // clearing the in-memory cache so UI/cache stay consistent on delete denial.
                    let emptyData = Data("{}".utf8)
                    do {
                        try backend.deleteItem(service: service, account: Self.vaultBackupAccountKey)
                        try backend.deleteItem(service: service, account: Self.vaultAccountKey)
                    } catch {
                        // Distinguish backup-delete failure from primary-delete failure:
                        let backupPresent: Bool
                        switch backend.readItem(service: service, account: Self.vaultBackupAccountKey, allowInteraction: false) {
                        case .found, .interactionRequired:
                            backupPresent = true
                        case .notFound:
                            backupPresent = false
                        }
                        if backupPresent {
                            try? backend.writeItem(service: service, account: Self.vaultBackupAccountKey, data: emptyData)
                            try backend.writeItem(service: service, account: Self.vaultAccountKey, data: emptyData)
                        } else {
                            throw error
                        }
                    }
                    setVaultCache([:])
                } else {
                    try persistVaultLocked(vault)
                }
            }
        case .interactionRequired(let status):
            throw SecretStoreError.keychainFailure(status)
        case .corrupt:
            throw SecretStoreError.corruptVault
        }

        try backend.deleteItem(service: service, account: accountID.uuidString)
    }

    // MARK: - Internal Vault Helpers

    private enum VaultLoadOutcome {
        case loaded([String: String])
        case interactionRequired(OSStatus)
        case corrupt
    }

    private func loadVaultIfNeeded(allowInteraction: Bool) -> VaultLoadOutcome {
        if let cached = getVaultCache() {
            return .loaded(cached)
        }

        // Always try non-interactive first so we know whether an interactive prompt was needed.
        let silentOutcome = backend.readItem(
            service: service,
            account: Self.vaultAccountKey,
            allowInteraction: false
        )
        switch silentOutcome {
        case .found(let data):
            guard let decoded = decodeVault(data) else {
                return .corrupt
            }
            setVaultCacheIfNil(decoded)
            return .loaded(getVaultCache() ?? decoded)
        case .notFound:
            if let recovered = recoverFromRebindBackup(allowInteraction: allowInteraction) {
                return recovered
            }
            setVaultCacheIfNil([:])
            return .loaded(getVaultCache() ?? [:])
        case .interactionRequired(let status):
            guard allowInteraction else {
                return .interactionRequired(status)
            }
        }

        let interactiveOutcome = backend.readItem(
            service: service,
            account: Self.vaultAccountKey,
            allowInteraction: true
        )
        switch interactiveOutcome {
        case .found(let data):
            guard let decoded = decodeVault(data) else {
                return .corrupt
            }
            setVaultCacheIfNil(decoded)
            rebindVaultACLOnce()
            return .loaded(getVaultCache() ?? decoded)
        case .notFound:
            if let recovered = recoverFromRebindBackup(allowInteraction: allowInteraction) {
                return recovered
            }
            setVaultCacheIfNil([:])
            return .loaded(getVaultCache() ?? [:])
        case .interactionRequired(let status):
            return .interactionRequired(status)
        }
    }

    /// Recovers the vault if a previous ACL rebind failed between deleting the old primary item
    /// and writing the new primary item.
    private func recoverFromRebindBackup(allowInteraction: Bool) -> VaultLoadOutcome? {
        switch backend.readItem(service: service, account: Self.vaultBackupAccountKey, allowInteraction: allowInteraction) {
        case .found(let data):
            guard let decoded = decodeVault(data) else {
                return .corrupt
            }
            setVaultCacheIfNil(decoded)
            // Attempt to restore primary item cleanly so normal reads succeed without fallback.
            if (try? backend.writeItem(service: service, account: Self.vaultAccountKey, data: data)) != nil {
                try? backend.deleteItem(service: service, account: Self.vaultBackupAccountKey)
            }
            return .loaded(getVaultCache() ?? decoded)
        case .notFound:
            return nil
        case .interactionRequired(let status):
            return .interactionRequired(status)
        }
    }

    private func ensureVaultLoadedForMutation() throws -> [String: String] {
        if let cached = getVaultCache() {
            return cached
        }
        switch loadVaultIfNeeded(allowInteraction: true) {
        case .loaded(let vault):
            return vault
        case .interactionRequired(let status):
            // Never overwrite an existing locked vault with partial data.
            throw SecretStoreError.keychainFailure(status)
        case .corrupt:
            // Never overwrite an unreadable vault with a fresh empty dictionary.
            throw SecretStoreError.corruptVault
        }
    }

    private func persistVaultLocked(_ vault: [String: String], rebindACL: Bool = false) throws {
        guard let data = try? JSONEncoder().encode(vault) else {
            throw SecretStoreError.encodingFailed
        }
        if rebindACL {
            // Two-phase safe rebind: write backup first under the current binary's ACL so even if
            // rebindItem deletes the primary item and fails to re-add it, no keys are lost.
            try backend.writeItem(service: service, account: Self.vaultBackupAccountKey, data: data)
            try backend.rebindItem(service: service, account: Self.vaultAccountKey, data: data)
            if (try? backend.deleteItem(service: service, account: Self.vaultBackupAccountKey)) == nil {
                try? backend.writeItem(service: service, account: Self.vaultBackupAccountKey, data: data)
            }
        } else {
            try backend.writeItem(service: service, account: Self.vaultAccountKey, data: data)
            if (try? backend.deleteItem(service: service, account: Self.vaultBackupAccountKey)) == nil {
                try? backend.writeItem(service: service, account: Self.vaultBackupAccountKey, data: data)
            }
        }
        cacheLock.lock()
        vaultCache = vault
        if rebindACL {
            didRebindVaultACL = true
        }
        cacheLock.unlock()
    }

    private func rebindVaultACLOnce() {
        mutationLock.lock()
        defer { mutationLock.unlock() }
        cacheLock.lock()
        let alreadyRebound = didRebindVaultACL
        let currentVault = vaultCache
        cacheLock.unlock()
        guard !alreadyRebound, let currentVault else { return }

        if (try? persistVaultLocked(currentVault, rebindACL: true)) == nil {
            // Non-fatal: keep backup item intact on Keychain so a fresh launch recovers cleanly.
        }
    }

    private func decodeVault(_ data: Data) -> [String: String]? {
        guard !data.isEmpty else { return [:] }
        return try? JSONDecoder().decode([String: String].self, from: data)
    }

    private func cachedSecret(for accountID: UUID) -> String? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return vaultCache?[accountID.uuidString]
    }

    private func getVaultCache() -> [String: String]? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return vaultCache
    }

    private func setVaultCache(_ vault: [String: String]) {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        vaultCache = vault
    }

    private func setVaultCacheIfNil(_ vault: [String: String]) {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        if vaultCache == nil {
            vaultCache = vault
        }
    }
}

/// Thread-safe in-memory secret store used for unit testing and SwiftUI previews.
public final class InMemorySecretStore: SecretStoreProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [UUID: String] = [:]
    private var lockedIDs: Set<UUID> = []

    public init(initial: [UUID: String] = [:], lockedIDs: Set<UUID> = []) {
        self.storage = initial
        self.lockedIDs = lockedIDs
    }

    public func saveSecret(_ value: String, for accountID: UUID) throws {
        lock.lock()
        defer { lock.unlock() }
        storage[accountID] = value
        lockedIDs.remove(accountID)
    }

    public func loadSecretResult(for accountID: UUID, allowInteraction: Bool) -> SecretLoadResult {
        lock.lock()
        defer { lock.unlock() }
        if lockedIDs.contains(accountID) {
            if !allowInteraction {
                return .interactionRequired(errSecInteractionNotAllowed)
            }
            lockedIDs.remove(accountID)
        }
        if let value = storage[accountID] {
            return .found(value)
        }
        return .notFound
    }

    public func deleteSecret(for accountID: UUID) throws {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: accountID)
        lockedIDs.remove(accountID)
    }
}
