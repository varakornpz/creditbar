# CreditBar

**Native macOS Menu Bar, Desktop Widget, and Dashboard for tracking AI API credit balances.**

[![macOS 14+](https://img.shields.io/badge/macOS-14.0%2B-000000?logo=apple)](https://www.apple.com/macos/)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)](https://swift.org)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![CI](https://github.com/varakornpz/creditbar/actions/workflows/ci.yml/badge.svg)](https://github.com/varakornpz/creditbar/actions/workflows/ci.yml)

CreditBar keeps all your prepaid AI API credits and proxy quotas visible at a glance — **OpenUncensored**, **OpenRouter**, **DeepSeek**, **SiliconFlow**, **Moonshot / Kimi**, **NanoGPT**, **OneAPI / NewAPI**, and **any custom JSON REST endpoint** — designed to blend cleanly into native macOS.

---

## Why CreditBar?

Most AI quota trackers focus on subscription tools (Claude Pro, Cursor, ChatGPT) and don't support prepaid API keys or self-hosted proxies. CreditBar is built specifically for developers juggling multiple pay-as-you-go API keys:

- **Headerless Menu Bar Popover:** Opens directly into your provider balances with hidden scrollbars, dynamic screen-aware height (expanding cleanly up to your display's visible height), and a compact single-row footer.
- **Native macOS Desktop Widgets (`WidgetKit`):** Small (up to 5 providers), Medium (adaptive 1- or 2-column grid, up to 10 providers), and Large (up to 10 providers) widgets with minimal monochrome brand marks.
- **Full Dashboard Window:** When tracking many keys, open the full macOS window for combined totals across currencies, 7-day balance trends, searchable filtering, daily burn rate, and estimated runway.
- **Prepaid Wallets vs. Capped Limits:** Open-ended prepaid wallets (like OpenUncensored, DeepSeek, or NanoGPT) display remaining balance, burn rate, and estimated days remaining — never a fake percentage bar — with an optional user-defined **Reference Budget** if you want a gauge.
- **Config-Driven JSON Presets + Live JSON Inspector:** Paste any endpoint and API key, click **Test connection**, inspect the live JSON response, and click any discovered numeric field to map its JSONPath automatically.
- **Isolated Offline Demo Mode:** Try Refresh, Test Connection, simulated top-ups, and Desktop Widget previews offline without touching your real accounts or Keychain.

---

## Supported Providers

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
