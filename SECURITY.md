# Security Policy

## How CreditBar Handles Credentials & Data

CreditBar is built to be **100% local-first** with zero backend servers and zero telemetry:

- **Consolidated Keychain Vault:** API keys, OAuth tokens, and sensitive custom request headers or bodies are stored exclusively in the macOS Keychain under service `com.creditbar.apikeys` inside a single consolidated vault item (`creditbar-vault-v1` via `KeychainSecretStore`). Secrets are never written to `creditbar-state.json`, logs, or `UserDefaults`.
- **Direct Local CLI Reads:** Subscriptions configured with Local App / CLI auth (such as Codex CLI, Claude Code, Antigravity CLI, Gemini CLI, Cursor, and Kiro) read live credentials directly from their local tool on demand without copying them into Keychain.
- **Direct HTTPS Requests:** CreditBar sends HTTP requests directly from your Mac to your configured provider endpoints and refuses to transmit API keys over insecure HTTP to non-loopback hosts. Official OpenAI and Anthropic Admin Cost trackers are locked to their official API hosts.
- **Verified Software Updates:** Update checks fetch `latest.json` over HTTPS only, refuse to download or open DMGs without a valid published SHA-256 checksum, store downloads in an app-managed cache directory (`~/Library/Caches/com.creditbar.app/Updates/`) without overwriting files in `~/Downloads`, and verify the SHA-256 digest via `CryptoKit` both on download and again immediately before opening.
- **Shared Widget Data:** In ad-hoc builds (which do not carry the `com.apple.security.application-groups` entitlement), CreditBar stores non-secret display metadata, endpoint URLs, balance snapshots, and local balance history in `~/Library/Application Support/CreditBar/creditbar-state.json`, which the sandboxed WidgetKit extension reads via a read-only home-relative file exception. Raw API response previews (`rawResponsePreview`) are kept in memory only and stripped before writing to disk. (App Group container `group.com.creditbar.shared` is used only when both targets are signed with an Apple Developer Team ID and configured with the `com.apple.security.application-groups` entitlement.)
- **Compile-Time Demo Mode Isolation:** Demo Mode is gated behind `#if DEBUG || CREDITBAR_DEMO` / `#if CREDITBAR_DEMO` and excluded from Production release builds. In Demo-enabled builds, it runs offline using `DemoBalanceFetcher`, `InMemorySecretStore`, and a temporary `creditbar-demo-state.json` file that is removed when exiting Demo Mode. Real accounts and Keychain items are never modified.

## Reporting a Vulnerability

If you discover a security issue (such as credential leakage, Keychain mishandling, update verification bypass, or unsafe JSON/network handling), please report it privately via **GitHub Security Advisories** ("Report a vulnerability" under the Security tab of this repository) rather than opening a public issue.

Please include:
- A clear description of the issue and potential impact
- Steps to reproduce
- macOS and Xcode/app version details
