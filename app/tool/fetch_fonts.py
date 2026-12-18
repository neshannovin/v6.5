#!/usr/bin/env python3
"""Fetch pinned Vazirmatn TTFs and SIL OFL 1.1; run only during bootstrap/CI."""
import pathlib
import shutil
import urllib.request

ROOT = pathlib.Path(__file__).resolve().parent.parent
OUT = ROOT / "assets" / "fonts"
WEIGHTS = ["Regular", "Medium", "Bold", "Black"]
BASES = [
    "https://cdn.jsdelivr.net/gh/rastikerdar/vazirmatn@v33.003/",
    "https://raw.githubusercontent.com/rastikerdar/vazirmatn/v33.003/",
]


def download(relative: str, destination: pathlib.Path, minimum: int) -> None:
    if destination.exists() and destination.stat().st_size > minimum:
        return
    for base in BASES:
        try:
            data = urllib.request.urlopen(base + relative, timeout=60).read()
            if len(data) > minimum:
                destination.write_bytes(data)
                print("fetched", destination.name)
                return
        except Exception as exc:
            print("mirror failed:", base + relative, exc)
    raise SystemExit(f"could not download {destination.name}")


OUT.mkdir(parents=True, exist_ok=True)
for weight in WEIGHTS:
    download(f"fonts/ttf/Vazirmatn-{weight}.ttf", OUT / f"Vazirmatn-{weight}.ttf", 10000)
download("OFL.txt", OUT / "OFL.txt", 1000)
# Android's assets are independent of Flutter's explicit pubspec font-asset list.
android = ROOT / "android"
if android.exists():
    licenses = android / "app/src/main/assets/sohrabi/licenses"
    licenses.mkdir(parents=True, exist_ok=True)
    shutil.copy2(OUT / "OFL.txt", licenses / "Vazirmatn-OFL.txt")
