#!/usr/bin/env python3
"""Build the optional character archive and validate the exact release inputs."""
import argparse
import hashlib
import json
import plistlib
import re
import stat
import tarfile
import unicodedata
import zipfile
from dataclasses import dataclass
from functools import cached_property
from pathlib import Path
from typing import Literal, Optional

ROOT = Path(__file__).resolve().parents[2]
PACK_REGISTRY = Path(".github/releases/characters.json")
MAX_PACK_BYTES = 256 * 1024 * 1024
MAX_EXPANDED_BYTES = 512 * 1024 * 1024
MAX_ENTRY_BYTES = 32 * 1024 * 1024
MAX_ENTRIES = 8192


@dataclass(frozen=True)
class ReleaseContext:
    """One checkout per invocation. Legacy callers may supply a version directly."""
    root: Path
    version_override: Optional[str] = None

    @cached_property
    def version(self) -> str:
        if self.version_override is not None:
            return self.version_override
        text = (self.root / "shared/version.hpp").read_text(encoding="utf-8")
        result = re.search(r'^#define DEREQINA_VERSION "(\d+\.\d+\.\d+)"$', text, re.M)
        if not result:
            raise ValueError("invalid shared version")
        return result.group(1)

    @cached_property
    def notice_bytes(self) -> bytes:
        return (self.root / "macos/NOTICE.txt").read_bytes()

    @cached_property
    def registry(self) -> dict[str, list[str]]:
        """Only explicitly registered, rendered-only optional packs can ship."""
        data = json.loads((self.root / PACK_REGISTRY).read_text(encoding="utf-8"))
        if not isinstance(data, list) or not data:
            raise ValueError("empty or invalid character registry")
        roles = {}
        for item in data:
            if not isinstance(item, dict) or set(item) != {"id", "required"}:
                raise ValueError("invalid character registry entry")
            role = item["id"]
            if (not isinstance(role, str) or not re.fullmatch(r"[a-z0-9][a-z0-9_-]{0,63}", role)
                    or role in roles or role.startswith("desktop-pet-") or role in {"dereqina", "pack", "extras"}):
                raise ValueError(f"unsafe, duplicate or reserved character ID: {role!r}")
            required = item["required"]
            if (not isinstance(required, list) or not all(isinstance(x, str) for x in required)
                    or len(set(required)) != len(required)):
                raise ValueError("invalid required character files")
            for name in required:
                check_public_path(name)
                check_character_file(name)
            roles[role] = required
        return roles


@dataclass(frozen=True)
class ArtifactSpec:
    kind: Literal["macos", "windows", "linux", "pack"]
    rel_path: Path
    role: Optional[str] = None

    @property
    def filename(self) -> str:
        return self.rel_path.name


def platform_specs(v):
    return [
        ArtifactSpec("macos", Path(f"desktop-pet-macos-{v}") / f"DesktopPet-macOS-arm64-{v}.zip"),
        ArtifactSpec("windows", Path(f"desktop-pet-windows-{v}") / f"DesktopPet-windows-{v}.zip"),
        ArtifactSpec("linux", Path(f"desktop-pet-linux-{v}") / f"desktop-pet-linux-{v}.tar.gz"),
    ]


def character_artifact(v):
    return f"desktop-pet-character-packs-{v}"


def pack_spec(v, role):
    return ArtifactSpec("pack", Path(character_artifact(v)) / f"{role}-{v}.zip", role)


def expected_artifacts(ctx: ReleaseContext) -> list[ArtifactSpec]:
    return platform_specs(ctx.version) + [pack_spec(ctx.version, role) for role in ctx.registry]


def digest(path):
    sha = hashlib.sha256()
    with path.open("rb") as f:
        for block in iter(lambda: f.read(1024 * 1024), b""):
            sha.update(block)
    return sha.hexdigest()


def copy_and_digest(src: Path, dst: Path) -> str:
    sha = hashlib.sha256()
    with src.open("rb") as source, dst.open("xb") as target:
        for block in iter(lambda: source.read(1024 * 1024), b""):
            target.write(block)
            sha.update(block)
    return sha.hexdigest()


def _check_versions(ctx: ReleaseContext, tag=None):
    v = ctx.version
    if tag is not None and tag != f"v{v}":
        raise ValueError(f"tag {tag} does not match source v{v}")
    info = plistlib.loads((ctx.root / "macos/src/Info-pet.plist").read_bytes())
    for key in ("CFBundleShortVersionString", "CFBundleVersion"):
        if info[key] != v:
            raise ValueError(f"{key} does not match source version")
    rc = (ctx.root / "windows/res/DereqinaPet.rc").read_text(encoding="utf-8")
    for key in ("FILEVERSION", "PRODUCTVERSION"):
        if f"{key} {v.replace('.', ',')},0" not in rc:
            raise ValueError(f"{key} does not match source version")
    for key in ("FileVersion", "ProductVersion"):
        if f'VALUE "{key}", "{v}"' not in rc:
            raise ValueError(f"{key} does not match source version")
    if f"桌寵 {v} " not in (ctx.root / "linux/dereqina-pet.desktop").read_text(encoding="utf-8"):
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
        raise ValueError(f"unsafe archive path: {name!r}")
    if Path(parts[-1]).suffix.casefold() in SOURCE_SUFFIXES:
        raise ValueError(f"source model, texture or nested archive in public payload: {name!r}")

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
    raise ValueError(f"unexpected character payload: {relative!r}, expected rendered frames, masks or metadata")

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

# Archive readers and validation rules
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
            raise ValueError(f"non-regular ZIP entry: {name!r}")
        if not info.is_dir():
            check_runtime_character(name, kind, role)
        if name in entries:
            raise ValueError(f"duplicate archive entry: {name}")
        entries[name] = info
    return entries


def validate_windows(z, entries, ctx=None, role=None):
    require(entries, ["DesktopPet.exe", "pack/manifest.json", "Extras/manifest.json",
                    "Extras/release-pose.json", "fonts/OFL.txt", "NOTICE.txt", "README.md"], "windows")
    with z.open(entries["DesktopPet.exe"]) as exe:
        if exe.read(2) != b"MZ":
            raise ValueError("Windows executable is not PE")
    return z.read(entries["NOTICE.txt"])


def validate_macos(z, entries, ctx, role=None):
    app = "桌寵.app/Contents/"
    require(entries, [app + "MacOS/DesktopPet", app + "Info.plist",
                    app + "Resources/pack/manifest.json", app + "Resources/Extras/manifest.json",
                    app + "Resources/Extras/release-pose.json", app + "Resources/fonts/OFL.txt",
                    app + "Resources/NOTICE.txt", app + "Resources/AppIcon.icns", app + "_CodeSignature/CodeResources"], "macos")
    info = plistlib.loads(z.read(entries[app + "Info.plist"]))
    if info["CFBundleShortVersionString"] != ctx.version or info["CFBundleVersion"] != ctx.version:
        raise ValueError("macOS packaged version mismatch")
    if info.get("CFBundleName") != "桌寵" or info.get("CFBundleDisplayName") != "桌寵":
        raise ValueError("macOS application must be named 桌寵.app")
    if info.get("CFBundleIconFile") != "AppIcon.icns" or not z.read(entries[app + "Resources/AppIcon.icns"]).startswith(b"icns"):
        raise ValueError("missing macOS app icon")
    return z.read(entries[app + "Resources/NOTICE.txt"])


def validate_pack(z, entries, ctx, role):
    prefix = role + "/"
    need = {"manifest.json", "character.json", *ctx.registry[role]}
    require(entries, [prefix + name for name in need] + ["NOTICE.txt", "README.txt"], "pack")
    if any(name.startswith(prefix + "Extras/") for name in entries):
        require(entries, [prefix + "Extras/manifest.json"], "pack")
    meta = json.loads(z.read(entries[prefix + "character.json"]))
    if meta.get("id") != role:
        raise ValueError("unexpected character ID")
    expected = pack_files(ctx.root / "packs" / role, role)
    if set(entries) != {name for _, name in expected} | {"NOTICE.txt", "README.txt"}:
        raise ValueError("character archive contents differ from checkout")
    for source, name in expected:
        if hashlib.sha256(z.read(entries[name])).hexdigest() != digest(source):
            raise ValueError(f"character archive differs: {name}")
    if z.read(entries["README.txt"]) != (ctx.root / ".github/releases" / f"{role}.txt").read_bytes():
        raise ValueError("character README differs from checkout")
    return z.read(entries["NOTICE.txt"])


ZIP_VALIDATORS = {
    "windows": validate_windows,
    "macos": validate_macos,
    "pack": validate_pack,
}


def validate_zip(path, spec, ctx):
    if spec.kind == "pack":
        if spec.role not in ctx.registry:
            raise ValueError(f"unregistered character pack: {spec.role!r}")
        if path.stat().st_size > MAX_PACK_BYTES:
            raise ValueError("compressed size exceeds import limit")
    with zipfile.ZipFile(path) as z:
        entries = zip_entries(z, spec.kind, spec.role)
        if spec.kind == "pack":
            if len(entries) > MAX_ENTRIES or sum(i.file_size for i in entries.values()) > MAX_EXPANDED_BYTES:
                raise ValueError("character archive exceeds import limits")
            for name, info in entries.items():
                if info.file_size > MAX_ENTRY_BYTES:
                    raise ValueError(f"character archive exceeds import limits: {name!r}")
        bad = z.testzip()
        if bad:
            raise ValueError(f"bad CRC for {bad!r}")
        return ZIP_VALIDATORS[spec.kind](z, entries, ctx, spec.role)


def tar_entries(t):
    entries = {}
    for member in t:
        name = member.name
        check_public_path(name)
        if name in entries or not (member.isfile() or member.isdir()):
            raise ValueError(f"duplicate or non-regular tar entry: {name!r}")
        entries[name] = member
    return entries


def validate_linux(t, entries, ctx):
    prefix = f"desktop-pet-linux-{ctx.version}/"
    for name, member in entries.items():
        if member.isdir() and name == prefix.rstrip("/"):
            continue
        if not name.startswith(prefix):
            raise ValueError(f"unexpected Linux archive root: {name!r}")
        if member.isfile():
            check_runtime_character(name[len(prefix):], "linux")
    required = ("desktop-pet", "install.sh", "pack/manifest.json", "Extras/manifest.json",
                "Extras/release-pose.json", "fonts/OFL.txt", "NOTICE.txt", "README.md")
    require(entries, [prefix + name for name in required], "linux")
    executable = entries[prefix + "desktop-pet"]
    if not executable.mode & 0o111:
        raise ValueError("Linux executable has no execute permission")
    with t.extractfile(executable) as exe:
        if exe.read(4) != b"\x7fELF":
            raise ValueError("Linux executable is not ELF")
    with t.extractfile(entries[prefix + "NOTICE.txt"]) as notice:
        return notice.read()


def verify_artifact(path: Path, spec: ArtifactSpec, ctx: ReleaseContext) -> None:
    try:
        if spec.kind == "linux":
            with tarfile.open(path, "r:gz") as t:
                notice = validate_linux(t, tar_entries(t), ctx)
        else:
            notice = validate_zip(path, spec, ctx)
        if notice != ctx.notice_bytes:
            raise ValueError("notice differs from checkout")
    except (ValueError, zipfile.BadZipFile, tarfile.ReadError) as exc:
        raise ValueError(f"{path.name}: {exc}") from exc


# Packaging and collection share one context for the entire command.
def _make_pack(ctx: ReleaseContext, out: Path, role: str):
    if role not in ctx.registry:
        raise ValueError(f"unregistered character pack: {role!r}")
    spec = pack_spec(ctx.version, role)
    source = ctx.root / "packs" / role
    if not source.is_dir() or source.is_symlink():
        raise ValueError(f"missing or unsafe character directory: {role}")
    readme = ctx.root / ".github/releases" / f"{role}.txt"
    if not readme.is_file() or readme.is_symlink():
        raise ValueError(f"missing character release instructions: {role}")
    files = pack_files(source, role)
    out.mkdir(parents=True, exist_ok=True)
    dest = out / spec.filename
    with zipfile.ZipFile(dest, "x", zipfile.ZIP_DEFLATED, compresslevel=6) as z:
        for path, name in files:
            z.write(path, name)
        z.writestr("NOTICE.txt", ctx.notice_bytes)
        z.write(readme, "README.txt")
    verify_artifact(dest, spec, ctx)
    print(f"{dest.name} {digest(dest)}")


def _make_packs(ctx: ReleaseContext, out: Path):
    for role in ctx.registry:
        _make_pack(ctx, out, role)


def _collect(ctx: ReleaseContext, artifacts: Path, out: Path, tag=None):
    _check_versions(ctx, tag)
    specs = expected_artifacts(ctx)
    out.mkdir(parents=True, exist_ok=False)
    lines = []
    for spec in specs:
        source = artifacts / spec.rel_path
        if not source.is_file() or source.is_symlink() or source.stat().st_size == 0:
            raise ValueError(f"missing or empty build artifact: {source}")
        verify_artifact(source, spec, ctx)
        sha = copy_and_digest(source, out / spec.filename)
        lines.append(f"{sha}  {spec.filename}\n")
    pack_root = artifacts / character_artifact(ctx.version)
    if {p.name for p in pack_root.iterdir()} != {s.filename for s in specs if s.kind == "pack"}:
        raise ValueError("unexpected or missing character release artifacts")
    checksums = "".join(sorted(lines))
    (out / "SHA256SUMS.txt").write_text(checksums, encoding="ascii")
    print(checksums, end="")


# Compatibility entry points resolve ROOT at call time, including in patched tests.
def version():
    return ReleaseContext(ROOT).version


def character_registry():
    return ReleaseContext(ROOT).registry


def platform_assets(v):
    return {s.rel_path.parent.name: s.filename for s in platform_specs(v)}


def character_assets(v):
    return {role: pack_spec(v, role).filename for role in character_registry()}


def assets(v):
    result = platform_assets(v)
    result.update({f"{role}-{v}": name for role, name in character_assets(v).items()})
    return result


def check_versions(v, tag=None):
    _check_versions(ReleaseContext(ROOT, v), tag)


def check_zip(path, kind, v, role=None):
    if kind not in ZIP_VALIDATORS:
        raise ValueError(kind)
    verify_artifact(path, ArtifactSpec(kind, Path(path.name), role), ReleaseContext(ROOT, v))


def check_tar(path, v):
    verify_artifact(path, ArtifactSpec("linux", Path(path.name)), ReleaseContext(ROOT, v))


def make_pack(out, role):
    _make_pack(ReleaseContext(ROOT), out, role)


def make_packs(out):
    _make_packs(ReleaseContext(ROOT), out)


def collect(artifacts, out, tag=None):
    _collect(ReleaseContext(ROOT), artifacts, out, tag)


def main():
    parser = argparse.ArgumentParser()
    sub = parser.add_subparsers(dest="cmd", required=True)
    sub.add_parser("version")
    check = sub.add_parser("check-version", help="validate the source versions and character registry")
    check.add_argument("--tag")
    sub.add_parser("pack-paths", help="list registered paths for PET_BODY_SCALE_PACKS")
    artifact = sub.add_parser("artifact", help="resolve a platform archive filename and optional CI outputs")
    artifact.add_argument("platform", choices=["macos", "linux", "windows"])
    artifact.add_argument("version", nargs="?")
    artifact.add_argument("--outputs", type=Path)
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
    elif args.cmd == "check-version":
        ctx = ReleaseContext(ROOT)
        _check_versions(ctx, args.tag)
        expected_artifacts(ctx)  # Validate the registry before starting any builds.
        print(ctx.version)
    elif args.cmd == "pack-paths":
        ctx = ReleaseContext(ROOT)
        print("|".join(str(ctx.root / "packs" / role) for role in ctx.registry))
    elif args.cmd == "artifact":
        v = args.version or version()
        if not re.fullmatch(r"\d+\.\d+\.\d+", v):
            parser.error("invalid artifact version")
        spec = next(s for s in platform_specs(v) if s.kind == args.platform)
        if args.outputs:
            with args.outputs.open("a", encoding="utf-8") as outputs:
                print(f"name={spec.rel_path.parent.name}", file=outputs)
                print(f"filename={spec.filename}", file=outputs)
        print(spec.filename)
    elif args.cmd == "pack":
        if args.role:
            make_pack(args.out, args.role)
        else:
            make_packs(args.out)
    else:
        collect(args.artifacts, args.out, args.tag)


if __name__ == "__main__":
    main()
