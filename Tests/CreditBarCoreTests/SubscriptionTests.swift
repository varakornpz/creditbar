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
}
