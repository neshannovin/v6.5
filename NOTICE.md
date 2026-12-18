# Third-party notices / مجوزهای وابستگی

Sohrabi (سهرابی) is an independent combined application distributed under
**GPL-3.0-only**. The full GPLv3 text is in `LICENSE`. The original permissive
grants remain valid for their original files; they are not erased by combining
the application. No donation addresses from PattNG are included.

| Component | Use | License / source |
|---|---|---|
| MasterDnsVPN, Amin Mahmoudi / MasterkinG32 | Modified DNS engine in `core/internal` and original supporting files | MIT; original grant in `core/LICENSE` |
| Original Shavix application layer | Supervisor, original Flutter/native UI and bridge, modified | MIT; preserved verbatim in `LICENSE-MIT-Shavix` |
| PattNG / v2rayNG contributors | Share-link field semantics and Aether/native integration approach, adapted | GPL-3.0; https://github.com/patterniha/PattNG and https://github.com/2dust/v2rayNG |
| Xray-core / XTLS contributors | In-process proxy engine, module dependency | MPL-2.0; https://github.com/XTLS/Xray-core ; selected tag in `core/go.mod` |
| Aether / patterniha | Optional separately executed native helper, fetched and built by CI, **not vendored here** | Current upstream source declares **AGPL-3.0-only**; https://github.com/patterniha/Aether ; CI records resolved revision and packages upstream licence |
| Psiphon tunnel core / Psiphon Inc.; CluvexStudio fork | Optional separately executed helper and authenticated server-list data | GPL-3.0; source/ref and licences are recorded by optional CI scripts; https://github.com/CluvexStudio/psiphon-tunnel-core and https://github.com/Psiphon-Labs/psiphon-tunnel-core |
| quiche / Cloudflare | Optional Aether dependency | BSD-2-Clause and component notices; fetched recursively with Aether |
| Loyalsoldier/v2ray-rules-dat | Optional Iran routing databases downloaded during CI, not vendored in this source package | GPL-3.0 repository plus upstream constituent-data terms; https://github.com/Loyalsoldier/v2ray-rules-dat ; preserve the source tag, asset URLs, hashes and licence metadata produced by CI |
| HEV socks5 tunnel | Reference to PattNG architecture only; **not linked/bundled by Sohrabi**, which uses Go tun2socks | MIT; https://github.com/heiher/hev-socks5-tunnel |
| tun2socks / Jason Lyu | Android TUN to SOCKS bridge | MIT; https://github.com/xjasonlyu/tun2socks |
| gVisor | Netstack used by tun2socks | Apache-2.0; https://gvisor.dev |
| Flutter, Dart and packages | Interface, persistence, QR, platform bridge | Each dependency's BSD/MIT/Apache licence applies; see `app/pubspec.yaml` and resolved package notices |
| Vazirmatn / Saber Rastikerdar | UI font, downloaded during CI | SIL OFL-1.1; https://github.com/rastikerdar/vazirmatn ; fetched licence must travel with font |
| BurntSushi/toml, klauspost/compress, pierrec/lz4, golang.org/x/* | Go engine dependencies | Respective MIT/BSD/Apache notices in their source modules |

## Native helper distribution

The top-level application's GPL licence does **not** relicense Aether or its
dependencies. Optional helpers run as separate processes, retain their own
licences and corresponding-source obligations, and may be absent from a build.
Keep the native licence/source-revision files produced by CI with distributed
packages. Anyone distributing modified AGPL Aether binaries must supply matching
corresponding source and comply with AGPL, including applicable network-use
requirements. This is not a legal opinion.

No WhiteDNS code, assets, branding or proprietary licence was copied. A historical
product name in an upstream copyright/licence is intentionally retained as a
legal attribution, not application branding.


## Natural Earth
Country outlines in `app/assets/world.bin` are derived from Natural Earth 1:50m Admin 0 (public domain, naturalearthdata.com).
