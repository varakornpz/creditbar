import Foundation
import Testing
@testable import CreditBarCore

@Suite("Subscription Providers & Quotas Tests")
struct SubscriptionTests {

    @Test("Parses ChatGPT / Codex usage windows, plan type, reset timestamps, and low-quota alert")
    func parsesChatGPTUsage() {
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let json = """
        {
            "plan_type": "plus",
            "rate_limit": {
                "primary_window": {
                    "used_percent": 88,
                    "limit_window_seconds": 18000,
                    "reset_after_seconds": 7200
                },
                "secondary_window": {
                    "used_percent": 41,
                    "limit_window_seconds": 604800,
                    "reset_at": 1760345600
                }
            },
            "credits": {
                "has_credits": true,
                "balance": 100
            }
        }
        """
        let account = TrackedAccount.subscription(provider: .chatgpt, lowQuotaThresholdPercent: 15.0)
        let snap = SubscriptionUsageParser.parseChatGPTUsage(
            data: Data(json.utf8),
            account: account,
            now: now
        )

        #expect(snap.planName == "Plus")
        #expect(snap.status == .lowBalance) // 12% remaining <= 15% threshold
        #expect(snap.quotaWindows?.count == 2)
        #expect(snap.primaryQuotaWindow?.label == "Session")
        #expect(snap.primaryQuotaWindow?.remainingPercent == 12)
        #expect(snap.primaryQuotaWindow?.resetsAt == now.addingTimeInterval(7200))
        #expect(snap.secondaryQuotaWindow?.label == "Weekly")
        #expect(snap.secondaryQuotaWindow?.remainingPercent == 59)
        #expect(snap.extraSpendText?.contains("100 credits") == true)
    }

    @Test("Parses Claude usage windows, extra usage spend, and plan formatting")
    func parsesClaudeUsage() {
        let now = Date(timeIntervalSince1970: 1_760_000_000)
        let json = """
        {
            "five_hour": {
                "utilization": 35.0,
                "resets_at": "2025-10-09T12:00:00Z"
            },
            "seven_day": {
                "utilization": 18.0,
                "resets_at": "2025-10-14T00:00:00Z"
            },
            "extra_usage": {
                "is_enabled": true,
                "used_credits": 425,
                "monthly_limit": 2000,
                "decimal_places": 2,
                "currency": "USD"
            }
        }
        """
        let plan = SubscriptionUsageParser.formatClaudePlan(
            organizationType: "claude_max",
            rateLimitTier: "default_claude_max_20x"
        )
        #expect(plan == "Max 20x")

        let account = TrackedAccount.subscription(provider: .claude)
        let snap = SubscriptionUsageParser.parseClaudeUsage(
            data: Data(json.utf8),
            planName: plan,
            account: account,
            now: now
        )

        #expect(snap.status == .ok)
        #expect(snap.planName == "Max 20x")
        #expect(snap.quotaWindows?.count == 2)
        #expect(snap.primaryQuotaWindow?.remainingPercent == 65)
        #expect(snap.secondaryQuotaWindow?.remainingPercent == 82)
        #expect(snap.extraSpendText == "Extra usage $4.25 / $20.00")
    }

    @Test("Parses Cursor usage summary and Connect RPC fallback")
    func parsesCursorUsage() {
        let account = TrackedAccount.subscription(provider: .cursor)

        let summaryJSON = """
        {
            "membershipType": "pro",
            "billingCycleEnd": "2026-01-15T00:00:00Z",
            "individualUsage": {
                "plan": {
                    "totalPercentUsed": 62.5,
                    "autoPercentUsed": 40.0
                },
                "onDemand": {
                    "enabled": true,
                    "used": 350,
                    "limit": 2000
                }
            }
        }
        """
        let summarySnap = SubscriptionUsageParser.parseCursorUsage(data: Data(summaryJSON.utf8), account: account)
        #expect(summarySnap.status == .ok)
        #expect(summarySnap.planName == "Pro")
        #expect(summarySnap.primaryQuotaWindow?.remainingPercent == 37.5)
        #expect(summarySnap.extraSpendText == "On-demand $3.50 / $20.00")

        let rpcJSON = """
        {
            "billingCycleEnd": 1768435200000,
            "planUsage": {
                "totalSpend": 2000,
                "limit": 2000
            }
        }
        """
        let rpcSnap = SubscriptionUsageParser.parseCursorUsage(data: Data(rpcJSON.utf8), account: account)
        #expect(rpcSnap.status == .depleted)
        #expect(rpcSnap.primaryQuotaWindow?.remainingPercent == 0)
    }

    @Test("Parses GitHub Copilot quota snapshots and ignores unlimited sentinels")
    func parsesCopilotUsage() {
        let account = TrackedAccount.subscription(provider: .copilot)
        let json = """
        {
            "copilot_plan": "individual_pro",
            "quota_reset_date": "2026-01-01",
            "quota_snapshots": {
                "premium_interactions": {
                    "entitlement": 300,
                    "remaining": 210,
                    "percent_remaining": 70.0,
                    "unlimited": false
                },
                "chat": {
                    "entitlement": -1,
                    "remaining": -1,
                    "unlimited": true
                }
            }
        }
        """
        let snap = SubscriptionUsageParser.parseCopilotUsage(data: Data(json.utf8), account: account)
        #expect(snap.status == .ok)
        #expect(snap.planName == "Individual Pro")
        #expect(snap.quotaWindows?.count == 1)
        #expect(snap.primaryQuotaWindow?.label == "Premium")
        #expect(snap.primaryQuotaWindow?.remainingPercent == 70)
        #expect(snap.primaryQuotaWindow?.detailText == "210 / 300 left")
    }

    @Test("Parses local CLI credential files, TokenBundle, and pasted OAuth codes")
    func parsesLocalCredentialsAndBundles() {
        let codexJSON = """
        {
            "tokens": {
                "access_token": "eyJhbGciOiJub25lIn0.eyJlbWFpbCI6InVzZXJAZXhhbXBsZS5jb20iLCJodHRwczovL2FwaS5vcGVuYWkuY29tL2F1dGgiOnsiY2hhdGdwdF9hY2NvdW50X2lkIjoiYWNjdF8xMjMifX0.sig",
                "refresh_token": "rt_abc"
            }
        }
        """
        let codex = LocalCredentialDetector.parseCodexAuthData(Data(codexJSON.utf8))
        #expect(codex != nil)
        #expect(codex?.refreshToken == "rt_abc")
        #expect(codex?.accountID == "acct_123")
        #expect(codex?.accountLabel == "user@example.com")

        let claudeJSON = """
        {
            "claudeAiOauth": {
                "accessToken": "sk-ant-oat01-xyz",
                "refreshToken": "sk-ant-ort01-xyz",
                "expiresAt": 1760000000000,
                "subscriptionType": "pro"
            }
        }
        """
        let claude = LocalCredentialDetector.parseClaudeCredentialsData(Data(claudeJSON.utf8))
        #expect(claude?.accessToken == "sk-ant-oat01-xyz")
        #expect(claude?.refreshToken == "sk-ant-ort01-xyz")
        #expect(claude?.accountLabel == "Claude Pro")

        let copilotJSON = """
        {
            "github.com:Iv1.b507a08c87ecfe98": {
                "user": "octocat",
                "oauth_token": "ghu_secret123"
            }
        }
        """
        let copilot = LocalCredentialDetector.parseCopilotConfigData(Data(copilotJSON.utf8))
        #expect(copilot?.accessToken == "ghu_secret123")
        #expect(copilot?.accountLabel == "octocat")

        // Round-trip bundle & bare token fallback
        let encoded = codex!.encodedString()
        let decoded = SubscriptionTokenBundle.decode(from: encoded)
        #expect(decoded?.accessToken == codex?.accessToken)
        #expect(decoded?.accountID == "acct_123")

        let bare = SubscriptionTokenBundle.decode(from: "bare-token-value")
        #expect(bare?.accessToken == "bare-token-value")

        // Pasted OAuth code extraction
        #expect(SubscriptionOAuthClient.extractPastedAuthCode(
            "http://localhost:1455/auth/callback?code=my_code&state=s1",
            expectedState: "s1"
        ) == "my_code")
        #expect(SubscriptionOAuthClient.extractPastedAuthCode(
            "http://localhost:1455/auth/callback?code=my_code&state=wrong",
            expectedState: "s1"
        ) == nil)
        #expect(SubscriptionOAuthClient.extractPastedAuthCode("my_code#s1", expectedState: "s1") == "my_code")
    }

    @Test("Legacy TrackedAccount JSON decodes cleanly as apiCredit and totals exclude subscriptions")
    func legacyAccountBackwardCompatibilityAndFormatting() throws {
        let legacyJSON = """
        {
            "id": "11111111-1111-1111-1111-111111111111",
            "displayName": "Legacy OpenUncensored",
            "presetID": "openuncensored",
            "category": "Prepaid API",
            "iconSymbol": "bolt.shield",
            "accentHex": "#10B981",
            "method": "GET",
            "endpointURL": "https://api.openuncensored.com/v1/credits",
            "authHeaderName": "Authorization",
            "authHeaderPrefix": "Bearer ",
            "extraHeaders": {"Accept": "application/json"},
            "remainingPaths": ["balance"],
            "totalPaths": [],
            "usedPaths": [],
            "currencyPaths": [],
            "defaultCurrency": "USD",
            "isEnabled": true,
            "isPinnedToMenuBar": false,
            "sortOrder": 0,
            "createdAt": "2026-01-01T00:00:00Z"
        }
        """
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let legacy = try decoder.decode(TrackedAccount.self, from: Data(legacyJSON.utf8))
        #expect(legacy.kind == .apiCredit)
        #expect(legacy.isSubscription == false)

        let sub = TrackedAccount.subscription(provider: .chatgpt)
        let snapshots: [UUID: BalanceSnapshot] = [
            legacy.id: BalanceSnapshot(accountID: legacy.id, remaining: 12.50, currency: "USD", status: .ok),
            sub.id: BalanceSnapshot(accountID: sub.id, remaining: 80.0, currency: "USD", status: .ok, planName: "Plus")
        ]
        let totals = BalanceFormatter.totalsByCurrency(accounts: [legacy, sub], snapshots: snapshots)
        #expect(totals.count == 1)
        #expect(totals[0].total == 12.50)

        let now = Date(timeIntervalSince1970: 1_760_000_000)
        #expect(BalanceFormatter.compactResetCountdown(until: now.addingTimeInterval(2 * 3600 + 15 * 60), now: now) == "2h 15m")
        #expect(BalanceFormatter.resetCountdown(until: now.addingTimeInterval(3 * 86_400 + 4 * 3600), now: now) == "Resets in 3d 4h")
        #expect(BalanceFormatter.formatPercent(76.4) == "76%")
    }

    @Test("Parses Antigravity CLI (`agy usage --json`) buckets, skips disabled, and clears epoch reset")
    func parsesAntigravityUsage() {
        let json = """
        {
            "status": "SUCCESS",
            "command": {
                "name": "usage",
                "data": {
                    "groups": [
                        {
                            "buckets": [
                                {"id": "3p-5h", "disabled": false, "window": "5h", "remaining_fraction": 0.65, "reset_time": "2026-12-27T04:00:00Z"},
                                {"id": "gemini-5h", "disabled": false, "window": "5h", "remaining_fraction": 0.85, "reset_time": "2026-12-27T02:00:00Z"},
                                {"id": "gemini-weekly", "disabled": false, "window": "weekly", "remaining_fraction": 1.0, "reset_time": "1970-01-01T00:00:00Z"},
                                {"id": "gemini-argon-wtu-weekly", "disabled": true, "window": "weekly", "remaining_fraction": 0.5, "reset_time": "2026-12-30T00:00:00Z"}
                            ]
                        }
                    ]
                }
            }
        }
        """
        let account = TrackedAccount.subscription(provider: .antigravity, authMode: .localApp)
        let snap = SubscriptionUsageParser.parseAntigravityUsage(data: Data(json.utf8), account: account)

        #expect(snap.status == .ok)
        #expect(snap.quotaWindows?.count == 3)
        // Canonical ordering: gemini-5h -> gemini-weekly -> 3p-5h
        #expect(snap.quotaWindows?[0].label == "Gemini 5h")
        #expect(abs((snap.quotaWindows?[0].remainingPercent ?? 0) - 85.0) < 0.01)
        #expect(snap.quotaWindows?[0].resetsAt != nil)
        #expect(snap.quotaWindows?[1].label == "Gemini Weekly")
        #expect(snap.quotaWindows?[1].resetsAt == nil) // 1970 epoch treated as untouched
        #expect(snap.quotaWindows?[2].label == "Claude / 3P 5h")
        #expect(abs((snap.quotaWindows?[2].remainingPercent ?? 0) - 65.0) < 0.01)
    }

    @Test("Parses Gemini CLI quotas and local oauth_creds.json")
    func parsesGeminiCLIUsageAndCreds() {
        let json = """
        {
            "buckets": [
                {"modelId": "gemini-2.5-pro", "remainingFraction": 0.72, "resetTime": "2026-12-27T00:00:00Z"},
                {"modelId": "gemini-2.5-flash", "remainingFraction": 0.90, "resetTime": "2026-12-27T00:00:00Z"},
                {"modelId": "gemini-2.5-flash-lite", "remainingFraction": 0.98, "resetTime": "2026-12-27T00:00:00Z"}
            ]
        }
        """
        let account = TrackedAccount.subscription(provider: .gemini, authMode: .localApp)
        let snap = SubscriptionUsageParser.parseGeminiUsage(data: Data(json.utf8), planName: "Standard", account: account)

        #expect(snap.status == .ok)
        #expect(snap.planName == "Standard")
        #expect(snap.quotaWindows?.count == 3)
        #expect(snap.quotaWindows?[0].label == "Gemini Pro")
        #expect(abs((snap.quotaWindows?[0].remainingPercent ?? 0) - 72.0) < 0.01)
        #expect(snap.quotaWindows?[1].label == "Gemini Flash")
        #expect(snap.quotaWindows?[2].label == "Flash Lite")

        let credsJSON = """
        {
            "access_token": "ya29.test-token",
            "refresh_token": "1//refresh",
            "expiry_date": 1760000000000,
            "id_token": "eyJhbGciOiJub25lIn0.eyJlbWFpbCI6ImRldkBleGFtcGxlLmNvbSIsImhkIjoiZXhhbXBsZS5jb20ifQ.sig"
        }
        """
        let creds = LocalCredentialDetector.parseGeminiOAuthData(Data(credsJSON.utf8))
        #expect(creds?.accessToken == "ya29.test-token")
        #expect(creds?.accountLabel == "dev@example.com")
        #expect(creds?.accountID == "example.com")
    }

    @Test("Parses Grok, OpenCode Go, Amp, and Devin subscription responses")
    func parsesGrokOpenCodeAmpDevin() {
        let now = Date(timeIntervalSince1970: 1_760_000_000)

        // Grok (omitted creditUsagePercent = 0% used, with pay-as-you-go cap)
        let grokJSON = """
        {
            "config": {
                "currentPeriod": {
                    "type": "USAGE_PERIOD_TYPE_WEEKLY",
                    "start": "2025-10-06T00:00:00Z",
                    "end": "2025-10-13T00:00:00Z"
                },
                "onDemandCap": {"val": 5000}
            }
        }
        """
        let grokSnap = SubscriptionUsageParser.parseGrokUsage(
            data: Data(grokJSON.utf8),
            planName: "SuperGrok",
            account: TrackedAccount.subscription(provider: .grok),
            now: now
        )
        #expect(grokSnap.status == .ok)
        #expect(grokSnap.planName == "SuperGrok")
        #expect(grokSnap.primaryQuotaWindow?.remainingPercent == 100)
        #expect(grokSnap.extraSpendText?.contains("$50.00") == true)

        // OpenCode Go (drops untouched rolling placeholder reset at now + 5h)
        let iso = ISO8601DateFormatter()
        let placeholderReset = iso.string(from: now.addingTimeInterval(18_000))
        let weeklyReset = iso.string(from: now.addingTimeInterval(3 * 86_400))
        let opencodeJSON = """
        {
            "usage": {
                "rolling": {"percent": 0, "resetsAt": "\(placeholderReset)"},
                "weekly": {"percent": 42, "resetsAt": "\(weeklyReset)"},
                "monthly": {"percent": 15, "resetsAt": "\(weeklyReset)"}
            }
        }
        """
        let ocPlan = SubscriptionUsageParser.parseOpenCodePlan(from: Data(#"{"product":"go-plus"}"#.utf8))
        #expect(ocPlan == "Go Plus")
        let ocSnap = SubscriptionUsageParser.parseOpenCodeUsage(
            data: Data(opencodeJSON.utf8),
            planName: ocPlan,
            account: TrackedAccount.subscription(provider: .opencode),
            now: now
        )
        #expect(ocSnap.quotaWindows?.count == 3)
        #expect(ocSnap.primaryQuotaWindow?.resetsAt == nil)
        #expect(ocSnap.secondaryQuotaWindow?.remainingPercent == 58)

        // Amp
        let ampJSON = """
        {
            "result": {
                "displayText": "Signed in as dev@amp.test (ws)\\nAmp Megawatt Tier: agent usage $15.00 of $20.00 remaining (75%), orb usage 600h of 750h - period 2026-11-09 to 2026-12-09\\nIndividual credits: $42.50 remaining"
            }
        }
        """
        #expect(SubscriptionUsageParser.extractAmpEmail(from: Data(ampJSON.utf8)) == "dev@amp.test")
        let ampSnap = SubscriptionUsageParser.parseAmpUsage(
            data: Data(ampJSON.utf8),
            account: TrackedAccount.subscription(provider: .amp),
            now: now
        )
        #expect(ampSnap.planName == "Megawatt")
        #expect(ampSnap.quotaWindows?.count == 2)
        #expect(abs((ampSnap.primaryQuotaWindow?.remainingPercent ?? 0) - 75.0) < 0.01)
        #expect(ampSnap.extraSpendText?.contains("$42.50") == true)

        // Devin
        let devinJSON = """
        {
            "userStatus": {
                "planStatus": {
                    "dailyQuotaRemainingPercent": 80,
                    "dailyQuotaResetAtUnix": 1760086400,
                    "weeklyQuotaRemainingPercent": 62,
                    "weeklyQuotaResetAtUnix": 1760518400,
                    "overageBalanceMicros": 12500000,
                    "planInfo": {"planName": "Core", "hideDailyQuota": false}
                }
            }
        }
        """
        let devinSnap = SubscriptionUsageParser.parseDevinUsage(
            data: Data(devinJSON.utf8),
            account: TrackedAccount.subscription(provider: .devin),
            now: now
        )
        #expect(devinSnap.planName == "Core")
        #expect(devinSnap.quotaWindows?.count == 2)
        #expect(devinSnap.primaryQuotaWindow?.remainingPercent == 80)
        #expect(devinSnap.secondaryQuotaWindow?.remainingPercent == 62)
        #expect(devinSnap.extraSpendText?.contains("$12.50") == true)
    }

    @Test("Parses Kiro, Z.AI, MiniMax, Kimi Code, and Ollama Cloud subscription responses")
    func parsesKiroZAIMiniMaxKimiOllama() {
        let now = Date(timeIntervalSince1970: 1_760_000_000)

        // Kiro
        let kiroJSON = """
        {
            "nextDateReset": 1762000000,
            "usageBreakdownList": [
                {
                    "resourceType": "CREDIT",
                    "usageLimitWithPrecision": 500,
                    "currentUsageWithPrecision": 150,
                    "currentOveragesWithPrecision": 0,
                    "currency": "USD"
                }
            ]
        }
        """
        let kiroSnap = SubscriptionUsageParser.parseKiroUsage(
            data: Data(kiroJSON.utf8),
            account: TrackedAccount.subscription(provider: .kiro, authMode: .localApp),
            now: now
        )
        #expect(kiroSnap.status == .ok)
        #expect(kiroSnap.primaryQuotaWindow?.remainingPercent == 70)
        #expect(kiroSnap.primaryQuotaWindow?.detailText == "350 / 500 credits left")

        // Z.AI
        let zaiJSON = """
        {
            "success": true,
            "data": {
                "limits": [
                    {"type": "TOKENS_LIMIT", "unit": 3, "number": 5, "percentage": 28, "nextResetTime": 1760018000000},
                    {"type": "TOKENS_LIMIT", "unit": 6, "number": 1, "percentage": 14, "nextResetTime": 1760500000000},
                    {"type": "TIME_LIMIT", "currentValue": 20, "usage": 100}
                ]
            }
        }
        """
        let zaiPlan = SubscriptionUsageParser.parseZAIPlan(from: Data(#"{"data":[{"productName":"GLM Pro"}]}"#.utf8))
        #expect(zaiPlan == "GLM Pro")
        let zaiSnap = SubscriptionUsageParser.parseZAIUsage(
            data: Data(zaiJSON.utf8),
            planName: zaiPlan,
            account: TrackedAccount.subscription(provider: .zai, authMode: .manualToken),
            now: now
        )
        #expect(zaiSnap.quotaWindows?.count == 3)
        #expect(zaiSnap.primaryQuotaWindow?.label == "Session")
        #expect(zaiSnap.primaryQuotaWindow?.remainingPercent == 72)

        // MiniMax (current_*_usage_count reports remaining count)
        let miniMaxJSON = """
        {
            "base_resp": {"status_code": 0, "status_msg": "success"},
            "model_remains": [
                {
                    "model_name": "MiniMax-M2.5",
                    "current_interval_total_count": 300,
                    "current_interval_usage_count": 210,
                    "end_time": 1760018000000,
                    "current_weekly_total_count": 3000,
                    "current_weekly_usage_count": 2400,
                    "weekly_end_time": 1760500000000
                }
            ]
        }
        """
        let mmSnap = SubscriptionUsageParser.parseMiniMaxUsage(
            data: Data(miniMaxJSON.utf8),
            account: TrackedAccount.subscription(provider: .minimax, authMode: .manualToken),
            now: now
        )
        #expect(mmSnap.status == .ok)
        #expect(mmSnap.quotaWindows?.count == 2)
        #expect(mmSnap.primaryQuotaWindow?.remainingPercent == 70)
        #expect(mmSnap.secondaryQuotaWindow?.remainingPercent == 80)

        // Kimi Code
        let kimiJSON = """
        {
            "user": {"membership": {"level": "LEVEL_ADVANCED"}},
            "usages": {
                "limit_5h": {"used_ratio": 0.25, "reset_time": "2025-10-09T14:00:00Z"},
                "limit_7d": {"used_ratio": 0.40, "reset_time": "2025-10-14T00:00:00Z"}
            }
        }
        """
        let kimiSnap = SubscriptionUsageParser.parseKimiCodeUsage(
            data: Data(kimiJSON.utf8),
            account: TrackedAccount.subscription(provider: .kimi, authMode: .manualToken),
            now: now
        )
        #expect(kimiSnap.planName == "Allegro")
        #expect(kimiSnap.primaryQuotaWindow?.remainingPercent == 75)
        #expect(kimiSnap.secondaryQuotaWindow?.remainingPercent == 60)

        // Ollama Cloud
        let ollamaJSON = """
        {
            "included": {
                "session": {"remaining_percent": 82, "resets_at": "2025-10-09T15:00:00Z"},
                "weekly": {"remaining_percent": 68, "resets_at": "2025-10-14T00:00:00Z"}
            },
            "purchased": {"balance_usd": 14.50}
        }
        """
        let ollamaPlan = SubscriptionUsageParser.parseOllamaPlan(from: Data(#"{"Plan":"pro"}"#.utf8))
        #expect(ollamaPlan == "Pro")
        let ollamaSnap = SubscriptionUsageParser.parseOllamaUsage(
            data: Data(ollamaJSON.utf8),
            planName: ollamaPlan,
            account: TrackedAccount.subscription(provider: .ollama, authMode: .manualToken),
            now: now
        )
        #expect(ollamaSnap.planName == "Pro")
        #expect(ollamaSnap.primaryQuotaWindow?.remainingPercent == 82)
        #expect(ollamaSnap.extraSpendText?.contains("$14.50") == true)
    }

    @Test("Detects exact duplicates vs multi-account same-provider additions cleanly")
    func detectsDuplicateAccounts() {
        let existingCG = TrackedAccount.subscription(
            provider: .chatgpt,
            displayName: "ChatGPT",
            authMode: .localApp,
            accountEmail: "dev@example.com"
        )
        let existingAPI = TrackedAccount(
            displayName: "OpenUncensored",
            presetID: "openuncensored",
            endpointURL: "https://api.openuncensored.com/v1/credits"
        )
        let secrets: [UUID: String] = [
            existingCG.id: SubscriptionTokenBundle(accessToken: "tok_cg_1", accountLabel: "dev@example.com").encodedString(),
            existingAPI.id: "sk-ou-same-key"
        ]

        // 1. Exact duplicate subscription (same email, case-insensitive)
        let dupSameEmail = TrackedAccount.subscription(
            provider: .chatgpt,
            displayName: "ChatGPT Copy",
            authMode: .oauth,
            accountEmail: "DEV@example.com"
        )
        let emailMatch = TrackedAccount.findDuplicate(
            candidate: dupSameEmail,
            candidateSecret: "tok_other",
            in: [existingCG, existingAPI],
            secretProvider: { secrets[$0] }
        )
        #expect(emailMatch?.severity == .exactAccount)
        #expect(emailMatch?.existing.id == existingCG.id)

        // 2. Exact duplicate subscription (both using local CLI)
        let dupLocal = TrackedAccount.subscription(
            provider: .chatgpt,
            displayName: "ChatGPT Local",
            authMode: .localApp,
            accountEmail: nil
        )
        let localMatch = TrackedAccount.findDuplicate(
            candidate: dupLocal,
            in: [existingCG],
            secretProvider: { secrets[$0] }
        )
        #expect(localMatch?.severity == .exactAccount)

        // 3. Same provider, different email + different token -> softer .sameProvider warning
        let secondWorkspace = TrackedAccount.subscription(
            provider: .chatgpt,
            displayName: "ChatGPT Work",
            authMode: .oauth,
            accountEmail: "work@company.com"
        )
        let workMatch = TrackedAccount.findDuplicate(
            candidate: secondWorkspace,
            candidateSecret: "tok_cg_work",
            in: [existingCG],
            secretProvider: { secrets[$0] }
        )
        #expect(workMatch?.severity == .sameProvider)

        // 4. Editing existing account never flags itself
        let selfMatch = TrackedAccount.findDuplicate(
            candidate: existingCG,
            candidateSecret: secrets[existingCG.id] ?? "",
            in: [existingCG],
            secretProvider: { secrets[$0] }
        )
        #expect(selfMatch == nil)

        // 5. Exact API duplicate (same endpoint + same API key) vs second API key
        let dupAPI = TrackedAccount(
            displayName: "OpenUncensored 2",
            presetID: "openuncensored",
            endpointURL: "https://api.openuncensored.com/v1/credits/"
        )
        let exactAPI = TrackedAccount.findDuplicate(
            candidate: dupAPI,
            candidateSecret: "sk-ou-same-key",
            in: [existingAPI],
            secretProvider: { secrets[$0] }
        )
        #expect(exactAPI?.severity == .exactAccount)

        let secondAPIKey = TrackedAccount.findDuplicate(
            candidate: dupAPI,
            candidateSecret: "sk-ou-different-key",
            in: [existingAPI],
            secretProvider: { secrets[$0] }
        )
        #expect(secondAPIKey?.severity == .sameProvider)
    }

    @Test("Formats 5h and Weekly quota labels and dual menu bar summary")
    func formatsQuotaDisplayAndMenuBarSummary() {
        let now = Date()
        let session = QuotaWindow(id: "session", label: "Session", usedPercent: 9, resetsAt: now.addingTimeInterval(3600), periodSeconds: 18_000)
        let weekly = QuotaWindow(id: "weekly", label: "Weekly", usedPercent: 15, resetsAt: now.addingTimeInterval(5 * 86_400), periodSeconds: 604_800)

        #expect(session.displayTitle == "5h Session")
        #expect(session.compactTag == "5h")
        #expect(weekly.displayTitle == "Weekly")
        #expect(weekly.compactTag == "7d")

        let dualSnap = BalanceSnapshot(
            accountID: UUID(),
            status: .ok,
            planName: "Plus",
            quotaWindows: [session, weekly]
        )
        #expect(dualSnap.compactMenuBarQuotaSummary() == "5h 91% · 7d 85%")

        let singleSnap = BalanceSnapshot(
            accountID: UUID(),
            status: .ok,
            planName: "Pro",
            quotaWindows: [QuotaWindow(id: "monthly", label: "Monthly", usedPercent: 36, periodSeconds: 2_592_000)]
        )
        #expect(singleSnap.compactMenuBarQuotaSummary() == "64%")

        let agySnap = BalanceSnapshot(
            accountID: UUID(),
            status: .ok,
            quotaWindows: [
                QuotaWindow(id: "gemini-5h", label: "Gemini 5h", usedPercent: 0, periodSeconds: 18_000),
                QuotaWindow(id: "gemini-weekly", label: "Gemini Weekly", usedPercent: 12, periodSeconds: 604_800),
                QuotaWindow(id: "3p-5h", label: "Claude / 3P 5h", usedPercent: 35, periodSeconds: 18_000)
            ]
        )
        #expect(agySnap.compactMenuBarQuotaSummary() == "5h 100% · 7d 88%")
    }

    @Test("Filters per-provider quota fields and decodes legacy AppPreferences cleanly")
    func filtersPerProviderFieldsAndDecodesLegacyPreferences() throws {
        let session = QuotaWindow(id: "session", label: "Session", usedPercent: 9, periodSeconds: 18_000)
        let weekly = QuotaWindow(id: "weekly", label: "Weekly", usedPercent: 15, periodSeconds: 604_800)
        let snap = BalanceSnapshot(accountID: UUID(), status: .ok, planName: "Plus", quotaWindows: [session, weekly])

        // Hide 5h -> only Weekly remains, menu bar tags it "7d 85%"
        var account = TrackedAccount.subscription(provider: .chatgpt, hiddenQuotaWindowIDs: ["session"])
        let weeklyOnly = account.visibleQuotaWindows(from: snap.quotaWindows)
        #expect(weeklyOnly.map(\.id) == ["weekly"])
        #expect(snap.compactMenuBarQuotaSummary(visibleWindows: weeklyOnly, metricStyle: .remaining) == "7d 85%")
        #expect(snap.compactMenuBarQuotaSummary(visibleWindows: weeklyOnly, metricStyle: .used) == "7d 15%")

        // Guardrail: if all windows hidden, falls back to first window instead of blank
        account.hiddenQuotaWindowIDs = ["session", "weekly"]
        #expect(account.visibleQuotaWindows(from: snap.quotaWindows).map(\.id) == ["session"])
        #expect(account.showExtraSpend == true)
        #expect(account.showBurnRate == true)

        // Legacy AppPreferences JSON with only original 3 keys decodes with safe defaults
        let legacyJSON = #"{"refreshIntervalMinutes":30,"menuBarDisplayMode":"pinnedAccount","notifyOnLowBalance":false}"#
        let prefs = try JSONDecoder().decode(AppPreferences.self, from: Data(legacyJSON.utf8))
        #expect(prefs.refreshIntervalMinutes == 30)
        #expect(prefs.menuBarDisplayMode == .pinnedAccount)
        #expect(prefs.notifyOnLowBalance == false)
        #expect(prefs.quotaMetricStyle == .remaining)
        #expect(prefs.showResetCountdown == true)
        #expect(prefs.showProgressBars == true)
        #expect(prefs.theme == .system)
        #expect(prefs.popoverDensity == .comfortable)
        #expect(prefs.gaugeColorStyle == .monochrome)
    }

    @Test("Formats single and multi-pin Menu Bar quota/balance readouts and defaults to pinnedAccount")
    func menuBarMultiPinReadoutFormatting() throws {
        #expect(AppPreferences().menuBarDisplayMode == .pinnedAccount)
        #expect(AppPreferences().menuBarLayoutStyle == .labeledTwoLine)

        let compactPrefs = AppPreferences(menuBarLayoutStyle: .compactTwoLine)
        let encoded = try JSONEncoder().encode(compactPrefs)
        let decoded = try JSONDecoder().decode(AppPreferences.self, from: encoded)
        #expect(decoded.menuBarLayoutStyle == .compactTwoLine)

        let pillPrefs = AppPreferences(menuBarLayoutStyle: .pillChips)
        let encodedPill = try JSONEncoder().encode(pillPrefs)
        let decodedPill = try JSONDecoder().decode(AppPreferences.self, from: encodedPill)
        #expect(decodedPill.menuBarLayoutStyle == .pillChips)
        #expect(MenuBarLayoutStyle.allCases == [.labeledTwoLine, .compactTwoLine, .pillChips])

        let session = QuotaWindow(id: "session", label: "Session", usedPercent: 9, periodSeconds: 18_000)
        let weekly = QuotaWindow(id: "weekly", label: "Weekly", usedPercent: 15, periodSeconds: 604_800)
        let subSnap = BalanceSnapshot(accountID: UUID(), status: .ok, planName: "Plus", quotaWindows: [session, weekly])
        let apiSnap = BalanceSnapshot(accountID: UUID(), remaining: 14.25, currency: "USD", status: .ok)

        #expect(subSnap.compactMenuBarQuotaSummary(metricStyle: .remaining) == "5h 91% · 7d 85%")
        #expect(subSnap.compactMultiPinMenuBarValue(metricStyle: .remaining) == "91%·85%")
        #expect(subSnap.compactMultiPinMenuBarValue(metricStyle: .used) == "9%·15%")
        #expect(subSnap.compactMultiPinMenuBarValue(visibleWindows: [session], metricStyle: .remaining) == "91%")
        #expect(apiSnap.compactMultiPinMenuBarValue(metricStyle: .remaining) == "$14.25")
    }

    @Test("Migrates legacy MenuBarDisplayMode values and ranks Most Urgent / Only When Low across Subscriptions and APIs")
    func menuBarDisplayModeAndUrgencyRanking() throws {
        // Legacy JSON migration
        let legacyLowest = try JSONDecoder().decode(AppPreferences.self, from: Data(#"{"menuBarDisplayMode":"lowestBalance"}"#.utf8))
        #expect(legacyLowest.menuBarDisplayMode == .mostUrgent)
        #expect(legacyLowest.hideMenuBarValues == false)

        let legacyTotal = try JSONDecoder().decode(AppPreferences.self, from: Data(#"{"menuBarDisplayMode":"totalUSD"}"#.utf8))
        #expect(legacyTotal.menuBarDisplayMode == .pinnedAccount)

        let privacyPrefs = AppPreferences(menuBarDisplayMode: .onlyWhenLow, hideMenuBarValues: true)
        let decodedPrivacy = try JSONDecoder().decode(AppPreferences.self, from: try JSONEncoder().encode(privacyPrefs))
        #expect(decodedPrivacy.menuBarDisplayMode == .onlyWhenLow)
        #expect(decodedPrivacy.hideMenuBarValues == true)
        #expect(MenuBarDisplayMode.allCases == [.pinnedAccount, .mostUrgent, .onlyWhenLow, .iconOnly])

        // Mixed accounts: ChatGPT (Sub), OpenUncensored (USD API), DeepSeek (CNY API), OpenAI Admin (MTD spend-only)
        let chatgpt = TrackedAccount.subscription(provider: .chatgpt, lowQuotaThresholdPercent: 15, sortOrder: 0)
        var openUncensored = TrackedAccount(
            displayName: "OpenUncensored",
            presetID: "openuncensored",
            endpointURL: "https://api.openuncensored.com/v1/credits",
            lowBalanceThreshold: 2.0,
            sortOrder: 1
        )
        var deepseekCNY = TrackedAccount(
            displayName: "DeepSeek",
            presetID: "deepseek",
            endpointURL: "https://api.deepseek.com/user/balance",
            defaultCurrency: "CNY",
            lowBalanceThreshold: 20.0,
            sortOrder: 2
        )
        let openaiAdmin = TrackedAccount(
            displayName: "OpenAI API",
            presetID: "openai-admin-costs",
            endpointURL: "https://api.openai.com/v1/organization/costs",
            sortOrder: 3
        )
        let all = [chatgpt, openUncensored, deepseekCNY, openaiAdmin]

        // 1. All healthy: ChatGPT at 21% beats OpenUncensored ($5 / $2 -> headroom 0.50) and ignores $0 MTD spend-only
        let healthySnaps: [UUID: BalanceSnapshot] = [
            chatgpt.id: BalanceSnapshot(accountID: chatgpt.id, status: .ok, quotaWindows: [QuotaWindow(id: "session", label: "Session", usedPercent: 79)]),
            openUncensored.id: BalanceSnapshot(accountID: openUncensored.id, remaining: 5.0, currency: "USD", status: .ok),
            deepseekCNY.id: BalanceSnapshot(accountID: deepseekCNY.id, remaining: 80.0, currency: "CNY", status: .ok),
            openaiAdmin.id: BalanceFetcher.makeAdminCostSnapshot(account: openaiAdmin, monthlySpend: 0.0)
        ]
        #expect(MenuBarAccountSelector.mostUrgentAccount(accounts: all, snapshots: healthySnaps)?.id == chatgpt.id)
        #expect(MenuBarAccountSelector.alertAccounts(accounts: all, snapshots: healthySnaps).isEmpty)

        // 2. Low balance comparison across currencies & %:
        //    DeepSeek CNY at ¥5 / ¥20 (0.25) beats ChatGPT at 10% / 15% (0.67) and OpenUncensored auth error
        let alertSnaps: [UUID: BalanceSnapshot] = [
            chatgpt.id: BalanceSnapshot(accountID: chatgpt.id, status: .lowBalance, quotaWindows: [QuotaWindow(id: "session", label: "Session", usedPercent: 90)]),
            openUncensored.id: BalanceSnapshot(accountID: openUncensored.id, currency: "USD", status: .authError),
            deepseekCNY.id: BalanceSnapshot(accountID: deepseekCNY.id, remaining: 5.0, currency: "CNY", status: .lowBalance),
            openaiAdmin.id: BalanceFetcher.makeAdminCostSnapshot(account: openaiAdmin, monthlySpend: 12.0)
        ]
        #expect(MenuBarAccountSelector.mostUrgentAccount(accounts: all, snapshots: alertSnaps)?.id == deepseekCNY.id)
        let alerts = MenuBarAccountSelector.alertAccounts(accounts: all, snapshots: alertSnaps)
        #expect(alerts.map(\.id) == [deepseekCNY.id, chatgpt.id, openUncensored.id])

        // 3. Depleted subscription always takes #1 urgency
        var depletedSnaps = alertSnaps
        depletedSnaps[chatgpt.id] = BalanceSnapshot(accountID: chatgpt.id, status: .depleted, quotaWindows: [QuotaWindow(id: "session", label: "Session", usedPercent: 100)])
        #expect(MenuBarAccountSelector.mostUrgentAccount(accounts: all, snapshots: depletedSnaps)?.id == chatgpt.id)

        // Silence unused mutability warnings cleanly
        openUncensored.isEnabled = true
        deepseekCNY.isEnabled = true
    }

    @Test("Computes QuotaWindow elapsed fraction and pacing status cleanly")
    func quotaWindowPacingMath() {
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        // 5h window (18,000s) with 2.5h (9,000s) remaining -> 50% elapsed
        let resetAt = now.addingTimeInterval(9_000)

        let fastWindow = QuotaWindow(id: "session", label: "Session", usedPercent: 75, resetsAt: resetAt, periodSeconds: 18_000)
        #expect(abs((fastWindow.elapsedFraction(now: now) ?? 0) - 0.50) < 0.001)
        #expect(fastWindow.paceStatus(now: now) == .fastPace)

        let onPaceWindow = QuotaWindow(id: "session", label: "Session", usedPercent: 52, resetsAt: resetAt, periodSeconds: 18_000)
        #expect(onPaceWindow.paceStatus(now: now) == .onPace)

        let underPaceWindow = QuotaWindow(id: "session", label: "Session", usedPercent: 20, resetsAt: resetAt, periodSeconds: 18_000)
        #expect(underPaceWindow.paceStatus(now: now) == .underPace)

        let noPeriodWindow = QuotaWindow(id: "session", label: "Session", usedPercent: 50, resetsAt: resetAt, periodSeconds: nil)
        #expect(noPeriodWindow.elapsedFraction(now: now) == nil)
        #expect(noPeriodWindow.paceStatus(now: now) == nil)
    }

    @Test("Treats nil lowThresholdPercent as alerts off, ignores epoch-zero dates, and parses MiniMax ms accurately")
    func subscriptionParserHardeningRegressions() {
        let now = Date(timeIntervalSince1970: 1_760_000_000)

        // 1. lowThresholdPercent == nil disables lowBalance alerts (only depleted <= 0.1 triggers)
        let lowWindow = QuotaWindow(id: "session", label: "Session", usedPercent: 90)
        #expect(SubscriptionUsageParser.computeSubscriptionStatus(windows: [lowWindow], lowThresholdPercent: 15) == .lowBalance)
        #expect(SubscriptionUsageParser.computeSubscriptionStatus(windows: [lowWindow], lowThresholdPercent: nil) == .ok)
        let depletedWindow = QuotaWindow(id: "session", label: "Session", usedPercent: 100)
        #expect(SubscriptionUsageParser.computeSubscriptionStatus(windows: [depletedWindow], lowThresholdPercent: nil) == .depleted)

        // 2. parseFlexibleDate rejects 0 / negative sentinel timestamps
        #expect(SubscriptionUsageParser.parseFlexibleDate(0) == nil)
        #expect(SubscriptionUsageParser.parseFlexibleDate(-100) == nil)
        #expect(SubscriptionUsageParser.parseFlexibleDate("0") == nil)

        // 3. MiniMax remains_time under 100s (45,000 ms) converts to 45s instead of 45,000s
        let miniMaxAccount = TrackedAccount.subscription(provider: .minimax, authMode: .manualToken)
        let miniMaxJSON = """
        {
          "model_remains": [
            {
              "current_interval_used_percent": 30,
              "remains_time": 45000
            }
          ]
        }
        """.data(using: .utf8)!
        let parsedMiniMax = SubscriptionUsageParser.parseMiniMaxUsage(data: miniMaxJSON, account: miniMaxAccount, now: now)
        let delta = parsedMiniMax.quotaWindows?.first?.resetsAt?.timeIntervalSince(now) ?? -1
        #expect(abs(delta - 45.0) < 0.01)

        // 4. Default quota window IDs match parsed IDs for Gemini and Grok
        #expect(SubscriptionProvider.gemini.defaultQuotaWindowSpecs.map(\.id) == ["pro", "flash", "flash-lite"])
        #expect(SubscriptionProvider.grok.defaultQuotaWindowSpecs.map(\.id) == ["weekly"])
    }

    @Test("Marks depleted quota with time remaining as fastPace and labels Z.AI Daily/Monthly limits accurately")
    func depletedPaceAndZAIDailyMonthlyLabels() {
        let now = Date(timeIntervalSince1970: 1_760_000_000)

        // 100% used (0% left) with 16h remaining in a 7d window (elapsed ~90%) must be .fastPace, not .onPace
        let depletedEarly = QuotaWindow(
            id: "weekly",
            label: "Weekly",
            usedPercent: 100,
            resetsAt: now.addingTimeInterval(16 * 3600),
            periodSeconds: 604_800
        )
        #expect(depletedEarly.paceStatus(now: now) == .fastPace)

        // Z.AI unit 3 = Session (5h), unit 4 = Daily (1d), unit 6 = Weekly (7d), unit 5 = Monthly (30d)
        let zaiAccount = TrackedAccount.subscription(provider: .zai, authMode: .manualToken)
        let zaiJSON = """
        {
          "code": 200,
          "data": {
            "limits": [
              { "type": "TOKENS_LIMIT", "unit": 3, "number": 5, "percentage": 20 },
              { "type": "TOKENS_LIMIT", "unit": 4, "number": 1, "percentage": 40 },
              { "type": "TOKENS_LIMIT", "unit": 6, "number": 1, "percentage": 60 },
              { "type": "TOKENS_LIMIT", "unit": 5, "number": 1, "percentage": 80 }
            ]
          }
        }
        """.data(using: .utf8)!
        let parsed = SubscriptionUsageParser.parseZAIUsage(data: zaiJSON, account: zaiAccount, now: now)
        #expect(parsed.quotaWindows?.map(\.label) == ["Session", "Daily", "Weekly", "Monthly"])
    }

    @Test("Refuses to fabricate 100% remaining when Cursor or Kimi returns only a limit without usage data (B10)")
    func doesNotFabricate100PercentRemainingWhenUsageMissing() {
        let cursorAccount = TrackedAccount.subscription(provider: .cursor, authMode: .manualToken)
        let cursorOnlyLimit = #"{"planUsage":{"limit":100}}"#.data(using: .utf8)!
        let cursorSnap = SubscriptionUsageParser.parseCursorUsage(data: cursorOnlyLimit, account: cursorAccount)
        #expect(cursorSnap.status == .parseError)

        let kimiAccount = TrackedAccount.subscription(provider: .kimi, authMode: .manualToken)
        let kimiOnlyLimit = #"{"usages":[{"scope":"FEATURE_CODING","detail":{"limit":100}}]}"#.data(using: .utf8)!
        let kimiSnap = SubscriptionUsageParser.parseKimiCodeUsage(data: kimiOnlyLimit, account: kimiAccount)
        #expect(kimiSnap.status == .parseError)
    }

    @Test("LoopbackOAuthServer installs newConnectionHandler before starting and receives callback cleanly (A02)")
    func loopbackOAuthServerAcceptsCallbackWithoutEINVAL() async throws {
        let server = try await LoopbackOAuthServer.start(
            expectedState: "state-xyz-123",
            port: 0,
            path: "/callback",
            redirectHost: "127.0.0.1"
        )
        defer { server.stop() }

        #expect(server.port > 0)
        #expect(server.redirectURI == "http://127.0.0.1:\(server.port)/callback")

        let codeTask = Task { try await server.waitForCode() }

        // Fire a real loopback HTTP GET callback matching expected state
        let callbackURL = URL(string: "http://127.0.0.1:\(server.port)/callback?code=auth-code-999&state=state-xyz-123")!
        let (_, response) = try await URLSession.shared.data(from: callbackURL)
        #expect((response as? HTTPURLResponse)?.statusCode == 200)

        let code = try await codeTask.value
        #expect(code == "auth-code-999")
    }

    @Test("Both ChatGPT and Copilot device-code flows increase polling interval by 5s on slow_down (B11)")
    func deviceFlowsHonorRFC8628SlowDownIncrement() async throws {
        final class SlowDownClock: @unchecked Sendable {
            private let lock = NSLock()
            private var times: [Double] = []
            func record() -> Int {
                lock.lock()
                defer { lock.unlock() }
                times.append(ProcessInfo.processInfo.systemUptime)
                return times.count
            }
            var intervals: [Double] {
                lock.lock()
                defer { lock.unlock() }
                return zip(times, times.dropFirst()).map { $1 - $0 }
            }
        }

        final class SlowDownProtocol: URLProtocol, @unchecked Sendable {
            nonisolated(unsafe) static var handler: (@Sendable (URLRequest) -> (HTTPURLResponse, Data))?
            override class func canInit(with request: URLRequest) -> Bool { true }
            override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
            override func startLoading() {
                guard let handler = Self.handler else {
                    client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                    return
                }
                let (resp, data) = handler(request)
                client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
                client?.urlProtocol(self, didLoad: data)
                client?.urlProtocolDidFinishLoading(self)
            }
            override func stopLoading() {}
        }

        for useChatGPT in [true, false] {
            let clock = SlowDownClock()
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [SlowDownProtocol.self]
            let client = SubscriptionOAuthClient(session: URLSession(configuration: config))
            SlowDownProtocol.handler = { req in
                let step = clock.record()
                let body: String
                switch step {
                case 1:
                    body = #"{"verification_uri":"https://test.invalid","interval":1,"device_auth_id":"QA","device_code":"QA","user_code":"QA"}"#
                case 2:
                    body = #"{"error":"slow_down"}"#
                default:
                    body = #"{"error":"expired_token"}"#
                }
                let resp = HTTPURLResponse(url: req.url!, statusCode: step == 1 ? 200 : 400, httpVersion: nil, headerFields: nil)!
                return (resp, Data(body.utf8))
            }
            do {
                if useChatGPT {
                    _ = try await client.signInChatGPTDeviceFlow(onPrompt: { _ in })
                } else {
                    _ = try await client.signIn(
                        provider: .copilot,
                        onPrompt: { _ in },
                        pastedCodes: AsyncStream { $0.finish() }
                    )
                }
                Issue.record("Expected expired_token error")
            } catch SubscriptionLoginError.expired {
                // Expected
            }
            let intervals = clock.intervals
            #expect(intervals.count == 2)
            // Initial interval is 1s (clamped to min 1s or 3s); after slow_down it MUST increase by >= 5s
            #expect(intervals[1] - intervals[0] >= 4.8)
        }
    }
}
