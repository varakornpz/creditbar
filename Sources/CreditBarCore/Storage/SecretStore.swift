import Foundation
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

public protocol SecretStoreProtocol: Sendable {
    func saveSecret(_ value: String, for accountID: UUID) throws
    func loadSecret(for accountID: UUID) -> String?
    func deleteSecret(for accountID: UUID) throws
}

/// Native macOS Keychain storage for API keys. Keys never touch disk in plaintext JSON.
public final class KeychainSecretStore: SecretStoreProtocol, @unchecked Sendable {
    private let service: String

    public init(service: String = "com.creditbar.apikeys") {
        self.service = service
    }

    public func saveSecret(_ value: String, for accountID: UUID) throws {
        guard let data = value.data(using: .utf8) else {
            throw SecretStoreError.encodingFailed
        }

        let accountKey = accountID.uuidString
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountKey
        ]

        let attributesToUpdate: [String: Any] = [
            kSecValueData as String: data
        ]

        let updateStatus = SecItemUpdate(query as CFDictionary, attributesToUpdate as CFDictionary)
        if updateStatus == errSecSuccess {
            return
        }

        if updateStatus == errSecItemNotFound {
            var addQuery = query
            addQuery[kSecValueData as String] = data
            addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw SecretStoreError.keychainFailure(addStatus)
            }
            return
        }

        throw SecretStoreError.keychainFailure(updateStatus)
    }

    public func loadSecret(for accountID: UUID) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: accountID.uuidString,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }
        return String(data: data, encoding: .utf8)
    }

    public func deleteSecret(for accountID: UUID) throws {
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
}

/// Thread-safe in-memory secret store used for unit testing and SwiftUI previews.
public final class InMemorySecretStore: SecretStoreProtocol, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [UUID: String] = [:]

    public init(initial: [UUID: String] = [:]) {
        self.storage = initial
    }

    public func saveSecret(_ value: String, for accountID: UUID) throws {
        lock.lock()
        defer { lock.unlock() }
        storage[accountID] = value
    }

    public func loadSecret(for accountID: UUID) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return storage[accountID]
    }

    public func deleteSecret(for accountID: UUID) throws {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: accountID)
    }
}
