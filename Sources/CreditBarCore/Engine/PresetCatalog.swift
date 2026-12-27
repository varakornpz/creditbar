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

    public static func mergedPresets(customPresets: [ProviderPreset]) -> [ProviderPreset] {
        var byID: [String: ProviderPreset] = [:]
        var ordered: [ProviderPreset] = []

        for preset in loadBuiltInPresets() {
            byID[preset.id] = preset
            ordered.append(preset)
        }

        for custom in customPresets {
            if let index = ordered.firstIndex(where: { $0.id == custom.id }) {
                ordered[index] = custom
            } else {
                ordered.append(custom)
            }
            byID[custom.id] = custom
        }

        return ordered
    }

    public static func decodePresets(from data: Data) throws -> [ProviderPreset] {
        let decoder = JSONDecoder()
        if let array = try? decoder.decode([ProviderPreset].self, from: data) {
            return array
        }
        let single = try decoder.decode(ProviderPreset.self, from: data)
        return [single]
    }

    public static func encodePresets(_ presets: [ProviderPreset]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(presets)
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
