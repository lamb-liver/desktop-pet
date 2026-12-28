#!/usr/bin/env python3
"""Build the optional character archive and validate the exact release inputs."""
import argparse
import hashlib
import json
import plistlib
import re
import shutil
import stat
import tarfile
import unicodedata
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
PACK = "phoenix-fantasy"

def version():
    text = (ROOT / "shared/version.hpp").read_text()
    result = re.search(r'^#define DEREQINA_VERSION "(\d+\.\d+\.\d+)"$', text, re.M)
    if not result:
        raise ValueError("invalid shared version")
    return result.group(1)

def assets(v):
    return {
        f"desktop-pet-macos-{v}": f"DesktopPet-macOS-arm64-{v}.zip",
        f"desktop-pet-windows-{v}": f"DesktopPet-windows-{v}.zip",
        f"desktop-pet-linux-{v}": f"desktop-pet-linux-{v}.tar.gz",
        f"{PACK}-{v}": f"{PACK}-{v}.zip",
    }

def digest(path):
    sha = hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(1024 * 1024), b""):
            sha.update(block)
    return sha.hexdigest()

def check_versions(v, tag=None):
    if tag is not None and tag != f"v{v}":
        raise ValueError(f"tag {tag} does not match source v{v}")
    info = plistlib.loads((ROOT / "macos/src/Info-pet.plist").read_bytes())
    for key in ("CFBundleShortVersionString", "CFBundleVersion"):
        if info[key] != v:
            raise ValueError(f"{key} does not match source version")
    rc = (ROOT / "windows/res/DereqinaPet.rc").read_text()
    for key in ("FILEVERSION", "PRODUCTVERSION"):
        if f"{key} {v.replace('.', ',')},0" not in rc:
            raise ValueError(f"{key} does not match source version")
    for key in ("FileVersion", "ProductVersion"):
        if f'VALUE "{key}", "{v}"' not in rc:
            raise ValueError(f"{key} does not match source version")
    if f"桌寵 {v} " not in (ROOT / "linux/dereqina-pet.desktop").read_text():
        raise ValueError("Linux desktop entry version mismatch")

def require(names, required, archive):
    for entry in required:
        if entry not in names:
            raise ValueError(f"{archive}: missing {entry}")

# Source-model archives, 3D rigs and material formats are never release assets.
SOURCE_SUFFIXES = {".pmx", ".pmd", ".vmd", ".vpd", ".blend", ".fbx", ".obj",
                   ".mtl", ".gltf", ".glb", ".vrm", ".dae", ".mqo", ".dds", ".tga",
                   ".psd", ".sph", ".spa", ".rar", ".7z", ".zip", ".tar", ".gz"}

def check_public_path(name):
    parts = name.rstrip("/").split("/")
    if not name or any(p in ("", ".", "..") for p in parts) or any(c in name for c in ("\\", ":", "\x00")):
        raise ValueError("unsafe archive path")
    if Path(parts[-1]).suffix.casefold() in SOURCE_SUFFIXES:
        raise ValueError("source model, texture or nested archive in public payload")

def check_character_file(relative):
    parts = relative.split("/")
    if parts[0] == "Extras":
        parts = parts[1:]
    if len(parts) == 1 and parts[0] in ("manifest.json", "character.json", "dialogue.json", "release-pose.json"):
        return
    if len(parts) == 3 and parts[0] == "frames" and parts[2].endswith(".png"):
        return
    if len(parts) == 2 and parts[0] == "masks" and parts[1].endswith(".deflate"):
        return
    raise ValueError("unexpected character payload; only rendered frames, masks and metadata are allowed")

def check_runtime_character(name, kind):
    # AppleDouble records emitted by ditto are metadata, never runtime source files.
    if kind == "macos" and name.startswith("__MACOSX/"):
        return
    roots = {
        "macos": ("桌寵.app/Contents/Resources/pack/", "桌寵.app/Contents/Resources/Extras/"),
        "windows": ("pack/", "Extras/"),
        "pack": (PACK + "/",),
        "linux": ("pack/", "Extras/"),
    }[kind]
    for root in roots:
        if name.startswith(root):
            check_character_file(name[len(root):])
            return

def pack_files(source):
    files = []
    for path in sorted(source.rglob("*")):
        if path.is_symlink():
            raise ValueError(f"unexpected symlink: {path}")
        if not path.is_file():
            continue
        relative = path.relative_to(source)
        if any(part.startswith(".") for part in relative.parts):
            continue
        check_public_path(relative.as_posix())
        check_character_file(relative.as_posix())
        files.append((path, f"{PACK}/{relative.as_posix()}"))
    return files

def make_pack(out):
    v = version()
    source = ROOT / "packs" / PACK
    files = pack_files(source)
    out.mkdir(parents=True, exist_ok=True)
    dest = out / assets(v)[f"{PACK}-{v}"]
    with zipfile.ZipFile(dest, "w", zipfile.ZIP_DEFLATED, compresslevel=6) as z:
        for path, name in files:
            z.write(path, name)
        z.write(ROOT / "macos/NOTICE.txt", "NOTICE.txt")
        z.write(ROOT / ".github/releases/phoenix-fantasy.txt", "README.txt")
    check_zip(dest, "pack", v)
    print(f"{dest.name} {digest(dest)}")

def zip_entries(z, kind):
    entries = {}
    for info in z.infolist():
        name = info.filename
        # ditto may store UTF-8 names without setting the ZIP UTF-8 bit.
        # Python then decodes them as CP437; recover the original bytes.
        if kind == "macos":
            if not info.flag_bits & 0x800:
                try:
                    name = name.encode("cp437").decode("utf-8")
                except (UnicodeEncodeError, UnicodeDecodeError):
                    pass
            name = unicodedata.normalize("NFC", name)
        check_public_path(name)
        kind_bits = stat.S_IFMT(info.external_attr >> 16)
        if kind_bits not in (0, stat.S_IFREG, stat.S_IFDIR):
            raise ValueError("non-regular ZIP entry")
        if not info.is_dir():
            check_runtime_character(name, kind)
        if name in entries:
            raise ValueError(f"duplicate archive entry: {name}")
        entries[name] = info
    return entries

def check_zip(path, kind, v):
    with zipfile.ZipFile(path) as z:
        entries = zip_entries(z, kind)
        names = set(entries)
        bad = z.testzip()
        if bad:
            raise ValueError(f"{path.name}: bad CRC for {bad}")
        if kind == "windows":
            require(names, ["DesktopPet.exe", "pack/manifest.json", "Extras/manifest.json",
                            "Extras/release-pose.json", "fonts/OFL.txt", "NOTICE.txt", "README.md"], path.name)
            if z.open(entries["DesktopPet.exe"]).read(2) != b"MZ":
                raise ValueError("Windows executable is not PE")
            notice = z.read(entries["NOTICE.txt"])
        elif kind == "macos":
            app = "桌寵.app/Contents/"
            require(names, [app + "MacOS/DesktopPet", app + "Info.plist",
                            app + "Resources/pack/manifest.json", app + "Resources/Extras/manifest.json",
                            app + "Resources/Extras/release-pose.json", app + "Resources/fonts/OFL.txt",
                            app + "Resources/NOTICE.txt", app + "Resources/AppIcon.icns", app + "_CodeSignature/CodeResources"], path.name)
            info = plistlib.loads(z.read(entries[app + "Info.plist"]))
            if info["CFBundleShortVersionString"] != v or info["CFBundleVersion"] != v:
                raise ValueError("macOS packaged version mismatch")
            if info.get("CFBundleName") != "桌寵" or info.get("CFBundleDisplayName") != "桌寵":
                raise ValueError("macOS application must be named 桌寵.app")
            if info.get("CFBundleIconFile") != "AppIcon.icns" or not z.read(entries[app + "Resources/AppIcon.icns"]).startswith(b"icns"):
                raise ValueError("missing macOS app icon")
            notice = z.read(entries[app + "Resources/NOTICE.txt"])
        elif kind == "pack":
            prefix = PACK + "/"
            require(names, [prefix + "manifest.json", prefix + "character.json", prefix + "dialogue.json",
                            prefix + "Extras/manifest.json", prefix + "Extras/release-pose.json",
                            "NOTICE.txt", "README.txt"], path.name)
            meta = json.loads(z.read(entries[prefix + "character.json"]))
            if meta["id"] != PACK:
                raise ValueError("unexpected character ID")
            # All source paths and bytes must match; no extra files in the archive.
            expected = pack_files(ROOT / "packs" / PACK)
            if set(names) != {name for _, name in expected} | {"NOTICE.txt", "README.txt"}:
                raise ValueError("character archive contents differ from checkout")
            for source, name in expected:
                if hashlib.sha256(z.read(entries[name])).hexdigest() != digest(source):
                    raise ValueError(f"character archive differs: {name}")
            notice = z.read(entries["NOTICE.txt"])
        else:
            raise ValueError(kind)
        if notice != (ROOT / "macos/NOTICE.txt").read_bytes():
            raise ValueError(f"{path.name}: notice differs from checkout")

def check_tar(path, v):
    prefix = f"desktop-pet-linux-{v}/"
    with tarfile.open(path, "r:gz") as t:
        names = set()
        for member in t.getmembers():
            name = member.name
            check_public_path(name)
            if name in names or not (member.isfile() or member.isdir()):
                raise ValueError("duplicate or non-regular tar entry")
            names.add(name)
            if not name.startswith(prefix) and not (member.isdir() and name == prefix.rstrip("/")):
                raise ValueError("unexpected Linux archive root")
            if member.isfile():
                check_runtime_character(name[len(prefix):], "linux")
        require(names, [prefix + name for name in ("desktop-pet", "install.sh",
                "pack/manifest.json", "Extras/manifest.json", "Extras/release-pose.json",
                "fonts/OFL.txt", "NOTICE.txt", "README.md")], path.name)
        if not t.getmember(prefix + "desktop-pet").mode & 0o111:
            raise ValueError("Linux executable has no execute permission")
        with t.extractfile(prefix + "desktop-pet") as exe:
            if exe.read(4) != b"\x7fELF":
                raise ValueError("Linux executable is not ELF")
        if t.extractfile(prefix + "NOTICE.txt").read() != (ROOT / "macos/NOTICE.txt").read_bytes():
            raise ValueError("Linux notice differs from checkout")

def collect(artifacts, out, tag=None):
    v = version()
    check_versions(v, tag)
    out.mkdir(parents=True, exist_ok=False)
    lines = []
    for folder, name in assets(v).items():
        source = artifacts / folder / name
        if not source.is_file() or source.stat().st_size == 0:
            raise ValueError(f"missing or empty build artifact: {source}")
        if name.endswith(".tar.gz"):
            check_tar(source, v)
        else:
            kind = "pack" if folder.startswith(PACK) else ("macos" if "macos" in folder else "windows")
            check_zip(source, kind, v)
        shutil.copyfile(source, out / name)
        lines.append(f"{digest(out / name)}  {name}\n")
    (out / "SHA256SUMS.txt").write_text("".join(sorted(lines)), encoding="ascii")
    print((out / "SHA256SUMS.txt").read_text(), end="")

def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="cmd", required=True)
    pack = sub.add_parser("pack")
    pack.add_argument("out", type=Path)
    bundle = sub.add_parser("collect")
    bundle.add_argument("artifacts", type=Path)
    bundle.add_argument("out", type=Path)
    bundle.add_argument("--tag")
    args = parser.parse_args()
    if args.cmd == "pack":
        make_pack(args.out)
    else:
        collect(args.artifacts, args.out, args.tag)

if __name__ == "__main__":
    main()
