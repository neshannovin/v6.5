# Sohrabi 2.1.1 · Phase 4

## User-requested interaction

### Double-tap to connect from Profiles
- Single tap still selects a profile.
- Double-tap/double-click now connects directly to that exact profile.
- If another profile is connected, the current tunnel is stopped first, then the requested profile starts.
- Explicitly connected profiles become the selected profile and use their own routing/guard settings.
- Unavailable protocols and profiles remain non-connectable.
- A small hint is shown on available, disconnected profile cards.

## Live country flags on the globe
- Replaced plain country dots with small glass-framed national flag badges using each country's ISO flag emoji.
- A green LED marks verified working configurations.
- The currently connected exit gets a pulsing accent halo and an ISO + healthy-config count tag.
- The globe still renders only countries with at least one successfully verified live profile.
- Flags are placed around their geographic anchors with collision-aware offsets; thin leader lines preserve geographic association.
- Hit testing follows the visible flag badges, so tapping a flag opens that country's working-config sheet.
- Flag placement order is cached between animation frames to avoid sorting the markers on every repaint.

## Windows icon: fix the actual executable resource
- The earlier source asset alone was not enough: Explorer/taskbar reads the native PE icon embedded in the Windows runner.
- `patch_platforms.py windows` now copies `assets/sohrabi.ico` to `windows/runner/resources/app_icon.ico` and explicitly enforces the `IDI_APP_ICON` resource path in `Runner.rc`.
- Product/FileDescription metadata is normalized to Sohrabi.
- The Windows workflow runs the patcher a second time after `flutter_launcher_icons`, preventing that generator from overwriting the branded ICO.
- The Inno Setup icon continues to use the same ICO.
- Added a regression test that checks the embedded resource file, resource script, metadata and idempotence.

## Windows Core / configuration / HttpException hardening
- The desktop bridge now distinguishes structured Core API errors from loopback transport errors. HTTP 4xx/5xx responses no longer trigger an unnecessary core restart.
- If the local Windows sidecar exits or its loopback socket resets, the bridge captures stderr, restarts the sidecar once and retries the request once.
- Sidecar startup now checks that the executable exists, waits for a valid announced API port, detects early process exit and includes the captured stderr tail in startup diagnostics.
- HTTP response-body reads and the full request have bounded timeouts.
- A failed status request now reports a readable error state instead of silently appearing idle.
- `HttpException` is no longer surfaced as a generic class name for desktop API failures; errors are translated into actionable Core/API/transport messages.
- Start errors remain visible in the dashboard instead of being overwritten by the next idle status poll.
- Legacy DNS engine errors are explicitly labeled `core config` and retain the underlying detail in logs/status.

## Windows-safe config file writes
- Replaced the fixed `.tmp` config filename with a unique same-directory temporary file.
- Added flush/close checks, a serialized atomic-write guard and a Windows replacement fallback that preserves/restores the previous config if the new file cannot be installed.
- Added a Go regression test for concurrent writes, replacing an existing file and temporary-file cleanup.

## Version
- Flutter app: 2.1.1+4
- Go engine: 2.1.1
- Windows installer: 2.1.1

## Validation performed in this environment
- Python platform patch tests: 5/5 passed, including Windows icon embedding/idempotence.
- Windows icon patch was exercised against a generated-host fixture.
- Go sources formatted with `gofmt`.
- Python patcher syntax compiled successfully.
- Full Flutter analyze/test/build could not be run because Flutter/Dart are not installed in this environment.
- Go tests could not be run because the available local Go is 1.23.2 while this project requires the newer Go toolchain declared in `core/go.mod`; network/toolchain downloads are unavailable here.
- No APK/EXE installer has been generated in this environment; this archive contains the complete updated source project.
