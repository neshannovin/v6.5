#!/usr/bin/env bash
# Adapted from PattNG compile-aether.sh (GPL-3.0).
# Aether is a CLI executable renamed libaether.so, NEVER the cdylib libaether.so.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
core="$root/.native-src/aether/aether"
ndk="${NDK_HOME:-${ANDROID_NDK_HOME:-}}"
[[ -d "$ndk" ]] || { echo "Set NDK_HOME to the Android NDK"; exit 1; }
[[ -f "$core/Cargo.toml" ]] || { echo "Fetch Aether first"; exit 1; }
python3 "$root/scripts/native/verify-aether-cli.py"
command -v cargo >/dev/null
toolchain=""
case "$(uname -s)" in
  Darwin) hosts="darwin-arm64 darwin-x86_64" ;;
  *) hosts="linux-x86_64 linux-arm64" ;;
esac
for host in $hosts; do
  candidate="$ndk/toolchains/llvm/prebuilt/$host/bin"
  if [[ -d "$candidate" ]]; then toolchain="$candidate"; break; fi
done
[[ -n "$toolchain" ]] || { echo "No NDK LLVM host toolchain"; exit 1; }
sysroot="$(cd "$toolchain/../sysroot" && pwd)"
api=29

build_one() (
  set -euo pipefail
  local abi="$1" triple clang_target
  case "$abi" in
    armeabi-v7a) triple=armv7-linux-androideabi; clang_target="armv7a-linux-androideabi$api" ;;
    arm64-v8a) triple=aarch64-linux-android; clang_target="$triple$api" ;;
    x86_64) triple=x86_64-linux-android; clang_target="$triple$api" ;;
    *) exit 2 ;;
  esac
  local upper under release_dir
  upper="$(echo "$triple" | tr 'a-z-' 'A-Z_')"
  under="$(echo "$triple" | tr '-' '_')"
  # A single quiche/BoringSSL target can occupy many GiB. Never retain three.
  export CARGO_TARGET_DIR="$root/.native-build/aether-android/$abi"
  export CARGO_INCREMENTAL=0 CARGO_PROFILE_RELEASE_DEBUG=0
  trap 'rm -rf "$CARGO_TARGET_DIR"; df -h' EXIT
  release_dir="$CARGO_TARGET_DIR/$triple/release"
  df -h
  [[ -x "$toolchain/$clang_target-clang" ]]
  rustup target add "$triple"
  # No native cache is restored: BoringSSL cannot inherit a stale host CMake compiler.
  env \
    ANDROID_NDK_HOME="$ndk" ANDROID_NDK_ROOT="$ndk" \
    "CARGO_TARGET_${upper}_LINKER=$toolchain/$clang_target-clang" \
    "CARGO_TARGET_${upper}_RUSTFLAGS=-C link-arg=-Wl,-z,max-page-size=16384 -C link-arg=-Wl,-z,common-page-size=16384" \
    "CC_${under}=$toolchain/clang" \
    "CXX_${under}=$toolchain/clang++" \
    "CFLAGS_${under}=--target=$clang_target" \
    "CXXFLAGS_${under}=--target=$clang_target" \
    "AR_${under}=$toolchain/llvm-ar" \
    "BINDGEN_EXTRA_CLANG_ARGS_${under}=--target=$clang_target --sysroot=$sysroot" \
    "BORING_BSSL_RUST_CPPLIB_${under}=static:-bundle=c++" \
    cargo build --release --locked --manifest-path "$core/Cargo.toml" \
      --target "$triple" --bin aether
  local produced="$release_dir/aether" needed out
  [[ -f "$produced" ]]
  needed="$("$toolchain/llvm-readelf" --dynamic-table "$produced" |
    sed -n 's/.*(NEEDED).*\[\(.*\)\]/\1/p')"
  echo "Aether $abi needs: $needed"
  if grep -qx 'libc++_shared.so' <<< "$needed"; then
    echo "Refusing Aether $abi: missing Android C++ runtime dependency"
    exit 1
  fi
  out="$root/app/android/app/src/main/jniLibs/$abi"
  mkdir -p "$out"
  install -m 755 "$produced" "$out/libaether.so"
)

# Keep successful ABIs even if another optional Rust target fails, but report step failure.
status=0
for abi in ${SOHRABI_ABIS:-arm64-v8a}; do
  # Execute in a fresh shell so errexit remains active inside build_one.
  # Calling a shell function directly as `if build_one` would disable its errexit.
  export root core ndk toolchain sysroot api
  export -f build_one
  if bash -c 'build_one "$1"' _ "$abi"; then
    echo "Staged executable for $abi"
  else
    echo "::warning::Optional Aether unavailable for $abi"
    status=1
  fi
done
bash "$root/scripts/native/stage-notices.sh" "$root/.native-dist/android/LICENSES"
exit "$status"
