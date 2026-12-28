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
PACK_REGISTRY = Path(".github/releases/characters.json")
MAX_PACK_BYTES = 128 * 1024 * 1024
MAX_EXPANDED_BYTES = 256 * 1024 * 1024
MAX_ENTRY_BYTES = 32 * 1024 * 1024
MAX_ENTRIES = 8192


def character_registry():
    """Only explicitly registered, rendered-only optional packs can ship."""
    data = json.loads((ROOT / PACK_REGISTRY).read_text(encoding="utf-8"))
    if not isinstance(data, list) or not data:
        raise ValueError("empty or invalid character registry")
    roles = {}
    for item in data:
        if not isinstance(item, dict) or set(item) != {"id", "required"}:
            raise ValueError("invalid character registry entry")
        role = item["id"]
        if not isinstance(role, str) or not re.fullmatch(r"[a-z0-9][a-z0-9_-]{0,63}", role) or role in roles or role.startswith("desktop-pet-") or role in {"dereqina", "pack", "extras"}:
            raise ValueError("unsafe, duplicate or reserved character ID")
        required = item["required"]
        if not isinstance(required, list) or not all(isinstance(x, str) for x in required) or len(set(required)) != len(required):
            raise ValueError("invalid required character files")
        for name in required:
            check_public_path(name)
            check_character_file(name)
        roles[role] = required
    return roles


def character_artifact(v):
    return f"desktop-pet-character-packs-{v}"


def character_assets(v):
    return {role: f"{role}-{v}.zip" for role in character_registry()}


def version():
    text = (ROOT / "shared/version.hpp").read_text()
    result = re.search(r'^#define DEREQINA_VERSION "(\d+\.\d+\.\d+)"$', text, re.M)
    if not result:
        raise ValueError("invalid shared version")
    return result.group(1)

def platform_assets(v):
    return {
        f"desktop-pet-macos-{v}": f"DesktopPet-macOS-arm64-{v}.zip",
        f"desktop-pet-windows-{v}": f"DesktopPet-windows-{v}.zip",
        f"desktop-pet-linux-{v}": f"desktop-pet-linux-{v}.tar.gz",
    }

def assets(v):
    result = platform_assets(v)
    result.update({f"{role}-{v}": name for role, name in character_assets(v).items()})
    return result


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

def check_runtime_character(name, kind, role=None):
    # AppleDouble records emitted by ditto are metadata, never runtime source files.
    if kind == "macos" and name.startswith("__MACOSX/"):
        return
    roots = {
        "macos": ("桌寵.app/Contents/Resources/pack/", "桌寵.app/Contents/Resources/Extras/"),
        "windows": ("pack/", "Extras/"),
        "pack": (role + "/",) if role else (),
        "linux": ("pack/", "Extras/"),
    }[kind]
    for root in roots:
        if name.startswith(root):
            check_character_file(name[len(root):])
            return

def pack_files(source, role=None):
    role = role or source.name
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
        files.append((path, f"{role}/{relative.as_posix()}"))
    return files

def make_pack(out, role):
    v = version()
    registry = character_registry()
    if role not in registry:
        raise ValueError("unregistered character pack")
    source = ROOT / "packs" / role
    if not source.is_dir() or source.is_symlink():
        raise ValueError(f"missing or unsafe character directory: {role}")
    readme = ROOT / ".github/releases" / f"{role}.txt"
    if not readme.is_file() or readme.is_symlink():
        raise ValueError(f"missing character release instructions: {role}")
    files = pack_files(source, role)
    out.mkdir(parents=True, exist_ok=True)
    dest = out / character_assets(v)[role]
    with zipfile.ZipFile(dest, "x", zipfile.ZIP_DEFLATED, compresslevel=6) as z:
        for path, name in files:
            z.write(path, name)
        z.write(ROOT / "macos/NOTICE.txt", "NOTICE.txt")
        z.write(readme, "README.txt")
    check_zip(dest, "pack", v, role)
    print(f"{dest.name} {digest(dest)}")


def make_packs(out):
    for role in character_registry():
        make_pack(out, role)


def zip_entries(z, kind, role=None):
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
            check_runtime_character(name, kind, role)
        if name in entries:
            raise ValueError(f"duplicate archive entry: {name}")
        entries[name] = info
    return entries

def check_zip(path, kind, v, role=None):
    if kind == "pack" and (role not in character_registry() or path.stat().st_size > MAX_PACK_BYTES):
        raise ValueError("invalid character or compressed size exceeds import limit")
    with zipfile.ZipFile(path) as z:
        entries = zip_entries(z, kind, role)
        if kind == "pack" and (len(entries) > MAX_ENTRIES or sum(i.file_size for i in entries.values()) > MAX_EXPANDED_BYTES
                               or any(i.file_size > MAX_ENTRY_BYTES for i in entries.values())):
            raise ValueError("character archive exceeds import limits")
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
            prefix = role + "/"
            need = {"manifest.json", "character.json", *character_registry()[role]}
            require(names, [prefix + name for name in need] + ["NOTICE.txt", "README.txt"], path.name)
            if any(name.startswith(prefix + "Extras/") for name in names):
                require(names, [prefix + "Extras/manifest.json"], path.name)
            meta = json.loads(z.read(entries[prefix + "character.json"]))
            if meta.get("id") != role:
                raise ValueError("unexpected character ID")
            expected = pack_files(ROOT / "packs" / role, role)
            if set(names) != {name for _, name in expected} | {"NOTICE.txt", "README.txt"}:
                raise ValueError("character archive contents differ from checkout")
            for source, name in expected:
                if hashlib.sha256(z.read(entries[name])).hexdigest() != digest(source):
                    raise ValueError(f"character archive differs: {name}")
            if z.read(entries["README.txt"]) != (ROOT / ".github/releases" / f"{role}.txt").read_bytes():
                raise ValueError("character README differs from checkout")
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
    roles = character_assets(v)
    pack_root = artifacts / character_artifact(v)
    # Platform files and registered character files all originate in this exact build.
    work = [(artifacts / folder / name, name, "linux" if "linux" in folder else ("macos" if "macos" in folder else "windows"), None)
            for folder, name in platform_assets(v).items()]
    work += [(pack_root / name, name, "pack", role) for role, name in roles.items()]
    for source, name, kind, role in work:
        if not source.is_file() or source.is_symlink() or source.stat().st_size == 0:
            raise ValueError(f"missing or empty build artifact: {source}")
        if kind == "linux":
            check_tar(source, v)
        else:
            check_zip(source, kind, v, role)
        shutil.copyfile(source, out / name)
        lines.append(f"{digest(out / name)}  {name}\n")
    if {p.name for p in pack_root.iterdir()} != set(roles.values()):
        raise ValueError("unexpected or missing character release artifacts")
    (out / "SHA256SUMS.txt").write_text("".join(sorted(lines)), encoding="ascii")
    print((out / "SHA256SUMS.txt").read_text(), end="")

def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="cmd", required=True)
    sub.add_parser("version")
    pack = sub.add_parser("pack")
    pack.add_argument("out", type=Path)
    pack.add_argument("--role", help="build a single registered role; default: all")
    bundle = sub.add_parser("collect")
    bundle.add_argument("artifacts", type=Path)
    bundle.add_argument("out", type=Path)
    bundle.add_argument("--tag")
    args = parser.parse_args()
    if args.cmd == "version":
        print(version())
    elif args.cmd == "pack":
        if args.role:
            make_pack(args.out, args.role)
        else:
            make_packs(args.out)
    else:
        collect(args.artifacts, args.out, args.tag)

if __name__ == "__main__":
    main()
