import Foundation
import SQLite3
import Darwin

/// Represents a subscription credential automatically discovered from a local CLI or desktop app on macOS.
public struct DetectedSubscription: Identifiable, Hashable, Sendable {
    public var id: String { provider.rawValue }
    public var provider: SubscriptionProvider
    public var sourceDescription: String
    public var accountLabel: String?
    public var tokenBundle: SubscriptionTokenBundle

    public init(
        provider: SubscriptionProvider,
        sourceDescription: String,
        accountLabel: String?,
        tokenBundle: SubscriptionTokenBundle
    ) {
        self.provider = provider
        self.sourceDescription = sourceDescription
        self.accountLabel = accountLabel
        self.tokenBundle = tokenBundle
    }
}

/// Scans standard local CLI/app credential locations on macOS in read-only mode
/// (no network requests, no Keychain popups during passive scanning).
public enum LocalCredentialDetector {

    /// Scans all supported subscription providers on the local Mac.
    public static func detectAll(
        homeDirectory: URL? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> [DetectedSubscription] {
        let home = homeDirectory ?? realHomeDirectoryURL()
        return SubscriptionProvider.allCases.compactMap { provider in
            detect(provider: provider, homeDirectory: home, environment: environment)
        }
    }

    /// Attempts to read local credentials for one subscription provider.
    public static func detect(
        provider: SubscriptionProvider,
        homeDirectory: URL? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> DetectedSubscription? {
        let home = homeDirectory ?? realHomeDirectoryURL()
        switch provider {
        case .chatgpt:
            return detectChatGPTCodex(home: home, environment: environment)
        case .claude:
            return detectClaudeCode(home: home)
        case .cursor:
            return detectCursorApp(home: home)
        case .copilot:
            return detectGitHubCopilot(home: home)
        }
    }

    // MARK: - ChatGPT / Codex CLI (`~/.codex/auth.json`)

    public static func parseCodexAuthData(_ data: Data) -> SubscriptionTokenBundle? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let tokens = root["tokens"] as? [String: Any],
              let accessToken = firstNonEmptyString(tokens["access_token"], tokens["accessToken"]) else {
            return nil
        }
        let refreshToken = firstNonEmptyString(tokens["refresh_token"], tokens["refreshToken"])
        let idToken = firstNonEmptyString(tokens["id_token"], tokens["idToken"])
        var accountID = firstNonEmptyString(tokens["account_id"], tokens["accountId"])

        let accessPayload = decodeJWTPayload(accessToken)
        if accountID == nil,
           let authClaim = accessPayload?["https://api.openai.com/auth"] as? [String: Any] {
            accountID = firstNonEmptyString(authClaim["chatgpt_account_id"])
        }

        let email = idToken.flatMap(decodeJWTPayload)?["email"] as? String
            ?? accessPayload?["email"] as? String
        let expiresAt = jwtExpiry(accessToken)

        return SubscriptionTokenBundle(
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiresAt: expiresAt,
            accountID: accountID,
            accountLabel: email
        )
    }

    private static func detectChatGPTCodex(home: URL, environment: [String: String]) -> DetectedSubscription? {
        let codexDir: URL
        if let customHome = environment["CODEX_HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !customHome.isEmpty {
            codexDir = URL(fileURLWithPath: (customHome as NSString).expandingTildeInPath, isDirectory: true)
        } else {
            codexDir = home.appendingPathComponent(".codex", isDirectory: true)
        }
        let authURL = codexDir.appendingPathComponent("auth.json")
        guard let data = try? Data(contentsOf: authURL),
              let bundle = parseCodexAuthData(data) else {
            return nil
        }
        return DetectedSubscription(
            provider: .chatgpt,
            sourceDescription: "~/.codex/auth.json",
            accountLabel: bundle.accountLabel,
            tokenBundle: bundle
        )
    }

    // MARK: - Claude Code (`~/.claude/.credentials.json`)

    public static func parseClaudeCredentialsData(_ data: Data) -> SubscriptionTokenBundle? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let oauth = root["claudeAiOauth"] as? [String: Any],
              let accessToken = firstNonEmptyString(oauth["accessToken"], oauth["access_token"]) else {
            return nil
        }
        let refreshToken = firstNonEmptyString(oauth["refreshToken"], oauth["refresh_token"])
        let expiresAt = SubscriptionUsageParser.parseFlexibleDate(oauth["expiresAt"] ?? oauth["expires_at"])
        let subType = firstNonEmptyString(oauth["subscriptionType"], oauth["subscription_type"])

        return SubscriptionTokenBundle(
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiresAt: expiresAt,
            accountID: nil,
            accountLabel: subType.map { "Claude \($0.capitalized)" }
        )
    }

    private static func detectClaudeCode(home: URL) -> DetectedSubscription? {
        let candidates = [
            home.appendingPathComponent(".claude/.credentials.json"),
            home.appendingPathComponent(".config/claude/.credentials.json")
        ]
        for url in candidates {
            if let data = try? Data(contentsOf: url),
               let bundle = parseClaudeCredentialsData(data) {
                return DetectedSubscription(
                    provider: .claude,
                    sourceDescription: "~/.claude/.credentials.json",
                    accountLabel: bundle.accountLabel,
                    tokenBundle: bundle
                )
            }
        }
        return nil
    }

    // MARK: - Cursor Desktop (`~/Library/Application Support/Cursor/User/globalStorage/state.vscdb`)

    private static func detectCursorApp(home: URL) -> DetectedSubscription? {
        let dbURL = home.appendingPathComponent(
            "Library/Application Support/Cursor/User/globalStorage/state.vscdb",
            isDirectory: false
        )
        guard FileManager.default.fileExists(atPath: dbURL.path) else { return nil }

        let values = readCursorSQLiteKeys(
            dbPath: dbURL.path,
            keys: ["cursorAuth/accessToken", "cursorAuth/refreshToken", "cursorAuth/cachedEmail"]
        )
        guard let accessToken = firstNonEmptyString(values["cursorAuth/accessToken"]) else {
            return nil
        }
        let refreshToken = firstNonEmptyString(values["cursorAuth/refreshToken"])
        let email = firstNonEmptyString(values["cursorAuth/cachedEmail"])
        let expiresAt = jwtExpiry(accessToken)

        let bundle = SubscriptionTokenBundle(
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiresAt: expiresAt,
            accountID: cursorUserID(from: accessToken),
            accountLabel: email
        )
        return DetectedSubscription(
            provider: .cursor,
            sourceDescription: "Cursor Desktop app",
            accountLabel: email,
            tokenBundle: bundle
        )
    }

    private static func readCursorSQLiteKeys(dbPath: String, keys: [String]) -> [String: String] {
        var db: OpaquePointer?
        let uri = "file:\(dbPath)?mode=ro&immutable=1"
        var rc = sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
        if rc != SQLITE_OK {
            if db != nil { sqlite3_close(db); db = nil }
            rc = sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil)
        }
        guard rc == SQLITE_OK, let db else {
            if db != nil { sqlite3_close(db) }
            return [:]
        }
        defer { sqlite3_close(db) }

        var result: [String: String] = [:]
        for key in keys {
            var stmt: OpaquePointer?
            let sql = "SELECT value FROM ItemTable WHERE key = ? LIMIT 1"
            guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let stmt else {
                continue
            }
            defer { sqlite3_finalize(stmt) }

            let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
            sqlite3_bind_text(stmt, 1, key, -1, SQLITE_TRANSIENT)

            if sqlite3_step(stmt) == SQLITE_ROW, let cStr = sqlite3_column_text(stmt, 0) {
                let val = String(cString: cStr).trimmingCharacters(in: .whitespacesAndNewlines)
                if !val.isEmpty {
                    result[key] = val
                }
            }
        }
        return result
    }

    // MARK: - GitHub Copilot (`~/.config/github-copilot/apps.json` or `hosts.json`)

    public static func parseCopilotConfigData(_ data: Data) -> SubscriptionTokenBundle? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        for (hostKey, rawEntry) in root {
            guard hostKey.lowercased().contains("github.com"),
                  let entry = rawEntry as? [String: Any],
                  let token = firstNonEmptyString(entry["oauth_token"], entry["token"]) else {
                continue
            }
            let user = firstNonEmptyString(entry["user"])
            return SubscriptionTokenBundle(
                accessToken: token,
                refreshToken: nil,
                expiresAt: nil,
                accountID: nil,
                accountLabel: user
            )
        }
        return nil
    }

    private static func detectGitHubCopilot(home: URL) -> DetectedSubscription? {
        let candidates = [
            home.appendingPathComponent(".config/github-copilot/apps.json"),
            home.appendingPathComponent(".config/github-copilot/hosts.json")
        ]
        for url in candidates {
            if let data = try? Data(contentsOf: url),
               let bundle = parseCopilotConfigData(data) {
                return DetectedSubscription(
                    provider: .copilot,
                    sourceDescription: "~/.config/github-copilot/\(url.lastPathComponent)",
                    accountLabel: bundle.accountLabel,
                    tokenBundle: bundle
                )
            }
        }
        return nil
    }

    // MARK: - JWT & Path Helpers

    public static func decodeJWTPayload(_ jwt: String) -> [String: Any]? {
        let parts = jwt.split(separator: ".")
        guard parts.count >= 2 else { return nil }
        var base64 = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = base64.count % 4
        if remainder > 0 {
            base64 += String(repeating: "=", count: 4 - remainder)
        }
        guard let data = Data(base64Encoded: base64),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return json
    }

    public static func jwtExpiry(_ jwt: String) -> Date? {
        guard let exp = decodeJWTPayload(jwt)?["exp"] else { return nil }
        return SubscriptionUsageParser.parseFlexibleDate(exp)
    }

    public static func cursorUserID(from accessToken: String) -> String? {
        guard let sub = decodeJWTPayload(accessToken)?["sub"] as? String else { return nil }
        let trimmed = sub.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: "|", omittingEmptySubsequences: false)
        let candidate = String(parts.count > 1 ? parts[1] : parts[0])
        return candidate.isEmpty ? nil : candidate
    }

    private static func firstNonEmptyString(_ values: Any?...) -> String? {
        for value in values {
            if let s = value as? String {
                let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { return trimmed }
            }
        }
        return nil
    }

    private static func realHomeDirectoryURL() -> URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }
}
