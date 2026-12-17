# Testing & Verification

Lumora uses a fast local verification gate (`./init.sh`) paired with full `xcodebuild test` runs on GitHub Actions (`macos-26`).

## Quick Local Gate (Works with Command Line Tools Only)

```bash
./init.sh
```

This runs four checks in order and fails fast on any error or Swift warning:
1. `python3 scripts/check-branding.py` — validates Xcode project references, bundle resources, and icon/scheme paths.
2. `python3 scripts/check-localization.py` — validates bilingual string coverage and key lookups.
3. `python3 LumoraTests/check_lumora_v3.py` — tests the universal 10-agent Python hook bridge, fail-open behavior on malformed/non-dict payloads, and protocol contracts.
4. `python3 scripts/build-local.py --warnings-as-errors` — compiles all pure-Swift sources under the same Swift 6 upcoming concurrency flags as `Lumora.xcodeproj`.

To also update, ad-hoc sign, verify, and relaunch `/Applications/Lumora.app`:

```bash
./init.sh --install
```

## Full Xcode Unit Tests

On machines with full `Xcode.app` (and automatically in `.github/workflows/ci.yml` on `macos-26`):

```bash
xcodebuild test \
  -project Lumora.xcodeproj \
  -scheme Lumora \
  -configuration Debug \
  -derivedDataPath build/CI \
  -destination 'platform=macOS' \
  CODE_SIGN_IDENTITY=- \
  CODE_SIGNING_ALLOWED=YES \
  CODE_SIGNING_REQUIRED=YES
```

`LumoraTests/LumoraCoreTests.swift` covers:
- Multi-provider hook payload normalization (`HookSocketServer.decodeHookEvent`) including OpenCode nested properties, Cursor `beforeSubmitPrompt`, and malformed payload rejection.
- Request-bound permission approval safety in `SessionStore` (rejecting stale/mismatched `toolUseId` approvals).
- Appearance & hardware telemetry style fallback resolution.
- All 10 `SessionProvider` definitions and app-focus metadata.

## App Bundle Verification

After installing or packaging `Lumora.app`:

```bash
codesign --verify --deep --strict /Applications/Lumora.app
python3 scripts/check-branding.py --app /Applications/Lumora.app
```

Note that a freshly ad-hoc-signed bundle may require re-granting macOS Accessibility permission if its code signature changes.
