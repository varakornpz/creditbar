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

    /// Attempts to read local credentials or CLI availability for one subscription provider.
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
        case .antigravity:
            return detectAntigravityCLI(home: home, environment: environment)
        case .cursor:
            return detectCursorApp(home: home)
        case .copilot:
            return detectGitHubCopilot(home: home)
        case .gemini:
            return detectGeminiCLI(home: home)
        case .kiro:
            return detectKiroCLI(home: home, environment: environment)
        case .grok, .opencode, .amp, .devin, .zai, .minimax, .kimi, .ollama:
            return nil
        }
    }

    // MARK: - Antigravity CLI (`agy`)

    /// Locates the official Antigravity CLI (`agy`) executable on macOS.
    public static func findAntigravityExecutable(
        homeDirectory: URL? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL? {
        let home = homeDirectory ?? realHomeDirectoryURL()
        let fm = FileManager.default
        let miseBase = home.appendingPathComponent(".local/share/mise/installs/antigravity-cli", isDirectory: true)

        var candidates: [URL] = [
            home.appendingPathComponent(".local/bin/agy"),
            URL(fileURLWithPath: "/opt/homebrew/bin/agy"),
            URL(fileURLWithPath: "/usr/local/bin/agy"),
            miseBase.appendingPathComponent("global/agy"),
            miseBase.appendingPathComponent("latest/agy")
        ]

        if let pathEnv = environment["PATH"] {
            for entry in pathEnv.split(separator: ":") {
                let dir = String(entry).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !dir.isEmpty else { continue }
                let expanded = (dir as NSString).expandingTildeInPath
                candidates.append(URL(fileURLWithPath: expanded, isDirectory: true).appendingPathComponent("agy"))
            }
        }

        return candidates.first { fm.isExecutableFile(atPath: $0.path) }
    }

    private static func detectAntigravityCLI(home: URL, environment: [String: String]) -> DetectedSubscription? {
        guard let binary = findAntigravityExecutable(homeDirectory: home, environment: environment) else {
            return nil
        }
        let compactPath = binary.path.replacingOccurrences(of: home.path, with: "~")
        return DetectedSubscription(
            provider: .antigravity,
            sourceDescription: "Antigravity CLI (\(compactPath))",
            accountLabel: nil,
            tokenBundle: SubscriptionTokenBundle(
                accessToken: "agy-cli",
                accountID: binary.path
            )
        )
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

    // MARK: - Gemini CLI (`~/.gemini/oauth_creds.json`)

    public static func parseGeminiOAuthData(_ data: Data) -> SubscriptionTokenBundle? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let accessToken = firstNonEmptyString(root["access_token"], root["accessToken"]) else {
            return nil
        }
        let refreshToken = firstNonEmptyString(root["refresh_token"], root["refreshToken"])
        let idToken = firstNonEmptyString(root["id_token"], root["idToken"])
        let expiresAt = SubscriptionUsageParser.parseFlexibleDate(root["expiry_date"] ?? root["expires_at"])
        let claims = idToken.flatMap(decodeJWTPayload)
        let email = firstNonEmptyString(claims?["email"])
        let hostedDomain = firstNonEmptyString(claims?["hd"])

        return SubscriptionTokenBundle(
            accessToken: accessToken,
            refreshToken: refreshToken,
            expiresAt: expiresAt,
            accountID: hostedDomain,
            accountLabel: email
        )
    }

    private static func detectGeminiCLI(home: URL) -> DetectedSubscription? {
        let settingsURL = home.appendingPathComponent(".gemini/settings.json")
        if let settingsData = try? Data(contentsOf: settingsURL),
           let json = try? JSONSerialization.jsonObject(with: settingsData) as? [String: Any],
           let security = json["security"] as? [String: Any],
           let auth = security["auth"] as? [String: Any],
           let selectedType = auth["selectedType"] as? String,
           ["gemini-api-key", "api-key", "vertex-ai"].contains(selectedType.lowercased()) {
            return nil
        }

        let credsURL = home.appendingPathComponent(".gemini/oauth_creds.json")
        guard let data = try? Data(contentsOf: credsURL),
              let bundle = parseGeminiOAuthData(data) else {
            return nil
        }
        return DetectedSubscription(
            provider: .gemini,
            sourceDescription: "~/.gemini/oauth_creds.json",
            accountLabel: bundle.accountLabel,
            tokenBundle: bundle
        )
    }

    // MARK: - Cursor Desktop (`~/Library/Application Support/Cursor/User/globalStorage/state.vscdb`)

    private static func detectCursorApp(home: URL) -> DetectedSubscription? {
        let dbURL = home.appendingPathComponent(
            "Library/Application Support/Cursor/User/globalStorage/state.vscdb",
            isDirectory: false
        )
        guard FileManager.default.fileExists(atPath: dbURL.path) else { return nil }

        let values = readSQLiteValues(
            dbPath: dbURL.path,
            table: "ItemTable",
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

    // MARK: - Kiro CLI (`~/Library/Application Support/kiro-cli/data.sqlite3`)

    private static func detectKiroCLI(home: URL, environment: [String: String]) -> DetectedSubscription? {
        let dbURL: URL
        if let customDir = environment["KIRO_DATA_DIR"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !customDir.isEmpty {
            dbURL = URL(fileURLWithPath: (customDir as NSString).expandingTildeInPath, isDirectory: true)
                .appendingPathComponent("data.sqlite3", isDirectory: false)
        } else {
            dbURL = home.appendingPathComponent(
                "Library/Application Support/kiro-cli/data.sqlite3",
                isDirectory: false
            )
        }
        guard FileManager.default.isReadableFile(atPath: dbURL.path) else { return nil }

        let authValues = readSQLiteValues(
            dbPath: dbURL.path,
            table: "auth_kv",
            keys: ["kirocli:odic:token", "kirocli:social:token"]
        )
        guard let tokenJSON = authValues["kirocli:odic:token"] ?? authValues["kirocli:social:token"],
              let tokenObj = (try? JSONSerialization.jsonObject(with: Data(tokenJSON.utf8))) as? [String: Any],
              let accessToken = firstNonEmptyString(tokenObj["access_token"]) else {
            return nil
        }

        let stateValues = readSQLiteValues(
            dbPath: dbURL.path,
            table: "state",
            keys: ["api.codewhisperer.profile"]
        )
        var profileARN: String?
        if let profileJSON = stateValues["api.codewhisperer.profile"],
           let profileObj = (try? JSONSerialization.jsonObject(with: Data(profileJSON.utf8))) as? [String: Any] {
            profileARN = firstNonEmptyString(profileObj["arn"])
        }

        let bundle = SubscriptionTokenBundle(
            accessToken: accessToken,
            refreshToken: firstNonEmptyString(tokenObj["refresh_token"]),
            expiresAt: SubscriptionUsageParser.parseFlexibleDate(tokenObj["expires_at"]),
            accountID: profileARN,
            accountLabel: nil
        )
        return DetectedSubscription(
            provider: .kiro,
            sourceDescription: "Kiro CLI (kiro-cli/data.sqlite3)",
            accountLabel: nil,
            tokenBundle: bundle
        )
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

    // MARK: - SQLite, JWT & Path Helpers

    private static func readSQLiteValues(dbPath: String, table: String, keys: [String]) -> [String: String] {
        var db: OpaquePointer?
        // Prefer standard read-only open first so uncommitted `-wal` journal updates from running apps
        // (Cursor / Kiro) are visible; fall back to `immutable=1` if the directory isn't writable for -shm.
        var rc = sqlite3_open_v2(dbPath, &db, SQLITE_OPEN_READONLY, nil)
        if rc != SQLITE_OK {
            if db != nil { sqlite3_close(db); db = nil }
            let uri = "file:\(dbPath)?mode=ro&immutable=1"
            rc = sqlite3_open_v2(uri, &db, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
        }
        guard rc == SQLITE_OK, let db else {
            if db != nil { sqlite3_close(db) }
            return [:]
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 250)

        var result: [String: String] = [:]
        let sql = "SELECT value FROM \(table) WHERE key = ? LIMIT 1"
        for key in keys {
            var stmt: OpaquePointer?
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

    public static func realHomeDirectoryURL() -> URL {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }
}
