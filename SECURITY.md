# Security Policy

## How CreditBar Handles API Keys

CreditBar is designed to be **100% local-first** with zero backend servers and zero telemetry:

- **API Keys:** Stored exclusively in the macOS Keychain under service `com.creditbar.apikeys` (`KeychainSecretStore`). Keys are never written to `creditbar-state.json`, logs, or UserDefaults.
- **Network Requests:** CreditBar only sends HTTP requests directly from your Mac to the provider endpoints you configure.
- **Shared Widget Data:** `~/Library/Application Support/CreditBar/creditbar-state.json` stores only non-secret display metadata (provider names, endpoint URLs, balance snapshots, and local balance history).
- **Demo Mode Isolation:** Demo Mode runs entirely offline using `DemoBalanceFetcher`, `InMemorySecretStore`, and a separate temporary `creditbar-demo-state.json` file that is deleted when you exit Demo Mode. Real accounts and Keychain items are never modified during Demo Mode.

## Reporting a Vulnerability

If you discover a security issue (such as credential leakage, Keychain mishandling, or unsafe JSON/network handling), please report it privately via **GitHub Security Advisories** ("Report a vulnerability" under the Security tab of this repository) rather than opening a public issue.

Please include:
- A clear description of the issue and potential impact
- Steps to reproduce
- macOS and Xcode/app version details
