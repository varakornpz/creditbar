# Contributing to CreditBar

Contributions are welcome, especially new **provider presets**, **monochrome SVG brand marks**, and macOS UX refinements.

## Adding a New Provider Preset (Easiest PR)

Most API providers require only a monochrome SVG icon, a JSON preset entry, and registering the icon ID in one Swift array:

1. **Add a monochrome SVG icon** to `Sources/CreditBarCore/Resources/ProviderIcons/<id>.svg`:
   - Use solid `#000000` fill/stroke (no background boxes or gradients).
   - Ensure SVG arc flags (`A`/`a`) are space-separated so Apple CoreSVG parses them cleanly without warnings.
2. **Add the preset entry** to `Sources/CreditBarCore/Resources/default-presets.json`:
   ```json
   {
     "id": "my-provider",
     "name": "My Provider",
     "category": "Prepaid API",
     "iconName": "my-provider",
     "iconSymbol": "creditcard",
     "accentHex": "#64748B",
     "method": "GET",
     "endpointURL": "https://api.example.com/v1/balance",
     "authHeaderName": "Authorization",
     "authHeaderPrefix": "Bearer ",
     "extraHeaders": { "Accept": "application/json" },
     "remainingPaths": ["balance", "data.balance"],
     "totalPaths": [],
     "usedPaths": [],
     "currencyPaths": ["currency"],
     "defaultCurrency": "USD",
     "apiKeyPlaceholder": "sk-...",
     "docsURL": "https://example.com/billing",
     "notes": "Short note describing the endpoint or key type required."
   }
   ```
3. **Register the icon ID** in `ProviderMarkCatalog.bundledMarkIDs` inside `Sources/CreditBarCore/Assets/ProviderMarks.swift`.
4. **Regenerate the Xcode project** and verify everything passes:
   ```bash
   python3 scripts/generate_xcodeproj.py
   CORESVG_VERBOSE=1 swift test
   xcodebuild -project CreditBar.xcodeproj -scheme CreditBar -configuration Debug build
   ```

## Design Guidelines

- Follow native **Apple macOS HIG**: understated system colors, SF Pro with `.monospacedDigit()`, hairline separators, and no decorative gradients.
- Reserve color strictly for semantic states (low balance, depleted, error).
- Never store or log API keys outside `KeychainSecretStore` (or `InMemorySecretStore` in tests/Demo Mode).
- Keep Demo Mode strictly isolated inside `Sources/CreditBarCore/Demo/` and gated behind `#if CREDITBAR_DEMO` in app UI so Production builds never ship demo controls.

## Pull Request Checklist

- [ ] `swift test` passes with zero failures and zero `CoreSVG` warnings
- [ ] `xcodebuild` succeeds for both `CreditBar` and `CreditBarWidgetExtension` with zero warnings
- [ ] No real API keys, personal paths, or team identifiers in committed files
