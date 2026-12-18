---
version: alpha
name: Sohrabi — Event Horizon
description: Persian-first, Interstellar-inspired cinematic VPN interface
colors:
  void: "#020408"
  background-middle: "#080D14"
  background-bottom: "#03060B"
  glass: "#0B1018"
  starlight: "#DDE7F0"
  primary: "#E6C49B"
  secondary: "#99BACD"
  accretion: "#FFDAB0"
  accretion-hot: "#FFD5A0"
  redshift: "#FF482E"
  text: "#F3F0E9"
typography:
  title: {fontFamily: Vazirmatn, fontSize: 30px, fontWeight: 700}
  metric: {fontFamily: Vazirmatn, fontSize: 19px, fontWeight: 800}
  status: {fontFamily: Vazirmatn, fontSize: 19px, fontWeight: 600}
  body: {fontFamily: Vazirmatn, fontSize: 16px}
  caption: {fontFamily: Vazirmatn, fontSize: 12px}
  instrument: {fontFamily: Vazirmatn, fontSize: 10px, letterSpacing: 5.2px}
rounded:
  panel: 24px
spacing:
  compact: 8px
  gutter: 12px
  panel: 16px
  section: 24px
licensing:
  fonts: Vazirmatn, SIL Open Font License; existing local assets
  artwork: Original procedural shader and ring-craft drawing; no film assets or audio
---

# Sohrabi · Event Horizon interface

## Direction and context
This is a custom-look evolution of the supplied Flutter application, explicitly
requested in the task brief (brief-approved-interstellar). It preserves Material 3,
Vazirmatn, Persian-first RTL, the five existing destinations, the DNS editor,
resolver scan, split-app picker, graphs and all six alternate themes.
Source context: task brief, existing README, existing themes/widgets. No generic
dashboard shell or workspace mark is introduced.

## Visual tokens
The front matter records the round-two cinematic palette. Galaxy now uses
near-black photographic space, warm white/amber disk light, ice-blue instruments
and warm neutral text, rather than neon purple. GLSL emission colors are
procedural blackbody/Doppler approximations, not extra application UI accents.
GlassCard retains its 24px shape and blur; galaxy glass is a dark #0B1018 tint at
88% opacity, with the existing computed gradient and 11% white border.
Muted text derives from the active theme. All six alternate palettes, motifs
and their original orb renderers remain available.

Keep Vazirmatn for both languages. Wide tracking is only for Latin instrument
legends and English headings; **never space Persian letters apart**. Small Latin
instrument legends are decorative; actionable Persian labels are native text.

## Kit
| Module | Usage and states |
|---|---|
| GlassCard | Existing shared surface; keyboard-capable InkWell; selected glow |
| CappedMotion | <=30 FPS, <=15 FPS low-power; no timer when reduced motion, accessible-navigation preference, background or TickerMode off |
| GalaxyBackground | Quiet seeded multi-depth starfield and subtle blue dust; no competing neon spiral; static reduced-motion scene |
| BlackHoleScene | Runtime-effect ray tracer, reduced-resolution image, native-resolution original ring ship; immediate Canvas fallback |
| LivingOrb | Large keyboard/touch connect/disconnect control inside the shadow; action tooltip, focus/hover/pressed/disabled; all alternate-theme orbs retained |
| Horizon dashboard | Full-width cinematic hero, native status/icon and uptime/error, wrap-safe action row, panel-measured metrics, narrow/large-text single-column fallback |
| ProfileOrbits | Six real capability-available profiles; selected, keyboard focus, tooltip, disabled while active |
| Profile tile | Available/unavailable, selected, star, probe-in-progress/error/unmeasured/measured, menu actions |
| Route compass | Global / Iran-direct / custom; settings take effect on next connect |
| Privacy lab | Disconnected, waiting, tunneled test success, failed/unverified; always states its scope |

## Lensing and composition
`shaders/gargantua.frag` traces 56 constant-bound adaptive null-geodesic steps
using the approximate Schwarzschild acceleration
`d²r/dλ² = -1.5 Rs |r × dr/dλ|² r / |r|⁵`, with `Rs = 1`.
The thin procedural disk begins near the Schwarzschild ISCO (`3 Rs`).
Actual ray/plane crossings produce the far-side images above and below the
shadow. Escaping directions sample a procedural celestial sphere, so stars
distort through the same lens. Captured rays suppress the starfield.
The unresolved photon ring is an analytic enhancement at critical impact
parameter `sqrt(27)/2 Rs`. Orbital Doppler beaming, approximate gravitational
redshift, radial filaments and turbulence shape the thin bright disk.

This is an original **cinematic approximation**, not a scientific relativity
solver or a claim to reproduce the film's renderer. Grain, restrained horizontal
anamorphic scatter, gentle camera orbit and a tiny twelve-module ring craft
complete the composition. No movie stills, models, marks, samples or sound.
The Canvas fallback uses analytic wrapped arcs; it is explicitly less physical.

## VPN state and motion
| Core state | Cinematic response |
|---|---|
| idle / stopping | Calm, dim warm disk; deep black shadow |
| connecting / reconnecting | Faster disk turbulence, closer camera/apparent bending and radial wormhole streaks |
| connected | Full disk radiance with a gentle 2.5% light pulse |
| error | Red-shifted disk/ring with a restrained, low-frequency 7%-maximum flicker |

Exposure/warp/error ease toward the **real core state** over the capped scene
clock; they are never a fake connection-progress meter. Status also has readable
text and an icon outside the image, not color alone. Connect calls and every
profile, fastest-path, DNS, routing, privacy and traffic control remain intact.
There are no audio or new haptic side effects.

`CappedMotion` runs at most 30 FPS, or 15 FPS with the existing battery-saver
setting. Lifecycle states other than resumed pause its timer, including hidden
and inactive desktop windows; TickerMode, OS reduced motion, accessible navigation
and the app's motion toggle also freeze it. A paused scene retains its last
frame; a new core state still gets a static update. No wall-clock catch-up jump.

The fragment shader is recorded to an image at 72% logical resolution, or 48%
in battery saver; the long edge is capped at 640 / 400 texels. It does not
multiply by device pixel ratio. Only one rasterization is in flight; slow-device
frames drop instead of queuing. Images, pictures and per-scene shader handles
are disposed; the compiled program is cached. Native controls, text and ship
silhouette are not downsampled. The global reading backdrop is Canvas-only:
there is only **one** ray-traced hero, not a full-screen second shader.

## Twelve functional experience additions
1. Capability vault: absent Aether/unsupported protocols stay stored but cannot be selected (`app_state.dart`).
2. Fastest orbit: up to three real tunneled candidates with recursive metadata removed (`app_state.dart`).
3. Latency passport: explicit real delay, EWMA, jitter and measurement time (`models/profile_health.dart`).
4. Profile finder: protocol filters plus name/domain search (`ui/profiles_page.dart`).
5. Favorite stars: persisted pins, sorted first and exempt from pruning (`app_state.dart`).
6. Undo ejection: recover the last deletion, including source ownership and star (`app_state.dart`).
7. Subscription observatory: ETag/Last-Modified, freshness and failure-preserving refresh (`models/subscription.dart`).
8. QR airlock: camera only on explicit action; clipboard only on explicit paste (`ui/qr_import_page.dart`).
9. Route compass: per-profile policy and validated share-link editing (`ui/profile_editor.dart`).
10. Scoped privacy lab: proxy-exit check and real OS VPN-settings action, no OS-wide proof claim (`ui/privacy_page.dart`).
11. Energy orbit: motion opt-out, OS precedence, lifecycle pause, 15/30 FPS cap and bounded reduced-resolution lensing (`widgets/galaxy.dart`, `widgets/black_hole.dart`).
12. Redacted support capsule: consent, 200-line bound, 2048-character input/8192-character output per line, single-pass literal-secret matching, omit profiles/subscription URLs and mask known secrets (`core/support_bundle.dart`).

## Security and honest states
- Aether is seeded byte-for-byte once, never silently replaced when missing.
- HTTPS subscriptions: public validated addresses pinned for connection, normal TLS
  certificate validation, no redirects, 20s total deadline, 2 MiB hard response cap.
- Smart pruning requires six time-separated failed real core probes spanning at
  least seven days; never prunes advertised, pinned, selected or active profiles.
- Core owns network-change detection and reconnection. The UI does not fake pings.
- IPv6/STUN requests govern managed Xray traffic. killSwitch is stored metadata,
  not an automatic OS lockdown control; OS/firewall setup is explicit.
- A SOCKS exit-IP request is not a full OS DNS/WebRTC leak test. Windows system
  proxy is not Windows TUN. Failover may reconnect existing streams.
- Support redaction is defense-in-depth; review arbitrary third-party logs before sharing.

## Verification receipt
Source-only delivery by explicit request. No app, build, analyzer, test suite,
dependency installation, shader compiler, screenshot renderer or preview was
executed. No Dart/Flutter or GLSL compiler is installed on this task's worker.
Only cheap source/metadata checks are permitted. Existing tests remain unrun.
Round-two cheap checks passed: pubspec/design YAML, relative imports, lexical
delimiter balance, shader asset/uniform agreement, constant loop bounds and
retained dashboard action call sites. These are not compiler or behavior checks.
Visual quality, shader compilation on Impeller/Skia, frame cost, image readback,
focus/accessibility and Android/Windows runtime behavior are **unverified**.
No Before/After screenshot is claimed.

Future device verification (not performed): 320/390px phone, tablet and desktop;
Persian RTL/English LTR with large text; idle → connecting → connected → error;
camera/disk freeze with both motion settings, background/resume and TickerMode;
missing shader/backend fallback; profile switch and DNS controls; long error and
profile names; keyboard Tab/Enter/Space; memory stability over repeated navigation.

### Platform limits
Android API 29 minimum matches the optional Aether ELF. The camera scanner is
Android-only in this UI; Windows can import decoded QR text and display share QR.
Iran direct falls back to `.ir` domain routing when geodata assets are absent.
Fragment presets only affect transports supported by the pinned core.
Hysteria2 and legacy H2/HTTP imports may be unsupported by the actual bundled
core; capability flags and core errors are authoritative, not the import label.

### Storage and refresh scope
Subscriptions refresh only while this app is in the foreground; no background
service or promised refresh time is implied. HTTPS fetches use Dart's normal
network path, not a claim of complete OS DNS protection. Profile credentials and
subscription URLs remain in app-private preferences as in the original app; this
does not claim protection against an unlocked or rooted device.
