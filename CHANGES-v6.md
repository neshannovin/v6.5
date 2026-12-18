# Sohrabi v6 — lean, locked, beautiful

## Behaviour you asked for
- **Path lock (confirm-before-move).** After a connection succeeds the configuration is locked. The core
  only rebuilds *the same* config on a drop. If it becomes very slow (>1.2 s) or dead, the core measures
  other candidates in the background and publishes a *suggestion*; the app shows a card
  ("faster path found: 380 ms instead of 2100 ms") and nothing changes until you tap **Confirm & switch**.
- **Disconnect means disconnect.** Windows: the whole `sohrabi-core.exe` sidecar is shut down (~12 s after
  Disconnect, system proxy already restored). Android: foreground service stopped, TUN closed, Go heap
  returned to the OS, app stops polling in the background. A "zero-footprint seal" proves the local ports are closed.
- **Never connects by itself.** Android service is `START_NOT_STICKY`; a system restart (null intent) stops it
  instead of reconnecting. A failed start releases the TUN (the phone is never left offline) unless the
  profile has *kill switch* on.

## Android network recovery
- Subscription download no longer trusts a poisoned carrier DNS: system DNS → DoH raced on literal-IP
  providers (1.1.1.1, 8.8.8.8, 1.0.0.1, 223.5.5.5, 8.8.4.4) → pinned GitHub raw IPs.
- Four jsDelivr mirror edges for GitHub raw lists; direct attempt capped at 7 s so mirrors get time.

## Resources (CPU / RAM)
- One Xray instance after connect (no idle warm standby); race width 1 when the leader is already proven.
- Suggestion scouting runs only when the current path is slow, max 4 rounds, one probe at a time, session closed immediately.
- Health probe 25 s → 60 s once stable; notification refresh 2 s → 5 s; probes pool 3 → 2 on Android.
- GC tuned (60 %, soft limits 224 MiB phone / 256 MiB desktop) + `FreeOSMemory` after every stop.
- Background scouting is opt-in (off by default); only runs while disconnected. One-time bounded first-run warm-up.
- Globe: back-facing countries culled before projection, 30/20/15 fps tiers, stops when minimised/backgrounded.

## Globe
- Real 1:50m country outlines (Natural Earth, public domain) in `assets/world.bin` (85 KB).
- Every country is painted with its own flag colours; flag badges are real vector flags (no emoji, so they
  work on Windows too). Exit country rim glows in its flag colours.
- Real-time day/night terminator from the UTC clock; travelling light on the route speeds up with lower RTT.

## Modes
- Android: Full tunnel (VPN) / Proxy only — both documented in Settings; proxy-only shows copyable addresses.
- Windows: System proxy (auto) / Local proxy only (manual addresses). **A Windows TUN (wintun) full tunnel is not
  included**: it needs wintun.dll, admin rights and route-loop protection that must be tested on real hardware.

## Not verified here
Flutter, Go and Android toolchains were not available while preparing this change: nothing was compiled or run.
Run the GitHub Actions build and test on a real phone before trusting it.

## v6.1
- **Fast first connection:** Aether (minutes to start) is no longer the implicit default; a TCP radar (40 parallel raw
  connects, no proxy process) ranks candidates while sources still download; the first 120 profiles per source load
  first and the rest fill in quietly; 6 best candidates are really probed in the background so countries appear early;
  Go retries new candidates after 400 ms instead of exponential backoff until the first success; server lookup falls
  back to DoH when carrier DNS fails or returns a private address.
- **Globe:** live countries wear their real flag on the surface and a golden aura on every border (exit country
  brighter). Many-stripe flags (US, MY…) collapse to their 3 dominant colours.
- **Local SOCKS port** editable in Settings (default 10078, HTTP = port+1), locked while connected.

## v6.2
- **First connection in seconds:** cold start races up to 12 candidates of every protocol family (TCP-radar-ranked
  hosts + WARP/Hysteria2/WireGuard/Serverless), bounded to 4 live instances on Android; first real HTTPS pass wins and
  the rest are never started/closed. Server DNS lookup limit 8 s → 3 s, then DoH. Pressing Connect while configs are
  still downloading waits (max 9 s) for the first batch. Results (health, last good) are kept for next connections.
- **Disconnect is final (Android):** an in-memory user-intent gate + generation counter. Stop clears it before anything else;
  stale, queued, system-recreated or Always-on restarts are refused; a start in flight is aborted. Stale status polls
  can no longer repaint "connected".
- **Globe:** unlimited rotation over the poles with fling inertia; meteors, aurora ribbons, city lights on the night side,
  sonar rings from the exit country.

## v6.3 — fast Android CI
- Only **arm64-v8a** is built (Go AAR, Flutter APK): one ABI instead of three.
- The heavy optional Rust/Psiphon/Aether native builds are skipped by default. Enable them by creating the repository
  variable `ANDROID_EXTRAS` = `on` (Settings → Secrets and variables → Actions → Variables); they then also build arm64 only.
- Advisory full `flutter test` removed from the Android job; Gradle cache enabled. Output: `Sohrabi-android-arm64-v8a.apk`.
- Re-add 32-bit/x86 by editing the three arm64 spots in `.github/workflows/build.yml`.
