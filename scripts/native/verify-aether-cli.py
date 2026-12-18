#!/usr/bin/env python3
"""Cheap source contract check. Does not build or execute any native program."""
import json
from pathlib import Path
import re
import sys

root = Path(__file__).resolve().parents[2]
upstream = Path(sys.argv[1]) if len(sys.argv) > 1 else root / ".native-src/aether/aether/src/cli.rs"
text = upstream.read_text(encoding="utf-8")
# Upstream implements a hand-written Rust match parser (not clap).
parser = text[text.index("pub fn parse_args"):]
accepted = set(re.findall(r'"(--[a-z0-9-]+)"', parser))
go = (root / "core/sohrabi/sharelink/aether.go").read_text(encoding="utf-8")
emitted = set(re.findall(r'"(--[a-z0-9-]+)"', go))
emitted.discard("--wiw")  # prefix combined with "-outer"/"-inner"/"-scan"
emitted.update({"--wiw-outer", "--wiw-inner", "--wiw-scan", "--mim-outer",
                "--mim-inner", "--mim-scan", "--fragment-size", "--fragment-delay",
                "--psiphon-server-entries"})
table = json.loads((root / "core/sohrabi/sharelink/aether_fingerprints.json").read_text())
emitted.update(arg for args in table.values() for arg in args if arg.startswith("--"))
missing = emitted - accepted
if missing:
    sys.exit("Unsupported Aether CLI flags: " + ", ".join(sorted(missing)))
print(f"Static Aether CLI check: {len(emitted)} emitted flags accepted by upstream parser")
