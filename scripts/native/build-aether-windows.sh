#!/usr/bin/env bash
# Optional CLI, not a cdylib. Run only from GitHub Actions / a developer build environment.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source_dir="$root/.native-src/aether"
[[ -f "$source_dir/aether/Cargo.toml" ]] || { echo "Fetch Aether first"; exit 1; }
python "$root/scripts/native/verify-aether-cli.py"
# Same prerequisites as upstream release.yml: MSVC, CMake/Ninja, NASM,
# and the hosted runner's LLVM (bindgen loads libclang.dll).
for tool in cargo cmake ninja nasm clang; do
  command -v "$tool" >/dev/null || { echo "::error::Missing Aether build prerequisite: $tool"; exit 1; }
done
export CARGO_INCREMENTAL=0 CARGO_PROFILE_RELEASE_DEBUG=0
export CARGO_TARGET_DIR="$root/.native-build/aether-windows"
trap 'rm -rf "$CARGO_TARGET_DIR"; df -h' EXIT
df -h
cargo build --release --locked --features tor \
  --manifest-path "$source_dir/aether/Cargo.toml" \
  --target x86_64-pc-windows-msvc --bin aether
out="$root/.native-dist/windows"
mkdir -p "$out"
cp "$CARGO_TARGET_DIR/x86_64-pc-windows-msvc/release/aether.exe" "$out/aether.exe"
bash "$root/scripts/native/stage-notices.sh" "$out/LICENSES"
