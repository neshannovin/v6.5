#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
destination="$root/.native-src/aether"
mkdir -p "$(dirname "$destination")"
if [[ ! -f "$destination/aether/Cargo.toml" ]]; then
  git clone --depth 1 --recurse-submodules --shallow-submodules \
    --branch "${AETHER_REF:-main}" https://github.com/patterniha/Aether.git "$destination"
fi
[[ -f "$destination/aether/Cargo.toml" ]]
# Record the exact source shipped by a mutable main branch.
mkdir -p "$root/.native-dist"
git -C "$destination" rev-parse HEAD > "$root/.native-dist/AETHER_REVISION.txt"
git -C "$destination" submodule status --recursive >> "$root/.native-dist/AETHER_REVISION.txt"
# Keep complete corresponding source including checked-out submodules as a release artifact,
# not as vendored repository files. Clone-time archive precedes all generated target/ content.
tar --exclude='.git' --exclude='target' \
  -czf "$root/.native-dist/Aether-${NATIVE_PLATFORM:-source}-corresponding-source.tar.gz" \
  -C "$(dirname "$destination")" aether \
  -C "$root/.native-dist" AETHER_REVISION.txt
echo "Aether source staged; optionally pin AETHER_REF to a release tag."
