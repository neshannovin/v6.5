#!/usr/bin/env python3
"""Pinned official Windows fallback; never execute an unverified download.

The SHA-256 is published in the upstream v2.5.2 release's SHA256SUMS.txt and
GitHub asset digest. Updating the version requires reviewing CLI compatibility,
source revision and the checksum together. Standard library only.
"""
import hashlib
from pathlib import Path, PurePosixPath
import shutil
import tempfile
import urllib.request
import zipfile

ROOT = Path(__file__).resolve().parents[2]
VERSION = "v2.5.2"
REVISION = "3834cfa5d74a01fee14f8bbd1c301f1663073e30"
SHA256 = "baf20c8be173d8ea0d37c80e799bd6e87586ba4f0d09e711a8ad65a0b4c4a878"
ASSET = "aether-windows-x86_64.zip"
URL = f"https://github.com/patterniha/Aether/releases/download/{VERSION}/{ASSET}"
SOURCE = f"https://codeload.github.com/patterniha/Aether/tar.gz/{REVISION}"


def download(url, target):
    req = urllib.request.Request(url, headers={"User-Agent": "Sohrabi-build"})
    size = 0
    with urllib.request.urlopen(req, timeout=90) as response, target.open("wb") as output:
        while chunk := response.read(1 << 20):
            size += len(chunk)
            if size > 128 << 20:
                raise ValueError("Optional Aether download exceeds 128 MiB")
            output.write(chunk)


def main():
    out = ROOT / ".native-dist/windows"
    def present(name):
        return any((p / name).is_file() for p in (out, out / "pt"))
    if present("aether.exe") and present("psiphon-tunnel-core.exe"):
        print("Both locally built Aether/Psiphon binaries are present; fallback not needed.")
        return
    print(f"::warning::Using checksum-verified upstream {VERSION} for missing Windows helpers.")
    with tempfile.TemporaryDirectory(prefix="sohrabi-aether-") as directory:
        work = Path(directory)
        archive = work / ASSET
        download(URL, archive)
        digest = hashlib.sha256(archive.read_bytes()).hexdigest()
        if digest != SHA256:
            raise ValueError("Aether Windows release SHA-256 mismatch; refusing binaries")
        # Keep exact corresponding source beside the notices release artifact.
        # Fetch it BEFORE installing binaries so source failures do not ship a
        # prebuilt without its source/provenance.
        source = work / "source.tar.gz"
        download(SOURCE, source)
        with zipfile.ZipFile(archive) as zipped:
            files = [i for i in zipped.infolist() if not i.is_dir()]
            total = sum(i.file_size for i in files)
            if total > 256 << 20:
                raise ValueError("Aether archive is unexpectedly large")
            names = {i.filename for i in files}
            if not {"aether.exe", "pt/psiphon-tunnel-core.exe"}.issubset(names):
                raise ValueError("Aether archive lacks the required Windows CLI pair")
            for info in files:
                relative = PurePosixPath(info.filename)
                if relative.is_absolute() or ".." in relative.parts or chr(92) in info.filename or ":" in info.filename:
                    raise ValueError("Unsafe Aether archive path")
                if not (info.filename == "aether.exe" or relative.parts[0] in {"pt", "LICENSES"}):
                    continue
                target = out.joinpath(*relative.parts)
                # Keep successful source-built EXEs; retain fallback notices under
                # a distinct directory so they cannot overwrite source-build notices.
                if relative.parts[0] == "LICENSES":
                    target = out / "LICENSES/upstream-windows-release" / Path(*relative.parts[1:])
                if target.exists() and target.suffix.lower() == ".exe":
                    continue
                data = zipped.read(info)
                if target.suffix.lower() == ".exe" and not data.startswith(b"MZ"):
                    raise ValueError("Aether release contains an invalid PE executable")
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(data)
        shutil.copyfile(source, ROOT / f".native-dist/Aether-windows-{VERSION}-corresponding-source.tar.gz")
        notices = out / "LICENSES/upstream-windows-release"
        notices.mkdir(parents=True, exist_ok=True)
        (notices / "RELEASE-SOURCE.txt").write_text(
            f"Aether official fallback: {VERSION}\nSource revision: {REVISION}\n"
            f"Release asset: {URL}\nSHA-256: {SHA256}\nCorresponding source: {SOURCE}\n",
            encoding="utf-8",
        )
    print(f"Verified upstream fallback {VERSION} staged with licenses and corresponding source.")


if __name__ == "__main__":
    main()
