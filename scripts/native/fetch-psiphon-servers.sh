#!/usr/bin/env bash
# Adapted from PattNG fetch-psiphon-servers.sh (GPL-3.0).
# Never ship an unverified server list, even when this optional step fails.
set -euo pipefail
root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
source_file="$root/.native-src/aether/aether/src/psiphon.rs"
[[ -f "$source_file" ]] || { echo "Fetch Aether first"; exit 1; }
py=""
for candidate in python3 python; do
  if "$candidate" -c 'import zlib' >/dev/null 2>&1; then py="$candidate"; break; fi
done
[[ -n "$py" ]] || { echo "Python 3 is required for signed server list unpacking"; exit 1; }
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
url="$("$py" - "$source_file" <<'PY'
import pathlib, re, sys
text = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")
match = re.search(r'const SERVER_LIST_URL:\s*&str\s*=\s*"([^"]+)"', text)
if not match or not match[1].startswith("https://"):
    sys.exit("No HTTPS server list URL in Aether source")
print(match[1])
PY
)"
curl -fsSL --retry 3 --retry-delay 5 --max-time 180 \
  -D "$work/headers" -o "$work/list" "$url"
"$py" - "$work" "$source_file" <<'PY'
import base64, email.utils, hashlib, json, pathlib, re, sys, time, zlib
work, source = pathlib.Path(sys.argv[1]), pathlib.Path(sys.argv[2])
match = re.search(r'SERVER_LIST_SIGNATURE_KEY:\s*&str\s*=\s*concat!\((.*?)\);',
                  source.read_text(encoding="utf-8"), re.S)
if not match:
    sys.exit("No signing key in Aether source")
key = "".join(re.findall(r'"([^"]*)"', match[1]))
package = json.loads(zlib.decompress((work / "list").read_bytes()))
if base64.b64decode(package["signingPublicKeyDigest"], validate=True) != hashlib.sha256(key.encode()).digest():
    sys.exit("Wrong server list signing key")
data = package["data"]
if len([line for line in data.splitlines() if line.strip()]) < 50:
    sys.exit("Server list has fewer than 50 entries")
(work / "data.bin").write_bytes(data.encode("utf-8"))
(work / "sig.bin").write_bytes(base64.b64decode(package["signature"], validate=True))
(work / "key.pem").write_text("-----BEGIN PUBLIC KEY-----\n" +
    "\n".join(key[i:i + 64] for i in range(0, len(key), 64)) +
    "\n-----END PUBLIC KEY-----\n", encoding="ascii")
published = None
for line in (work / "headers").read_text(encoding="latin-1").splitlines():
    if line.lower().startswith("last-modified:"):
        parsed = email.utils.parsedate_tz(line.split(":", 1)[1].strip())
        if parsed:
            published = int(email.utils.mktime_tz(parsed))
(work / "stamp").write_text(str(published or int(time.time())) + "\n", encoding="ascii")
PY
openssl dgst -sha256 -verify "$work/key.pem" -signature "$work/sig.bin" "$work/data.bin"
case "${NATIVE_PLATFORM:-}" in
  android) outs=("$root/app/android/app/src/main/assets/sohrabi") ;;
  windows) outs=("$root/.native-dist/windows") ;;
  *) outs=("$root/app/android/app/src/main/assets/sohrabi" "$root/.native-dist/windows") ;;
esac
for out in "${outs[@]}"; do
  mkdir -p "$out"
  cp "$work/list" "$out/psiphon_servers.dat"
  cp "$work/stamp" "$out/psiphon_servers.stamp"
done
