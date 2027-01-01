#!/usr/bin/env python3
"""Capture v1.0.1 and current renderer output, then report exact diffs plus SSIM/PSNR."""
from __future__ import annotations
import math, os, shutil, subprocess, sys, tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
BASE = Path(os.environ.get("PIXEL_BASE", "/tmp/desktop-pet-v101"))
OUT = Path(os.environ.get("PIXEL_OUT", "/opt/cursor/artifacts/pixel-compare"))


def compile_capture(tree: Path, dest: Path) -> Path:
    src = tree / "macos"
    work = dest
    work.mkdir(parents=True, exist_ok=True)
    obj = work / "pack_import.o"
    subprocess.run(["clang++", "-std=c++17", "-DPET_USE_ZLIB", "-O2", "-target", "arm64-apple-macos13.0",
                    "-c", str(tree / "shared/pack_import.cpp"), "-o", str(obj)], check=True)
    sources = sorted(str(p) for p in (src / "src").glob("*.swift") if p.name != "main.swift")
    capture = src / "verification/pixel_capture.swift"
    if not capture.exists():
        capture = ROOT / "macos/verification/pixel_capture.swift"
    exe = work / "capture"
    main = work / "main.swift"
    main.write_text(capture.read_text())
    subprocess.run(["swiftc", "-import-objc-header", str(tree / "shared/pack_import.h"), str(obj),
                    "-lc++", "-lz", "-O", "-target", "arm64-apple-macos13.0", *sources, str(main),
                    "-o", str(exe)], check=True)
    return exe


def read_png(path: Path):
    import struct, zlib
    data = path.read_bytes()
    assert data[:8] == b"\x89PNG\r\n\x1a\n"
    pos = 8
    raw = b""
    w = h = None
    while pos < len(data):
        n = int.from_bytes(data[pos:pos+4], "big"); typ = data[pos+4:pos+8]; chunk = data[pos+8:pos+8+n]
        pos += 12 + n
        if typ == b"IHDR":
            w, h = struct.unpack(">II", chunk[:8])
        elif typ == b"IDAT":
            raw += chunk
        elif typ == b"IEND":
            break
    rows = zlib.decompress(raw)
    bpp = 4
    stride = w * bpp
    out = bytearray(h * stride)
    i = 0
    prev = bytearray(stride)
    for y in range(h):
        filt = rows[i]; i += 1
        row = bytearray(rows[i:i+stride]); i += stride
        if filt == 1:
            for x in range(stride):
                row[x] = (row[x] + (row[x-bpp] if x >= bpp else 0)) & 255
        elif filt == 2:
            for x in range(stride):
                row[x] = (row[x] + prev[x]) & 255
        elif filt == 3:
            for x in range(stride):
                a = row[x-bpp] if x >= bpp else 0
                row[x] = (row[x] + ((a + prev[x]) // 2)) & 255
        elif filt == 4:
            for x in range(stride):
                a = row[x-bpp] if x >= bpp else 0
                b = prev[x]
                c = prev[x-bpp] if x >= bpp else 0
                p = a + b - c
                pa, pb, pc = abs(p-a), abs(p-b), abs(p-c)
                pr = a if pa <= pb and pa <= pc else (b if pb <= pc else c)
                row[x] = (row[x] + pr) & 255
        out[y*stride:(y+1)*stride] = row
        prev = row
    return w, h, bytes(out)


def metrics(a: bytes, b: bytes):
    n = min(len(a), len(b))
    if n == 0 or len(a) != len(b):
        return {"equal": False, "mae": 255, "psnr": 0, "ssim": 0, "mismatch": n}
    diff = 0
    se = 0
    mismatch = 0
    for i in range(n):
        d = abs(a[i] - b[i])
        diff += d
        se += d * d
        if d:
            mismatch += 1
    mae = diff / n
    mse = se / n
    psnr = 99.0 if mse == 0 else 10 * math.log10(255 * 255 / mse)
    # Global SSIM on luma-ish average of RGBA.
    mu_a = sum(a) / n
    mu_b = sum(b) / n
    va = sum((x - mu_a) ** 2 for x in a) / n
    vb = sum((x - mu_b) ** 2 for x in b) / n
    cov = sum((a[i] - mu_a) * (b[i] - mu_b) for i in range(n)) / n
    c1, c2 = (0.01 * 255) ** 2, (0.03 * 255) ** 2
    ssim = ((2 * mu_a * mu_b + c1) * (2 * cov + c2)) / ((mu_a ** 2 + mu_b ** 2 + c1) * (va + vb + c2))
    return {"equal": mismatch == 0, "mae": mae, "psnr": psnr, "ssim": ssim, "mismatch": mismatch}


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    base_exe = compile_capture(BASE, Path("/tmp/pixel-base"))
    new_exe = compile_capture(ROOT, Path("/tmp/pixel-new"))
    pack = ROOT / "macos/pack"
    resources = ROOT / "macos"
    base_dir = OUT / "v1.0.1"
    new_dir = OUT / "v1.1.0"
    for exe, dest, tree in [(base_exe, base_dir, BASE), (new_exe, new_dir, ROOT)]:
        dest.mkdir(parents=True, exist_ok=True)
        subprocess.run([str(exe), str(tree / "macos/pack"), str(tree / "macos"), str(dest)], check=True)
    rows = []
    for path in sorted(base_dir.glob("*.png")):
        other = new_dir / path.name
        if not other.exists():
            rows.append((path.name, "missing", {}))
            continue
        aw, ah, a = read_png(path)
        bw, bh, b = read_png(other)
        if (aw, ah) != (bw, bh):
            rows.append((path.name, f"size {aw}x{ah} vs {bw}x{bh}", {}))
            continue
        m = metrics(a, b)
        rows.append((path.name, "equal" if m["equal"] else "diff", m))
        if not m["equal"]:
            shutil.copy(path, OUT / f"base-{path.name}")
            shutil.copy(other, OUT / f"new-{path.name}")
    report = OUT / "report.txt"
    with report.open("w") as f:
        for name, status, m in rows:
            if m:
                f.write(f"{name} {status} mismatch={m['mismatch']} mae={m['mae']:.4f} psnr={m['psnr']:.2f} ssim={m['ssim']:.6f}\n")
            else:
                f.write(f"{name} {status}\n")
        equal = sum(1 for _, s, _ in rows if s == "equal")
        f.write(f"TOTAL {equal}/{len(rows)} exact\n")
    print(report.read_text())


if __name__ == "__main__":
    main()
