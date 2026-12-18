# Sohrabi 2.1.2 · Phase 5 — Android networking recovery

## Android subscription bootstrap

- Bumped the persisted built-in catalog seed marker from `2` to `3`. Existing installs that saved the old marker before all defaults were persisted now receive any missing default-on sources once, without duplicate URLs.
- Reworked direct HTTPS fetch to validate and pin public DNS answers individually, sort IPv4 before IPv6, and retry up to three addresses when a route or TLS handshake fails.
- A private/loopback DNS answer no longer invalidates a mixed answer set if at least one public address exists. Private answers are still never dialed.
- Added IPv4-mapped IPv6 and RFC 6052 `64:ff9b::/96` NAT64 recognition, requiring the embedded IPv4 address itself to be public.
- Preserved the URL hostname for TLS SNI and certificate verification; no certificate checks are bypassed.
- Increased the bounded first-run attempt budget from 9 to 14 seconds while retaining the 20-second overall bootstrap budget.

## Android VPN startup

- Stop the previous tun2socks bridge before starting/replacing the native manager session.
- For Xray/share-link profiles, wait up to 8 seconds for the stable local SOCKS switchboard TCP listener before handing the TUN descriptor to tun2socks. This prevents the bridge from racing the listener creation.
- Do not apply that short deadline to the legacy DNS engine: its SOCKS listener appears only after MTU and session initialization.
- Carry local SOCKS username/password into the tun2socks URL only for legacy DNS profiles. Xray/share-link inbounds are intentionally configured as no-auth.
- Added Go tests for local listener readiness/timeouts and credential-safe SOCKS URL generation.

## Android diagnostics

- Exported `Mobile.LogPlatform` to add bounded host diagnostics to the same in-app ring buffer as core logs.
- Log Android SDK/ABI, INTERNET permission, native library directory readiness, TUN establishment, bridge attachment and selected underlay transport/validation state.
- Replace the generic Android startup message with a bounded, redacted exception summary. The raw profile JSON is removed before the message is recorded; link and credential patterns are masked.
- Support bundles now identify app version 2.1.2.

## Tests and validation

- Added Flutter unit tests for IPv4-first public address selection, mixed public/private DNS answers, NAT64 handling, and reserved/private address rejection.
- Added Flutter unit tests for default subscription catalog migration and duplicate prevention.
- Added Go tests for local SOCKS listener readiness and timeouts, plus legacy SOCKS credential escaping and no-auth Xray behavior.
- `gofmt` was run on modified Go files.
- Flutter/Dart SDK and the required Go 1.26.3 toolchain are not installed in this environment; tests and APK/EXE builds were not run here. GitHub Actions and a real Android device test are required before claiming the Android runtime issue is fixed.

## Version

- Flutter app: `2.1.2+5`
- Go engine: `2.1.2`
- Windows installer: `2.1.2`
