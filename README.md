# CreditBar

**Native macOS Menu Bar, Desktop Widget, and Dashboard for tracking AI subscriptions and prepaid API credit balances.**

[![macOS 14+](https://img.shields.io/badge/macOS-14.0%2B-000000?logo=apple)](https://www.apple.com/macos/)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)](https://swift.org)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![CI](https://github.com/varakornpz/creditbar/actions/workflows/ci.yml/badge.svg)](https://github.com/varakornpz/creditbar/actions/workflows/ci.yml)

CreditBar keeps both your **15+ AI subscriptions** (**ChatGPT Plus/Pro**, **Claude Pro/Max**, **Antigravity**, **Cursor**, **GitHub Copilot**, **Gemini CLI**, **Grok**, **OpenCode Go**, **Amp**, **Devin**, **Kiro**, **Z.AI**, **MiniMax**, **Kimi Code**, **Ollama Cloud**) and your **prepaid AI API credits** (**OpenUncensored**, **OpenRouter**, **DeepSeek**, **SiliconFlow**, **Moonshot**, **NanoGPT**, **OneAPI / NewAPI**, and **any custom JSON REST endpoint**) visible at a glance — designed to blend seamlessly into native macOS.

---

## Why CreditBar?

Most AI trackers handle either consumer subscriptions *or* one specific API provider. CreditBar unifies both in one quiet, native SwiftUI app:

- **15 AI Subscriptions + Prepaid APIs Together:** Track 5-hour Session, 24-hour Daily, 7-day Weekly, and Monthly quota windows with live reset countdowns across **ChatGPT**, **Claude**, **Antigravity**, **Cursor**, **GitHub Copilot**, **Gemini CLI**, **Grok**, **OpenCode Go**, **Amp**, **Devin**, **Kiro**, **Z.AI**, **MiniMax**, **Kimi Code**, and **Ollama Cloud** right alongside pay-as-you-go API wallets.
- **Headerless Menu Bar Popover:** Opens directly into your quotas and balances with hidden scrollbars, dynamic screen-aware height (expanding cleanly up to your display's visible height), and a compact footer with working Dashboard, Add, Refresh, Demo, and Settings actions.
- **Interactive macOS Desktop Widgets (`WidgetKit`):** Small, Medium, and Large headerless widgets with monochrome brand marks, reset countdowns, burn rate, and `creditbar://` deep links that jump directly to the clicked provider in CreditBar.
- **Native macOS Dashboard + Collapsible Inspector:** 2-column `NavigationSplitView` paired with macOS 14's native `.inspector`, proportional summary cards, responsive subscription cards, clean API credit ledger, 7-day balance trends, daily burn rate, and estimated runway.
- **Prepaid Wallets vs. Capped Limits:** Open-ended prepaid wallets (like OpenUncensored, DeepSeek, or NanoGPT) display remaining balance, burn rate, and estimated days remaining — never a fake percentage bar — with an optional user-defined **Reference Budget** if you want a gauge.
- **Config-Driven JSON Presets + Live JSON Inspector:** Paste any endpoint and API key, click **Test Connection**, inspect the live JSON response, and click any discovered numeric field to map its JSONPath automatically.
- **Isolated Offline Demo Mode:** Preview ChatGPT, Claude, Antigravity, prepaid APIs, Refresh, Test Connection, simulated top-ups, and Desktop Widgets offline without touching your real accounts or Keychain.

---

## Supported Providers

### AI Subscriptions (15 Built-In Providers — Quotas & Reset Countdowns)

| Provider | Sign-In / Auth Options | Metrics Tracked |
| :--- | :--- | :--- |
| **ChatGPT (Plus / Pro / Team)** | Browser OAuth PKCE, Device Flow, Codex CLI (`~/.codex/auth.json`), or Token | 5h Session `%`, 7d Weekly `%`, reset countdowns, plan tier, extra credits |
| **Claude (Pro / Max / Team)** | Browser OAuth PKCE, Claude Code (`~/.claude/.credentials.json`), or Token | 5h Session `%`, 7d Weekly `%`, Sonnet window, extra usage spend |
| **Antigravity** | Local Antigravity CLI (`agy usage --json`) auto-detection | Gemini 5h `%`, Gemini Weekly `%`, Argon Weekly `%`, Claude / 3P 5h & Weekly `%` |
| **Cursor (Pro / Ultra / Teams)** | Browser Login, local Cursor Desktop app, or Token | Plan usage `%`, model pools, on-demand spend, billing cycle reset |
| **GitHub Copilot (Pro / Business)** | GitHub Device Flow, local `~/.config/github-copilot`, or Token | Monthly Premium / Chat / Completions `%`, remaining requests, reset date |
| **Gemini CLI** | Local Gemini CLI (`~/.gemini/oauth_creds.json`) or OAuth Token | Gemini Pro, Gemini Flash, and Flash Lite daily `%` quotas + resets |
| **Grok (SuperGrok / xAI)** | xAI OAuth Device Flow or Token | Weekly quota `%`, reset countdown, plan tier, pay-as-you-go cap |
| **OpenCode Go** | OpenCode Device Flow (with workspace `org_id`) or API Key | 5h Session `%`, 7d Weekly `%`, Monthly `%`, plan tier |
| **Amp** | Amp Device Flow (WorkOS refresh) or Token | Agent usage `$`, Orb hours, Amp Free daily `%`, individual credits |
| **Devin** | Browser OAuth PKCE (`127.0.0.1` loopback) or Session Token | Daily `%`, Weekly `%`, plan name, extra usage balance |
| **Kiro (AWS)** | Local Kiro CLI (`kiro-cli/data.sqlite3`) or Access Token | Monthly credits `%`, bonus grants, overage charges, reset date |
| **Z.AI (GLM Coding Plan)** | API Key | 5h Session `%`, Weekly `%`, Web Searches quota, plan name |
| **MiniMax (Coding / Token Plan)** | API Key (Global & China mainland auto-fallback) | 5h Session `%`, Weekly `%`, remaining counts, reset countdowns |
| **Kimi Code** | API Key (`kimi.ai` & `kimi.com` auto-fallback) | 5h Session `%`, 7d Weekly `%`, Monthly `%`, membership tier |
| **Ollama Cloud** | API Key | 5h Session `%`, Weekly `%`, Monthly `$` allowance, purchased credits |

### Prepaid & Pay-As-You-Go API Credits

| Provider | Billing Style | Method | Default Endpoint |
| :--- | :--- | :--- | :--- |
| **OpenUncensored** | Prepaid wallet | `GET` | `https://api.openuncensored.com/v1/credits` *(editable)* |
| **OpenRouter (Credits)** | Cumulative credits | `GET` | `https://openrouter.ai/api/v1/credits` |
| **OpenRouter (Key Limit)** | Key cap | `GET` | `https://openrouter.ai/api/v1/key` |
| **DeepSeek** | Prepaid wallet (USD/CNY) | `GET` | `https://api.deepseek.com/user/balance` |
| **SiliconFlow (Global & CN)** | Prepaid wallet (USD/CNY) | `GET` | `https://api.siliconflow.com/v1/user/info` |
| **Moonshot / Kimi (Global & CN)** | Prepaid wallet (USD/CNY) | `GET` | `https://api.moonshot.ai/v1/users/me/balance` |
| **NanoGPT** | Prepaid wallet | `POST` | `https://nano-gpt.com/api/check-balance` (`x-api-key`) |
| **OneAPI / NewAPI Proxy** | Proxy quota | `GET` | Custom `/v1/dashboard/billing/credit_grants` |
| **Custom JSON Endpoint** | Any REST API | `GET`/`POST` | Custom URL, header, body & JSONPath |

You can also **Import / Export Preset JSON files** directly from the Dashboard to share custom provider definitions.

---

## Security & Privacy

- **100% Local-First:** Zero backend servers, zero accounts, zero analytics or telemetry.
- **Keychain-Only Secrets:** API keys are saved strictly in the macOS Keychain (`com.creditbar.apikeys`) and never written to disk in plaintext.
- **Separated Demo Storage:** Demo Mode writes only to a temporary `creditbar-demo-state.json` file with an in-memory secret store and removes it automatically when you exit Demo Mode.

See [SECURITY.md](SECURITY.md) for full details.

---

## Getting Started

### Option 1: Download Pre-Built `.dmg` (No Xcode Needed)

1. Download the latest `CreditBar-*-universal.dmg` (supports both Apple Silicon and Intel Macs, macOS 14.0+) from [GitHub Releases](https://github.com/varakornpz/creditbar/releases).
2. Open the `.dmg` and drag **CreditBar.app** into **Applications**.
3. **Gatekeeper note (unsigned builds):** Until notarized with a paid Apple Developer ID certificate, macOS may block the first launch. Allow it via **System Settings -> Privacy & Security -> Open Anyway**, or run:
   ```bash
   xattr -cr /Applications/CreditBar.app
   ```
4. Once launched, right-click your macOS desktop -> **Edit Widgets…** -> search **CreditBar** to add a Small, Medium, or Large Desktop Widget.

### Option 2: Build & Run Locally (Xcode 16+ / Swift 6)

```bash
git clone https://github.com/varakornpz/creditbar.git
cd creditbar
open CreditBar.xcodeproj
```

Select the **CreditBar** scheme and press **Cmd + R** (uses ad-hoc signing — no paid Apple Developer account required).

### Command Line Testing, Build & DMG Packaging

```bash
# Run all Swift Testing unit tests (Core, JSONPath, Fetcher, SVG Marks, Demo Isolation)
swift test

# Package a Universal (arm64 + x86_64) Release .dmg locally into dist/
./scripts/package_dmg.sh 0.1.0

# Cut an automated GitHub Release with Universal .dmg + SHA-256 via GitHub Actions
git tag v0.1.0 && git push origin v0.1.0

# Regenerate CreditBar.xcodeproj after adding/removing Swift or SVG files
python3 scripts/generate_xcodeproj.py
```

---

## Project Structure

```text
├── Package.swift                                  # SwiftPM manifest for CreditBarCore + tests
├── CreditBar.xcodeproj                            # Native macOS App + WidgetKit Extension project
├── scripts/
│   ├── generate_xcodeproj.py                      # Deterministic Xcode project generator
│   ├── generate_app_icon.swift                    # Compiles AppIcon.svg into multi-size AppIcon.icns
│   └── package_dmg.sh                             # Builds Universal Release .dmg + SHA-256 checksum
├── Sources/
│   ├── CreditBarCore/
│   │   ├── Assets/ProviderMarks.swift             # Optical-bounds monochrome SVG template renderer
│   │   ├── Demo/DemoEnvironment.swift             # Isolated offline DemoBalanceFetcher & fixtures
│   │   ├── Engine/                                # JSONPathExtractor, BalanceFetcher, PresetCatalog
│   │   ├── Models/                                # ProviderPreset, TrackedAccount, BalanceSnapshot
│   │   ├── Storage/                               # KeychainSecretStore, SharedStore, Formatting
│   │   └── Resources/                             # default-presets.json & monochrome ProviderIcons/*.svg
│   ├── CreditBarApp/                              # MenuBarExtra, Dashboard, Detail Panel, JSON Inspector, Settings
│   └── CreditBarWidget/                           # WidgetKit Desktop Widgets (Small / Medium / Large)
└── Tests/CreditBarCoreTests/                      # Swift Testing suites
```

---

## Contributing

Contributions — especially new provider presets and monochrome SVG icons — are very welcome! See [CONTRIBUTING.md](CONTRIBUTING.md) for a step-by-step guide, or open a [Provider Preset Request](.github/ISSUE_TEMPLATE/provider_request.yml).

## License

MIT — see [LICENSE](LICENSE).
