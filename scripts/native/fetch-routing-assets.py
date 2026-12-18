#!/usr/bin/env python3
"""Optional CI download of one matched geoip/geosite release; standard library only."""
import hashlib
import json
import os
import pathlib
import shutil
import tempfile
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parents[2]
REPO = "Loyalsoldier/v2ray-rules-dat"
HEADERS = {"User-Agent": "Sohrabi-source-build", "Accept": "application/vnd.github+json"}
NAMES = ("geoip.dat", "geosite.dat")


def fetch(url: str, maximum: int) -> bytes:
    request = urllib.request.Request(url, headers=HEADERS)
    with urllib.request.urlopen(request, timeout=120) as response:
        data = response.read(maximum + 1)
    if len(data) > maximum:
        raise ValueError(f"Routing asset exceeds {maximum} bytes")
    return data


def main() -> None:
    metadata = json.loads(fetch(f"https://api.github.com/repos/{REPO}/releases/latest", 2_000_000))
    assets = {asset["name"]: asset for asset in metadata["assets"]}
    out = ROOT / ".native-dist" / "routing"
    out.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(prefix="routing-download-", dir=out.parent) as temporary:
        stage = pathlib.Path(temporary) / "routing"
        stage.mkdir()
        records = {}
        for name in NAMES:
            asset = assets[name]
            url = asset["browser_download_url"]
            if not url.startswith(f"https://github.com/{REPO}/releases/download/"):
                raise ValueError("Unexpected routing asset source")
            data = fetch(url, 128_000_000)
            if len(data) < 4096:
                raise ValueError(f"{name} is too small to be a routing database")
            digest = hashlib.sha256(data).hexdigest()
            expected = asset.get("digest") or ""
            if expected.startswith("sha256:") and expected[7:].lower() != digest:
                raise ValueError(f"{name} checksum does not match GitHub asset digest")
            checksum = assets.get(f"{name}.sha256sum")
            if checksum:
                text = fetch(checksum["browser_download_url"], 8192).decode("ascii").strip()
                if text.split()[0].lower() != digest:
                    raise ValueError(f"{name} checksum does not match release checksum")
            (stage / name).write_bytes(data)
            records[name] = {"url": url, "sha256": digest, "bytes": len(data),
                             "release_asset_id": asset["id"]}
        license_url = f"https://raw.githubusercontent.com/{REPO}/master/LICENSE"
        license_text = fetch(license_url, 200_000)
        if b"GNU GENERAL PUBLIC LICENSE" not in license_text:
            raise ValueError("Unexpected routing dataset license")
        (stage / "Loyalsoldier-LICENSE.txt").write_bytes(license_text)
        (stage / "ROUTING-DATA-NOTICE.txt").write_text(
            f"Routing databases: https://github.com/{REPO}\n"
            f"Release: {metadata['html_url']}\n"
            "Source lists, generator and constituent-data attribution/license notes:\n"
            f"https://github.com/{REPO}/blob/master/README.md\n"
            "Distribution license: GPL-3.0; constituent data keeps its upstream terms.\n"
            "Exact downloaded file hashes and release/asset IDs: rules-metadata.json.\n",
            encoding="utf-8")
        (stage / "rules-metadata.json").write_text(json.dumps({
            "source": f"https://github.com/{REPO}",
            "release": metadata["html_url"],
            "release_id": metadata["id"],
            "tag": metadata["tag_name"],
            "published_at": metadata.get("published_at"),
            "assets": records,
            "license": {"url": license_url, "sha256": hashlib.sha256(license_text).hexdigest()},
            "license_and_data_sources": f"https://github.com/{REPO}/blob/{metadata['tag_name']}/README.md",
        }, indent=2) + "\n", encoding="utf-8")
        # No consumer can see a half-downloaded pair. Restore an older bundle on swap failure.
        backup = out.with_name("routing.previous")
        if backup.exists():
            shutil.rmtree(backup)
        if out.exists():
            os.replace(out, backup)
        try:
            os.replace(stage, out)
        except OSError:
            if backup.exists():
                os.replace(backup, out)
            raise
        if backup.exists():
            shutil.rmtree(backup)
    print(f"Staged both routing databases from {metadata['tag_name']}")


if __name__ == "__main__":
    main()
