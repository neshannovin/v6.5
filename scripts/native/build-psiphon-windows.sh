#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
build="$root/.native-src/aether/psiphon-build.sh"
[[ -f "$build" ]] || { echo "Fetch Aether first"; exit 1; }
out="$root/.native-dist/windows"
mkdir -p "$out"
# The upstream script pins the Psiphon fork+commit, understands windows and emits .exe.
bash "$build" windows amd64 "$out" "" "$out/LICENSES"
