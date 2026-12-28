# CreditBar

**Native macOS Menu Bar, Desktop Widget, and Dashboard for tracking AI subscriptions and API credit balances.**

[![macOS 14+](https://img.shields.io/badge/macOS-14.0%2B-000000?logo=apple)](https://www.apple.com/macos/)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)](https://swift.org)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![CI](https://github.com/varakornpz/creditbar/actions/workflows/ci.yml/badge.svg)](https://github.com/varakornpz/creditbar/actions/workflows/ci.yml)

CreditBar keeps your **15 AI subscriptions** (ChatGPT, Claude, Antigravity, Cursor, GitHub Copilot, Gemini CLI, Grok, OpenCode Go, Amp, Devin, Kiro, Z.AI, MiniMax, Kimi Code, Ollama Cloud) and your **API credits and monthly spend** (OpenAI Admin, Claude Admin, OpenUncensored, OpenRouter, DeepSeek, SiliconFlow, Moonshot, NanoGPT, OneAPI / NewAPI, or any custom JSON REST endpoint) in one native SwiftUI app.

[Getting Started](#getting-started) · [Features](#features) · [Supported Providers](#supported-providers) · [Security](#security--privacy) · [Development](#development) · [Contributing](#contributing)

---

## Getting Started

### Download (`.dmg`)

1. Download the latest `CreditBar-*-universal.dmg` and its matching `.sha256` file (Apple Silicon and Intel Macs, macOS 14.0+) from [GitHub Releases](https://github.com/varakornpz/creditbar/releases).
2. Optional (recommended): verify the download integrity before opening:
   ```bash
   shasum -a 256 -c CreditBar-*-universal.dmg.sha256
   ```
3. Open the `.dmg` and drag **CreditBar.app** into **Applications**.
4. **First launch (unsigned ad-hoc build):** CreditBar is an indie open-source project and isn't signed or notarized with a paid Apple Developer ID yet, so macOS will show an "unidentified developer" warning the first time you open it. Because unsigned builds bypass Apple notarization checks, always download directly from GitHub Releases and verify the SHA-256 checksum above (or build from source below). To allow the app, open **System Settings -> Privacy & Security -> Open Anyway**.
5. **Desktop Widgets:** Right-click your macOS desktop, choose **Edit Widgets...**, and search for **CreditBar** (Small, Medium, or Large).

### Build from Source (Xcode 16+ / Swift 6)

```bash
git clone https://github.com/varakornpz/creditbar.git
cd creditbar
open CreditBar.xcodeproj
```

Select the **CreditBar** scheme and press **Cmd + R**. It uses ad-hoc signing, so you don't need a paid Apple Developer account.

---

## Features

- **15 AI Subscriptions + API Credits Together:** Track 5h Session, 24h Daily, 7d Weekly, and Monthly quota windows with live reset countdowns alongside prepaid API wallets and official OpenAI / Claude Admin monthly spend.
- **Live Menu Bar Readouts & Privacy Mode:** Choose from 4 display modes (`Pinned providers`, `Most urgent`, `Only when low`, `Icon only`) and 3 styles (`Labeled`, `Compact`, and `Pill Chips` with adaptive contrast on light or dark wallpapers). Press `Shift+Cmd+P` to hide Menu Bar numbers while screen-sharing.
- **Quick Popover Controls:** Click any provider in the Menu Bar popover to inspect quotas, toggle visible windows, pin to the Menu Bar, or adjust low-balance alerts directly inside the popover (`Cmd+[` goes back).
- **Full Dashboard:** Overview summary, 7-day portfolio balance trend, per-provider 7D/30D history charts with low-alert lines, quota pace countdowns with clock markers, and CSV export.
- **Quiet in the Dock:** Stays in the Menu Bar when all windows are closed, and appears in the Dock and `Cmd+Tab` only while Dashboard, Settings, or Add Provider is open (with an option in Settings to keep the Dock icon visible).
- **Interactive Desktop Widgets (`WidgetKit`):** Small, Medium, and Large widgets with monochrome brand marks, reset countdowns, burn rate, and one-click deep links straight to the provider in CreditBar.
- **Prepaid Wallets, Admin Cost Trackers & Live JSON Inspector:** Prepaid wallets display remaining balance, daily burn rate, and estimated days left, with an optional Reference Budget if you want a progress bar. Official OpenAI and Claude Admin presets track month-to-date USD spend, or remaining monthly budget when a Reference Budget is set. For any custom REST API, click **Test Connection** and pick fields directly in the Live JSON Inspector.
- **Automatic Updates:** Get notified inside the app when a new version is available and download it in one click, or check manually anytime from **CreditBar -> Check for Updates...** (configurable in **Settings -> General**).

---

## Supported Providers

### AI Subscriptions (15 Built-In)

| Provider | Sign-In / Auth Options | Metrics Tracked |
| :--- | :--- | :--- |
| **ChatGPT (Plus / Pro / Team)** | Browser OAuth PKCE, Device Flow, Codex CLI (`~/.codex/auth.json`), or Token | 5h Session %, 7d Weekly %, reset countdowns, plan tier, extra credits |
| **Claude (Pro / Max / Team)** | Browser OAuth PKCE, Claude Code (`~/.claude/.credentials.json`), or Token | 5h Session %, 7d Weekly %, Sonnet window, extra usage spend |
| **Antigravity** | Local Antigravity CLI (`agy usage --json`) auto-detection | Gemini 5h %, Gemini Weekly %, Argon Weekly %, Claude / 3P 5h & Weekly % |
| **Cursor (Pro / Ultra / Teams)** | Browser Login, local Cursor Desktop app, or Token | Plan usage %, model pools, on-demand spend, billing cycle reset |
| **GitHub Copilot (Pro / Business)** | GitHub Device Flow, local `~/.config/github-copilot`, or Token | Monthly Premium / Chat / Completions %, remaining requests, reset date |
| **Gemini CLI** | Local Gemini CLI (`~/.gemini/oauth_creds.json`) or OAuth Token | Gemini Pro, Gemini Flash, and Flash Lite daily % quotas + resets |
| **Grok (SuperGrok / xAI)** | xAI OAuth Device Flow or Token | Weekly quota %, reset countdown, plan tier, pay-as-you-go cap |
| **OpenCode Go** | OpenCode Device Flow (with workspace `org_id`) or API Key | 5h Session %, 7d Weekly %, Monthly %, plan tier |
| **Amp** | Amp Device Flow (WorkOS refresh) or Token | Agent usage $, Orb hours, Amp Free daily %, individual credits |
| **Devin** | Browser OAuth PKCE (`127.0.0.1` loopback) or Session Token | Daily %, Weekly %, plan name, extra usage balance |
| **Kiro (AWS)** | Local Kiro CLI (`kiro-cli/data.sqlite3`) or Access Token | Monthly credits %, bonus grants, overage charges, reset date |
| **Z.AI (GLM Coding Plan)** | API Key | 5h Session %, Weekly %, Web Searches quota, plan name |
| **MiniMax (Coding / Token Plan)** | API Key (Global & China mainland auto-fallback) | 5h Session %, Weekly %, remaining counts, reset countdowns |
| **Kimi Code** | API Key (`kimi.ai` & `kimi.com` auto-fallback) | 5h Session %, 7d Weekly %, Monthly %, membership tier |
| **Ollama Cloud** | API Key | 5h Session %, Weekly %, Monthly $ allowance, purchased credits |

### API Credits & Cost Trackers (11 Presets + Custom JSON)

| Provider | Billing Style | Method | Default Endpoint |
| :--- | :--- | :--- | :--- |
| **OpenUncensored** | Prepaid wallet | `GET` | `https://api.openuncensored.com/v1/credits` |
| **OpenRouter (Credits)** | Cumulative credits | `GET` | `https://openrouter.ai/api/v1/credits` |
| **OpenRouter (Key Limit)** | Key cap | `GET` | `https://openrouter.ai/api/v1/key` |
| **OpenAI API (Admin)** | Monthly spend / budget | `GET` | `https://api.openai.com/v1/organization/costs` (`sk-admin-...`) |
| **Claude API (Admin)** | Monthly spend / budget | `GET` | `https://api.anthropic.com/v1/organizations/cost_report` (`sk-ant-admin-...`) |
| **DeepSeek** | Prepaid wallet (USD/CNY) | `GET` | `https://api.deepseek.com/user/balance` |
| **SiliconFlow (CN)** | Prepaid wallet (CNY) | `GET` | `https://api.siliconflow.cn/v1/user/info` |
| **Moonshot / Kimi (Global)** | Prepaid wallet (USD) | `GET` | `https://api.moonshot.ai/v1/users/me/balance` |
| **Moonshot / Kimi (CN)** | Prepaid wallet (CNY) | `GET` | `https://api.moonshot.cn/v1/users/me/balance` |
| **NanoGPT** | Prepaid wallet | `POST` | `https://api.nano-gpt.com/api/check-balance` (`x-api-key`) |
| **OneAPI / NewAPI Proxy** | Proxy quota | `GET` | Custom `/v1/dashboard/billing/credit_grants` |
| **Custom JSON Endpoint** | Any REST API | `GET`/`POST` | Custom URL, headers, body & JSONPath |

You can also **Import / Export Preset JSON files** from the Dashboard to share custom provider definitions.

---

## Security & Privacy

- **100% Local-First:** No backend servers, no user accounts, and no analytics or telemetry. All requests go directly from your Mac to your configured provider endpoints.
- **Single macOS Keychain Vault:** API keys and OAuth tokens are stored together in one macOS Keychain item under `com.creditbar.apikeys`, so macOS prompts for Keychain access at most once after an app update instead of once per provider.
- **Direct Local CLI Reads:** Subscriptions using local apps or CLIs (such as Codex CLI, Claude Code, Antigravity CLI, Gemini CLI, Cursor, and Kiro) read live local credentials directly without duplicating them into Keychain.
- **Verified Updates:** Update checks run over HTTPS only, and every downloaded `.dmg` is verified against its published SHA-256 checksum before opening.

See [SECURITY.md](SECURITY.md) for full details.

---

## Development

```bash
# Run unit tests (Swift Testing)
swift test

# Package a styled Universal (arm64 + x86_64) Release .dmg, SHA-256, and latest.json into dist/
./scripts/package_dmg.sh 0.1.0

# Build a local DMG with offline Demo Mode enabled (-D CREDITBAR_DEMO)
ENABLE_DEMO=1 ./scripts/package_dmg.sh 0.1.0

# Regenerate CreditBar.xcodeproj after adding or removing Swift or SVG files
python3 scripts/generate_xcodeproj.py
```

Production release builds exclude Demo Mode at compile time (`#if CREDITBAR_DEMO`). If you host your own update feed, override `CreditBarUpdateFeedURL` in `Sources/CreditBarApp/Resources/Info.plist`.

### Project Structure

```text
├── Package.swift                                  # SwiftPM manifest for CreditBarCore + tests
├── CreditBar.xcodeproj                            # Native macOS App + WidgetKit Extension project
├── scripts/
│   ├── generate_xcodeproj.py                      # Deterministic Xcode project generator
│   ├── generate_app_icon.swift                    # Compiles AppIcon.svg into multi-size AppIcon.icns
│   ├── generate_dmg_background.swift              # Generates Retina (@1x/@2x) DMG installer background
│   ├── generate_dmg_dsstore.py                    # Headless .DS_Store layout generator fallback for CI
│   └── package_dmg.sh                             # Builds styled Universal .dmg, SHA-256, and latest.json
├── Sources/
│   ├── CreditBarCore/
│   │   ├── Assets/ProviderMarks.swift             # Optical-bounds monochrome SVG template renderer
│   │   ├── Demo/DemoEnvironment.swift             # Isolated offline DemoBalanceFetcher & fixtures
│   │   ├── Engine/                                # JSONPathExtractor, BalanceFetcher, PresetCatalog
│   │   ├── Models/                                # ProviderPreset, TrackedAccount, BalanceSnapshot, SubscriptionTypes
│   │   ├── Storage/                               # KeychainSecretStore, SharedStore, Formatting
│   │   ├── Subscriptions/                         # LocalCredentialDetector, OAuth login, usage parsers & fetcher
│   │   ├── Updates/AppUpdater.swift               # SemVer parser, latest.json checker, SHA-256 DMG verifier
│   │   └── Resources/                             # default-presets.json & monochrome ProviderIcons/*.svg
│   ├── CreditBarApp/                              # MenuBarExtra, Popover, Dashboard, Detail Panel, Editor, Settings
│   └── CreditBarWidget/                           # WidgetKit Desktop Widgets (Small / Medium / Large)
└── Tests/CreditBarCoreTests/                      # Unit tests (Swift Testing)
```

---

## Contributing

Contributions are welcome, especially new provider presets and monochrome SVG icons. See [CONTRIBUTING.md](CONTRIBUTING.md) for a step-by-step guide, or open a [Provider Preset Request](https://github.com/varakornpz/creditbar/issues/new?template=provider_request.yml).

## License

MIT. See [LICENSE](LICENSE).
