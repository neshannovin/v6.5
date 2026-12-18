#!/usr/bin/env bash
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source_dir="$root/.native-src/aether"
out="$1"
mkdir -p "$out"
cp "$root/.native-dist/AETHER_REVISION.txt" "$out/"
for dir in "$source_dir" "$source_dir/aether" "$source_dir/quiche"; do
  [[ -d "$dir" ]] || continue
  name="$(basename "$dir")"
  [[ "$dir" != "$source_dir" ]] || name=aether-repository
  for file in "$dir"/LICENSE* "$dir"/LICENCE* "$dir"/COPYING* "$dir"/NOTICE*; do
    [[ -f "$file" ]] || continue
    cp "$file" "$out/$name-$(basename "$file")"
  done
done
# Aether is a separate AGPL-3.0-only process, never relabel it as the app's GPL license.
# Its full source is not vendored. Preserve a durable exact-revision source URL in packages.
{
  echo "Aether separate CLI; AGPL-3.0-only (see upstream manifests and license)."
  revision="$(head -1 "$root/.native-dist/AETHER_REVISION.txt")"
  echo "Corresponding source: https://github.com/patterniha/Aether/tree/$revision"
  echo "Source archive: https://github.com/patterniha/Aether/archive/$revision.tar.gz"
  echo "Build recipe: scripts/native/ in the Sohrabi source distribution."
  echo "Submodules and their revisions are recorded in AETHER_REVISION.txt."
} > "$out/Aether-SOURCE.txt"
