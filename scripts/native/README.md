# Optional native CLI builds

These scripts are build recipes only. No native program is a checked-in binary.

- `fetch-aether.sh` recursively clones `patterniha/Aether`; `AETHER_REF` defaults to
  `main`, or a repository variable can name an audited branch/tag. Exact source and
  submodule revisions are recorded in `AETHER_REVISION.txt`. Pin a tag for repeatability.
- The source step also creates an Aether corresponding-source archive including
  checked-out submodules and the revision record. CI attaches separate Android and
  Windows snapshots on tagged releases, without adding generated/vendor sources
  to the source repository.
- `build-aether-android.sh` follows PattNG's `compile-aether.sh`: API 29, armv7,
  arm64, x86_64, upstream `aether/aether/Cargo.toml`, `--bin aether` (no unused Tor feature on Android),
  static C++ for BoringSSL, NDK target flags, and 16 KiB ELF page alignment.
  The **executable** `target/<triple>/release/aether` is installed as
  `jniLibs/<abi>/libaether.so`; it is NOT Cargo's cdylib with the same basename.
- Android `extractNativeLibs=true` and legacy JNI packaging place executable files
  in `applicationInfo.nativeLibraryDir`. Kotlin calls `Mobile.configureNativeDir`
  before `Mobile.init`. Never copy executable code into writable app storage.
- `build-aether-windows.sh` uses `x86_64-pc-windows-msvc --features tor`
  and stages `aether.exe`. CI mirrors upstream CMake/Ninja/NASM prerequisites
  and configures the hosted LLVM/libclang. If either CLI is absent,
  `fetch-aether-windows-release.py` supplies the missing official **v2.5.2**
  release, pinned to its published SHA-256, with `pt/`, licenses and exact
  corresponding source. Runtime searches both the EXE directory and `pt/`.
- Rust builds disable incremental compilation/debug info and delete target
  directories after staging each ABI (also on failure). Android omits Tor,
  which the app already rejects; Windows retains upstream's release feature.
  CI clears Go compile caches, preserves the Android SDK/tool cache, logs
  disk space and generates split + universal APKs in one Gradle invocation.
- The Psiphon scripts call Aether's own pinned `psiphon-build.sh`, not an invented
  module/package path. Android uses static Linux ARMv7/ARM64/AMD64 ELF, as PattNG
  does; Windows uses its actual `windows amd64` target. Android's file is
  `libpsiphon-tunnel-core.so`; Windows' is `psiphon-tunnel-core.exe`.
- `fetch-psiphon-servers.sh` reads URL and public key from Aether, checks key digest,
  entry count and RSA/SHA-256 signature before staging a list. Native Go runtime
  can use `filesDir/psiphon_servers.dat`; Windows uses the executable directory.
- `fetch-routing-assets.py` downloads both `geoip.dat` and `geosite.dat` from one
  Loyalsoldier/v2ray-rules-dat release, checks published SHA-256 when provided and
  records tag, release/asset IDs, URLs and hashes. Android copies the pair from
  `assets/xray/` into filesDir before Go init; Windows ships both beside the exe.
  Their provenance is in `rules-metadata.json` / `xray-rules-metadata.json`.
  If absent, Iran-direct means the honest `.ir`-domain fallback, not full IP ranges.
- Aether is a separate **AGPL-3.0-only** CLI; the app's license does not relicense
  it. Ship recorded source revision, upstream/submodule licenses and corresponding
  source when distributing binaries. Generated notices are retained as CI artifacts.

Every optional Rust/Psiphon workflow step uses `continue-on-error`. A successful
main APK/desktop package does **not** imply Aether/Psiphon is present. Consumers
must read Go `capabilities()` and hide unsupported profiles/actions. Partial native
ABI success is intentional; each device's native directory tells the truth.

## Android routing and lifecycle limits

The Android app requires API 29+, matching Aether's upstream NDK API level.
Go lifecycle calls, including init/status/stop, run on one process-owned serial queue.
Isolated ping/leak probes use a separate fixed pool of three after initialization;
they cannot hold up Stop/status/network-change handling. Activity destruction
cancels queued probes and drops late results; in-flight Go probes remain timeout-bounded.
The service immediately enters foreground, retaining its Java TUN descriptor and
giving Go an owned duplicate. Go must consume/close this duplicate even on errors.
On native startup failure the Java descriptor retains the routes as a sink until
the user retries or disconnects.

VPN mode always installs IPv4 and IPv6 default routes and a virtual DNS resolver
inside the TUN. It never enables `allowBypass` or silently falls back to IPv4-only.
Go additionally forces its IPv6 blackhole in Xray VPN mode. Pure DNS mode's IPv6
is captured/tunneled, not a literal packet drop; neither mode gets a direct
physical-network fallback. DNS handling and IPv6 packet policy are owned by Go,
not by the Android manifest.

MethodChannel `openVpnSettings` opens Android VPN Settings. The user may explicitly
enable **Always-on VPN** and **Block connections without VPN**. This app cannot turn
those controls on for them. The own app UID is excluded to prevent recursive
Go/Rust sockets; this is **not** a protected-socket implementation or a perfect
kill switch. Some devices' lockdown rules block excluded-UID upstream sockets.
Split-excluded apps, app-owned traffic and proxy-only mode are not covered by VPN
leak protection. Explicit Stop/revocation/process death can remove VPN routes
unless Android's user-enabled lockdown blocks traffic. Windows does not install
firewall rules automatically; its system proxy is not device-wide lockdown.

## Aether startup, cache and Windows diagnostics

`psiphon=chain` means Xray -> Aether's Psiphon-facing SOCKS -> external
Psiphon -> Aether WARP SOCKS -> Internet. `psiphon_bundled=0` omits bundled
server entries, **not** Psiphon's executable. The default URI is unchanged.
The local SOCKS listener and literal Psiphon-ready announcement are awaited
for up to six minutes, then a real tunneled HTTPS check gates Connected.
Status exposes a fixed Persian `progress` string; errors contain safe reason
codes, never raw native logs/links. Aether ping has a seven-minute API budget.
The supervisor already probes through SOCKS every 20 seconds and retries
failed startup with capped backoff; a native exit now triggers immediate
recovery rather than waiting for three probe failures.

Per-link private identity/lastconn files and Psiphon's datastore persist
across reconnects, so upstream's validated gateway ring can skip rescanning.
Concurrent delay probes use disposable TOML snapshots, never the live database.
Windows uses CREATE_NO_WINDOW and a kill-on-close Job Object so a sidecar
crash/GUI shutdown also kills external Psiphon. No firewall/Defender exclusions
are added. A blocked executable produces a Persian installation/security
message; do not disable security software. Windows remains system-proxy-only,
not device-wide VPN. Neither binary presence nor cached endpoints prove
network reachability.

## Bridge interface

Channel: `app.sohrabi/core`. All four methods return the native result unchanged:

| Method | Arguments | Result |
|---|---|---|
| `importLinks` | `{text: String}` | JSON profiles string |
| `ping` | `{profile: String}` | 64-bit integer delay in milliseconds |
| `capabilities` | none | JSON capabilities string |
| `leakCheck` | none | JSON leak-report string |
| `openVpnSettings` | none | `true` after Settings intent launches |

Native errors normally have MethodChannel code `sohrabi`, not false success.
Initialization failure is `CORE`. Ping uses `PROBE_FAILED` only when the Go error
contains `probe_failed:`; configuration/unsupported-helper errors are `CORE` so
they cannot falsely damage profile scoring or dead-profile pruning.
`start` acknowledges a request; poll `status` to learn connection success/failure.

Source-only deterministic patcher regression cases are in
`app/tool/test_patch_platforms.py` (Kotlin/Groovy host patching, idempotence, schemes,
package identity and extraction). They were **not run** for this code-only handoff.
