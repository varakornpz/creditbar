# Security Policy

## How CreditBar Handles Credentials & Data

CreditBar is built to be **100% local-first** with zero backend servers and zero telemetry:

- **Consolidated Keychain Vault:** API keys and OAuth tokens are stored exclusively in the macOS Keychain under service `com.creditbar.apikeys` inside a single consolidated vault item (`creditbar-vault-v1` via `KeychainSecretStore`). Secrets are never written to `creditbar-state.json`, logs, or `UserDefaults`.
- **Direct Local CLI Reads:** Subscriptions configured with Local App / CLI auth (such as Codex CLI, Claude Code, Antigravity CLI, Gemini CLI, Cursor, and Kiro) read live credentials directly from their local tool on demand without copying them into Keychain.
- **Direct Network Requests:** CreditBar sends HTTP requests directly from your Mac to the provider endpoints you configure.
- **Verified Software Updates:** Update checks fetch `latest.json` over HTTPS only (with `ETag` caching) and verify downloaded `.dmg` files against their published SHA-256 checksum via `CryptoKit` before opening.
- **Shared Widget Data:** `creditbar-state.json` (stored in `~/Library/Application Support/CreditBar` on ad-hoc builds, or App Group `group.com.creditbar.shared` when signed with an Apple Developer Team ID) stores only non-secret display metadata, endpoint URLs, balance snapshots, and local balance history.
- **Compile-Time Demo Mode Isolation:** Demo Mode is gated behind `#if CREDITBAR_DEMO` and excluded from Production release builds. In Demo-enabled builds, it runs offline using `DemoBalanceFetcher`, `InMemorySecretStore`, and a temporary `creditbar-demo-state.json` file that is removed when exiting Demo Mode. Real accounts and Keychain items are never modified.

## Reporting a Vulnerability

If you discover a security issue (such as credential leakage, Keychain mishandling, update verification bypass, or unsafe JSON/network handling), please report it privately via **GitHub Security Advisories** ("Report a vulnerability" under the Security tab of this repository) rather than opening a public issue.

Please include:
- A clear description of the issue and potential impact
- Steps to reproduce
- macOS and Xcode/app version details
