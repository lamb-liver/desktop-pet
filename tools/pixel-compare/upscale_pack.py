#!/usr/bin/env python3
"""Upscale the built-in pack to a 768x648-class canvas for memory tests."""
from __future__ import annotations
import json, shutil, subprocess, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SRC = ROOT / "macos/pack"
EXTRAS = ROOT / "macos/Extras"
DST = Path(sys.argv[1] if len(sys.argv) > 1 else "/tmp/desktop-pet-hires")
W, H = 768, 648
MW, MH = 384, 324


def scale_png(src: Path, dst: Path, w: int, h: int) -> None:
    dst.parent.mkdir(parents=True, exist_ok=True)
    subprocess.run(["sips", "-z", str(h), str(w), str(src), "--out", str(dst)],
                   check=True, stdout=subprocess.DEVNULL)


def rewrite_manifest(src: Path, dst: Path, extras: bool) -> None:
    man = json.loads(src.read_text())
    man["frameWidth"] = W
    man["frameHeight"] = H
    man["maskWidth"] = MW
    man["maskHeight"] = MH
    for clip in man["clips"]:
        clip["width"] = W
        clip["height"] = H
        clip["maskWidth"] = MW
        clip["maskHeight"] = MH
    dst.write_text(json.dumps(man, ensure_ascii=False, indent=2) + "\n")


def copy_scaled(src_root: Path, dst_root: Path) -> None:
    if dst_root.exists():
        shutil.rmtree(dst_root)
    dst_root.mkdir(parents=True)
    for path in src_root.rglob("*"):
        rel = path.relative_to(src_root)
        target = dst_root / rel
        if path.is_dir():
            target.mkdir(parents=True, exist_ok=True)
        elif path.suffix.lower() == ".png":
            scale_png(path, target, W, H)
        elif path.name == "manifest.json":
            rewrite_manifest(path, target, extras=src_root.name == "Extras")
        elif path.suffix == ".deflate":
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(b"")
        elif path.name == "character.json":
            meta = json.loads(path.read_text())
            scale = W / 288
            if "bodyScale" in meta:
                for key in ("crownX", "crownY", "soleX", "soleY"):
                    meta["bodyScale"][key] = meta["bodyScale"][key] * (H / 312 if key.endswith("Y") else scale)
            if "gaitContact" in meta:
                meta.pop("gaitContact")
            target.write_text(json.dumps(meta, ensure_ascii=False, indent=2) + "\n")
        else:
            shutil.copy2(path, target)


def rebuild(root: Path) -> None:
    subprocess.run(["swiftc", "-O", str(ROOT / "tools/pixel-compare/rebuild_masks.swift"),
                    "-lz", "-o", "/tmp/rebuild_masks"], check=True)
    subprocess.run(["/tmp/rebuild_masks", str(root)], check=True)


def main():
    copy_scaled(SRC, DST)
    copy_scaled(EXTRAS, DST / "Extras")
    rebuild(DST)
    rebuild(DST / "Extras")
    print(DST)


if __name__ == "__main__":
    main()
