import Foundation

/// Loads built-in presets from the app/package bundle and merges user-imported custom presets.
public enum PresetCatalog {
    public static func loadBuiltInPresets() -> [ProviderPreset] {
        if let url = locateDefaultPresetsURL(),
           let data = try? Data(contentsOf: url),
           let decoded = try? JSONDecoder().decode([ProviderPreset].self, from: data),
           !decoded.isEmpty {
            return decoded
        }
        return fallbackPresets
    }

    /// Safe, non-secret HTTP headers permitted in plaintext preset JSON exports and `creditbar-state.json`.
    public static let nonSecretHeaderAllowlist: Set<String> = [
        "accept",
        "content-type",
        "anthropic-version",
        "openai-beta",
        "user-agent",
        "accept-language"
    ]

    public static func isNonSecretHeader(_ name: String) -> Bool {
        nonSecretHeaderAllowlist.contains(name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    public static func sanitizedHeadersForPlaintext(_ headers: [String: String]) -> [String: String] {
        headers.filter { isNonSecretHeader($0.key) }
    }

    public static func sensitiveHeadersOnly(_ headers: [String: String]) -> [String: String] {
        headers.filter { !isNonSecretHeader($0.key) }
    }

    /// Empty JSON object `{}` is used by presets like NanoGPT and contains no credentials.
    public static func isSafePlaintextRequestBody(_ body: String?) -> Bool {
        guard let trimmed = body?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return true
        }
        return trimmed == "{}"
    }

    public static func sanitizedForExport(_ preset: ProviderPreset) -> ProviderPreset {
        var copy = preset
        copy.extraHeaders = sanitizedHeadersForPlaintext(preset.extraHeaders)
        if !isSafePlaintextRequestBody(preset.requestBody) {
            copy.requestBody = nil
        }
        return copy
    }

    public static func mergedPresets(customPresets: [ProviderPreset]) -> [ProviderPreset] {
        let builtIns = loadBuiltInPresets()
        let builtInIDs = Set(builtIns.map(\.id))
        var ordered: [ProviderPreset] = builtIns
        var usedIDs: Set<String> = builtInIDs

        for custom in customPresets {
            var candidate = custom
            if builtInIDs.contains(candidate.id) {
                // Never allow imported/custom presets to hijack or shadow built-in provider IDs.
                var uniqueID = "custom-\(candidate.id)"
                var suffix = 2
                while usedIDs.contains(uniqueID) {
                    uniqueID = "custom-\(candidate.id)-\(suffix)"
                    suffix += 1
                }
                candidate.id = uniqueID
            } else if let existingIndex = ordered.firstIndex(where: { $0.id == candidate.id }) {
                ordered[existingIndex] = candidate
                continue
            }
            usedIDs.insert(candidate.id)
            ordered.append(candidate)
        }

        return ordered
    }

    public static func decodePresets(from data: Data) throws -> [ProviderPreset] {
        let decoder = JSONDecoder()
        let rawPresets: [ProviderPreset]
        if let array = try? decoder.decode([ProviderPreset].self, from: data) {
            rawPresets = array
        } else {
            rawPresets = [try decoder.decode(ProviderPreset.self, from: data)]
        }

        let builtInIDs = Set(loadBuiltInPresets().map(\.id))
        var seen: Set<String> = builtInIDs
        return rawPresets.map { preset in
            var clean = preset
            if builtInIDs.contains(clean.id) {
                var uniqueID = "custom-\(clean.id)"
                var suffix = 2
                while seen.contains(uniqueID) {
                    uniqueID = "custom-\(clean.id)-\(suffix)"
                    suffix += 1
                }
                clean.id = uniqueID
            }
            seen.insert(clean.id)
            return clean
        }
    }

    public static func encodePresets(_ presets: [ProviderPreset]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(presets.map(sanitizedForExport))
    }

    /// Safely upgrades untouched legacy built-in API preset configurations on existing saved accounts
    /// (for example adding `balance_usd` / `remaining_usd` for OpenUncensored or canonical NanoGPT host)
    /// without overwriting custom JSONPaths edited by the user.
    public static func migrateLegacyAccounts(_ accounts: [TrackedAccount]) -> [TrackedAccount] {
        let legacyOpenUncensoredSet: Set<String> = [
            "balance", "credits", "remaining", "usd_balance",
            "data.balance", "data.credits", "data.remaining"
        ]
        return accounts.map { account in
            guard account.kind == .apiCredit else { return account }
            var copy = account
            switch account.presetID {
            case "openuncensored":
                if !copy.remainingPaths.contains("balance_usd")
                    && !copy.remainingPaths.isEmpty
                    && Set(copy.remainingPaths).isSubset(of: legacyOpenUncensoredSet) {
                    copy.remainingPaths = [
                        "balance_usd", "remaining_usd",
                        "data.balance_usd", "data.remaining_usd"
                    ] + copy.remainingPaths
                }
            case "nanogpt":
                if copy.endpointURL == "https://nano-gpt.com/api/check-balance" {
                    copy.endpointURL = "https://api.nano-gpt.com/api/check-balance"
                }
                if copy.remainingPaths == ["usd_balance"] {
                    copy.remainingPaths = ["usd_balance", "data.usd_balance"]
                }
            case "oneapi-proxy":
                if copy.remainingPaths == ["total_available"] {
                    copy.remainingPaths = ["total_available", "data.total_available", "data.quota"]
                }
                if copy.totalPaths == ["total_granted"] {
                    copy.totalPaths = ["total_granted", "data.total_granted", "hard_limit_usd"]
                }
                if copy.usedPaths == ["total_used"] {
                    copy.usedPaths = ["total_used", "data.total_used", "data.used_quota"]
                }
            default:
                break
            }
            return copy
        }
    }

    private static func locateDefaultPresetsURL() -> URL? {
        #if SWIFT_PACKAGE
        if let url = Bundle.module.url(forResource: "default-presets", withExtension: "json") {
            return url
        }
        #endif
        if let url = Bundle.main.url(forResource: "default-presets", withExtension: "json") {
            return url
        }
        // Check all loaded bundles (useful for Widget Extension or test targets)
        for bundle in Bundle.allBundles {
            if let url = bundle.url(forResource: "default-presets", withExtension: "json") {
                return url
            }
        }
        return nil
    }

    private static let fallbackPresets: [ProviderPreset] = [
        ProviderPreset(
            id: "openuncensored",
            name: "OpenUncensored",
            category: "Prepaid API",
            iconSymbol: "bolt.shield",
            accentHex: "#10B981",
            method: .get,
            endpointURL: "https://api.openuncensored.com/v1/credits",
            remainingPaths: [
                "balance_usd", "remaining_usd", "data.balance_usd", "data.remaining_usd",
                "balance", "credits", "remaining", "usd_balance", "data.balance", "data.credits", "data.remaining"
            ],
            totalPaths: [],
            usedPaths: [],
            currencyPaths: ["currency", "data.currency"],
            defaultCurrency: "USD",
            apiKeyPlaceholder: "ou-...",
            docsURL: "https://openuncensored.com/credits"
        ),
        ProviderPreset(
            id: "openrouter-credits",
            name: "OpenRouter (Credits)",
            category: "Router",
            iconSymbol: "point.3.connected.trianglepath.dotted",
            accentHex: "#0EA5E9",
            method: .get,
            endpointURL: "https://openrouter.ai/api/v1/credits",
            remainingPaths: [],
            totalPaths: ["data.total_credits"],
            usedPaths: ["data.total_usage"],
            defaultCurrency: "USD",
            apiKeyPlaceholder: "sk-or-v1-..."
        ),
        ProviderPreset(
            id: "deepseek",
            name: "DeepSeek",
            category: "Model Provider",
            iconSymbol: "cpu",
            accentHex: "#2563EB",
            method: .get,
            endpointURL: "https://api.deepseek.com/user/balance",
            remainingPaths: ["balance_infos[0].total_balance"],
            currencyPaths: ["balance_infos[0].currency"],
            defaultCurrency: "USD",
            apiKeyPlaceholder: "sk-..."
        ),
        ProviderPreset(
            id: "custom-json",
            name: "Custom JSON Endpoint",
            category: "Custom",
            iconSymbol: "curlybraces",
            accentHex: "#64748B",
            method: .get,
            endpointURL: "https://api.example.com/v1/balance",
            remainingPaths: ["balance"],
            defaultCurrency: "USD",
            apiKeyPlaceholder: "your-api-key"
        )
    ]
}
