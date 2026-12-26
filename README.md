# CreditBar

A native macOS **Menu Bar**, **Full Dashboard**, and **WidgetKit Desktop Widget** application for tracking prepaid AI API credit balances across multiple providers — including **OpenUncensored**, **OpenRouter**, **DeepSeek**, **SiliconFlow**, **Moonshot / Kimi**, **NanoGPT**, **OneAPI / NewAPI proxies**, and **any custom JSON endpoint**.

## Features

- **Menu Bar Tracker (`MenuBarExtra`)**: Live combined balance, pinned account, or lowest-balance readout right in your macOS menu bar.
- **Full Dashboard Window**: Open a full macOS window when managing many providers — combined USD balance summary, 7-day trend chart, searchable/filterable ledger, per-provider history chart, daily burn-rate & runway estimates, and low-balance notifications.
- **macOS Desktop & Notification Center Widget (`WidgetKit`)**: Native Small, Medium, and Large desktop widgets synced directly from the app.
- **Config-Driven Preset Engine**: Add or share providers as plain JSON specs (`Sources/CreditBarCore/Resources/default-presets.json`) without modifying Swift code.
- **Live Connection Tester & JSON Inspector**: Test any API key + endpoint inside the editor, inspect the pretty-printed JSON response, and click any discovered numeric field to map its JSONPath automatically.
- **Keychain-First Security**: API keys are stored exclusively in the macOS Keychain (`com.creditbar.apikeys`) and never written to disk in plaintext JSON.

## Built-in Provider Presets

| Provider | Method | Default Endpoint | Extraction |
| :--- | :--- | :--- | :--- |
| **OpenUncensored** | `GET` | `https://api.openuncensored.com/v1/credits` | Fallback JSONPaths (`balance`, `credits`, `remaining`, `data.balance`, …) — editable + live JSON inspector |
| **OpenRouter (Credits)** | `GET` | `https://openrouter.ai/api/v1/credits` | `data.total_credits - data.total_usage` |
| **OpenRouter (Key Limit)** | `GET` | `https://openrouter.ai/api/v1/key` | `data.limit_remaining` / `data.limit` |
| **DeepSeek** | `GET` | `https://api.deepseek.com/user/balance` | `balance_infos[0].total_balance` + dynamic currency |
| **SiliconFlow (Global & CN)** | `GET` | `https://api.siliconflow.com/v1/user/info` | `data.totalBalance` |
| **Moonshot / Kimi (Global & CN)** | `GET` | `https://api.moonshot.ai/v1/users/me/balance` | `data.available_balance` |
| **NanoGPT** | `POST` | `https://nano-gpt.com/api/check-balance` | `usd_balance` via `x-api-key` header |
| **OneAPI / NewAPI Proxy** | `GET` | Custom proxy `/v1/dashboard/billing/credit_grants` | `total_available` / `total_granted` |
| **Custom JSON Endpoint** | `GET`/`POST` | Any HTTPS REST endpoint | Custom header, prefix, body & JSONPath |

## Requirements

- macOS 14.0 (Sonoma) or newer
- Xcode 16+ / Swift 6

## Quick Start

### 1. Run Unit Tests (`CreditBarCore`)
```bash
swift test
```

### 2. Open and Run in Xcode (App + Desktop Widget)
```bash
open CreditBar.xcodeproj
```
Select the **CreditBar** scheme and press **Run (`Cmd + R`)**.

To build from the command line:
```bash
xcodebuild -project CreditBar.xcodeproj -scheme CreditBar -configuration Debug build
```

If you add or rename Swift files, regenerate the Xcode project cleanly with:
```bash
python3 scripts/generate_xcodeproj.py
```

## Signing & Desktop Widget Notes

- By default, the project uses ad-hoc signing (`CODE_SIGN_IDENTITY = "-"`) with **no provisioning profile required**, so you can build and run locally with **$0 Apple Developer cost**.
- The main app writes non-secret balance snapshots to `~/Library/Application Support/CreditBar/creditbar-state.json`, and the sandboxed `CreditBarWidgetExtension` reads that same file via a read-only home-relative exception (and automatically upgrades to an App Group container if you enable `group.com.creditbar.shared` for Mac App Store builds).
- API keys are stored strictly in the macOS Keychain (`com.creditbar.apikeys`) and are never written to the shared snapshot file.
- When distributing publicly outside the App Store, an Apple Developer Program membership ($99/year) is required for Developer ID signing and notarization to bypass macOS Gatekeeper warnings.

## Project Structure

```text
├── Package.swift                                  # SwiftPM package for CreditBarCore + unit tests
├── CreditBar.xcodeproj                            # Native macOS App + WidgetKit Extension project
├── scripts/generate_xcodeproj.py                  # Deterministic Xcode project generator
├── Sources/
│   ├── CreditBarCore/                             # Shared models, JSONPath engine, HTTP fetcher, Keychain & shared state
│   ├── CreditBarApp/                              # MenuBarExtra, Dashboard window, Account Editor + JSON Inspector, Settings
│   └── CreditBarWidget/                           # WidgetKit Desktop Widget (Small / Medium / Large)
└── Tests/CreditBarCoreTests/                      # Swift Testing unit tests
```
