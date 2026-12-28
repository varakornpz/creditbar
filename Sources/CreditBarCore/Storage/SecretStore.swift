import Foundation
import LocalAuthentication
import Security

public enum SecretStoreError: LocalizedError, Sendable {
    case encodingFailed
    case keychainFailure(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .encodingFailed:
            return "Unable to encode secret as UTF-8."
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
}

public extension SecretStoreProtocol {
    func loadSecret(for accountID: UUID) -> String? {
        loadSecretResult(for: accountID, allowInteraction: true).value
    }
}

/// Native macOS Keychain storage for API keys and OAuth tokens.
/// Keys never touch disk in plaintext JSON. Uses a session memory cache and non-interactive probes
/// so background refreshes never surprise the user with a macOS password prompt, and rebinds
/// newly authorized items to the current build so Refresh does not re-prompt repeatedly.
public final class KeychainSecretStore: SecretStoreProtocol, @unchecked Sendable {
    private let service: String
    private let cacheLock = NSLock()
    private var memoryCache: [UUID: String] = [:]

    public init(service: String = "com.creditbar.apikeys") {
        self.service = service
    }

    public func saveSecret(_ value: String, for accountID: UUID) throws {
        guard let data = value.data(using: .utf8) else {
            throw SecretStoreError.encodingFailed
        }

        let accountKey = accountID.uuidString
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountKey
        ]

        // Delete + add so updating a key from a newer build cleanly binds the Keychain ACL
        // to the currently running binary instead of preserving a stale build's ACL.
        let deleteStatus = SecItemDelete(baseQuery as CFDictionary)
        if deleteStatus == errSecSuccess || deleteStatus == errSecItemNotFound {
            var addQuery = baseQuery
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            if addStatus == errSecSuccess {
                setCached(value, for: accountID)
                return
            }
            throw SecretStoreError.keychainFailure(addStatus)
        }

        // Fallback to in-place update if deletion was rejected
        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data
        ]
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            setCached(value, for: accountID)
            return
        }
        throw SecretStoreError.keychainFailure(updateStatus)
    }

    public func loadSecretResult(for accountID: UUID, allowInteraction: Bool) -> SecretLoadResult {
        if let cached = getCached(for: accountID) {
            return .found(cached)
        }

        // 1. Always probe non-interactively first so unlocked items succeed silently
        // without risking a surprise password dialog.
        let silentContext = LAContext()
        silentContext.interactionNotAllowed = true
        let silentQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountID.uuidString,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
            kSecUseAuthenticationContext as String: silentContext
        ]

        var silentResult: AnyObject?
        let silentStatus = SecItemCopyMatching(silentQuery as CFDictionary, &silentResult)
        if silentStatus == errSecSuccess,
           let data = silentResult as? Data,
           let secret = String(data: data, encoding: .utf8) {
            setCached(secret, for: accountID)
            return .found(secret)
        }
        if silentStatus == errSecItemNotFound {
            return .notFound
        }
        if !allowInteraction {
            return .interactionRequired(silentStatus)
        }

        // 2. Explicit user-initiated unlock: allow macOS Keychain authorization prompt once,
        // cache in memory for the session, and rebind the item to this binary's ACL so
        // subsequent refreshes and relaunches of this build won't prompt again.
        let interactiveQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountID.uuidString,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var interactiveResult: AnyObject?
        let interactiveStatus = SecItemCopyMatching(interactiveQuery as CFDictionary, &interactiveResult)
        if interactiveStatus == errSecSuccess,
           let data = interactiveResult as? Data,
           let secret = String(data: data, encoding: .utf8) {
            setCached(secret, for: accountID)
            rebindToCurrentBinary(data: data, for: accountID)
            return .found(secret)
        }
        if interactiveStatus == errSecItemNotFound {
            return .notFound
        }
        return .interactionRequired(interactiveStatus)
    }

    public func deleteSecret(for accountID: UUID) throws {
        clearCached(for: accountID)
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountID.uuidString
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecretStoreError.keychainFailure(status)
        }
    }

    private func rebindToCurrentBinary(data: Data, for accountID: UUID) {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountID.uuidString
        ]
        guard SecItemDelete(baseQuery as CFDictionary) == errSecSuccess else { return }
        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        _ = SecItemAdd(addQuery as CFDictionary, nil)
    }

    private func getCached(for accountID: UUID) -> String? {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        return memoryCache[accountID]
    }

    private func setCached(_ value: String, for accountID: UUID) {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        memoryCache[accountID] = value
    }

    private func clearCached(for accountID: UUID) {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        memoryCache.removeValue(forKey: accountID)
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
