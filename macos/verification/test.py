"""Build the actual Swift sources with an isolated AppKit test entry point."""
from __future__ import annotations
import argparse
from dataclasses import dataclass
import difflib
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import struct
import subprocess
import sys
import tempfile
import zipfile

V = Path(__file__).resolve().parent
ROOT = V.parent
SHARED = ROOT.parent / "shared"


@dataclass(frozen=True)
class Suite:
    files: tuple[str, ...]
    mock_windows: bool = True
    zip_fixtures: bool = False
    legacy_replay: bool = False


SUITES = {
    "default": Suite(("regression", "routing", "cases", "extra", "timing",
                      "interaction", "TestPackBuilder", "character_pack"), zip_fixtures=True),
    "real": Suite(("AppKitSmokeHelpers", "real"), mock_windows=False),
    "recovery": Suite(("recovery",), mock_windows=False),
    "startup": Suite(("startup",)),
    "desktop": Suite(("desktop",)),
    "replay": Suite(("replay",), legacy_replay=True),
    "dialog": Suite(("AppKitSmokeHelpers", "dialog"), zip_fixtures=True),
    "body-scale": Suite(("body_scale",)),
}


def parse_args():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("pack", type=Path, help="path to the built-in character pack")
    suites = parser.add_mutually_exclusive_group()
    suites.add_argument("--suite", choices=SUITES, default="default",
                        help="verification suite (default: %(default)s)")
    suites.add_argument("--case", choices=["landing", "pass", "stroke", "sill", "walk", "timer"],
                        help="run just one controller scenario at the preset sizes")
    for name in SUITES:
        if name != "default":
            suites.add_argument("--" + name, action="store_const", const=name, dest="suite",
                                help="alias for --suite " + name)
    parser.add_argument("--target", default=f"{platform.machine()}-apple-macos13.0",
                        help="Swift and C++ target triple (default: %(default)s)")
    parser.add_argument("--object-cache", type=Path,
                        help="optional private directory for the content-keyed C++ object cache")
    return parser.parse_args()


def read(name: str) -> str:
    path = V / (name + ".swift")
    # Keep errors and #filePath/#line in the checked-in test fragment, not an
    # ephemeral concatenated main.swift. JSON string quoting handles paths.
    location = json.dumps(str(path), ensure_ascii=False)
    return f'#sourceLocation(file: {location}, line: 1)\n' + path.read_text(encoding="utf-8") + '\n#sourceLocation()\n'


def make_main(suite: Suite) -> str:
    setup = """PetRuntime.defaults = prefs
CharacterPackCatalog.supportRootOverride = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("dereqina-support")
CharacterPackCatalog.packsRootOverride = CharacterPackCatalog.supportRoot.appendingPathComponent("packs")
PetRuntime.resources = URL(fileURLWithPath:CommandLine.arguments[2])
PetRuntime.cursor = { mockCursor }
PetRuntime.buttons = { 0 }
print("Host reduce motion:", PetRuntime.systemReduceMotion())
PetRuntime.systemReduceMotion = { false }
"""
    if suite.mock_windows:
        setup += 'PetRuntime.windows = { _ in mockWindows }\n'
    return ("import AppKit\nimport QuartzCore\n"
            "let app = NSApplication.shared\napp.setActivationPolicy(.accessory)\n"
            + read("begin") + setup + "let companion = Companion3D()\n"
            + read("panels") + read("helpers")
            + ''.join(read(name) for name in suite.files))


def compile_pack_import(work: Path, target: str, cache: Path | None) -> Path:
    obj = work / "pack_import.o"
    flags = ["clang++", "-target", target, "-std=c++17", "-O2"]
    source = str(SHARED / "pack_import.cpp")
    if cache is None:
        subprocess.run([*flags, "-DPET_USE_ZLIB", "-c", source, "-o", str(obj)], check=True)
        return obj
    # Key the *actual preprocessed input*, including all transitively included
    # project/SDK headers and defines, along with compiler identity and flags.
    # Compile the same bytes to avoid races between fingerprinting and compile.
    cache = cache.expanduser().resolve()
    cache.mkdir(mode=0o700, parents=True, exist_ok=True)
    preprocessed = work / "pack_import.ii"
    subprocess.run([*flags, "-DPET_USE_ZLIB", "-E", source, "-o", str(preprocessed)], check=True)
    digest = hashlib.sha256()
    digest.update(subprocess.check_output(["clang++", "--version"]))
    digest.update(json.dumps(flags).encode("utf-8"))
    digest.update(preprocessed.read_bytes())
    key = cache / (digest.hexdigest() + ".o")
    if key.is_file():
        shutil.copyfile(key, obj)
        print("C++ object cache hit", flush=True)
        return obj
    subprocess.run([*flags, "-x", "c++-cpp-output", "-c", str(preprocessed), "-o", str(obj)], check=True)
    # Publish only a completed object. Temporary and destination files are on
    # the same filesystem, so concurrent cache misses cannot leave a partial.
    with tempfile.NamedTemporaryFile(dir=cache, prefix=".pack_import-", delete=False) as output:
        pending = Path(output.name)
    try:
        shutil.copyfile(obj, pending)
        os.replace(pending, key)
    finally:
        pending.unlink(missing_ok=True)
    print("C++ object cache miss", flush=True)
    return obj


def compile_runner(work: Path, suite: Suite, target: str, object_cache: Path | None) -> Path:
    main = work / "main.swift"
    main.write_text(make_main(suite), encoding="utf-8")
    sources = sorted(str(x) for x in (ROOT / "src").glob("*.swift") if x.name != "main.swift")
    exe = work / "runner"
    obj = compile_pack_import(work, target, object_cache)
    subprocess.run(["swiftc", "-import-objc-header", str(SHARED / "pack_import.h"), str(obj),
                    "-lc++", "-lz", "-Onone", "-target", target, *sources,
                    str(main), "-o", str(exe)], check=True)
    return exe


def build_zip_fixtures(work: Path) -> None:
    pack_dir = ROOT.parent / "packs/phoenix-fantasy"
    with zipfile.ZipFile(work / "valid.zip", "w", zipfile.ZIP_DEFLATED, compresslevel=1) as z:
        for file in pack_dir.rglob("*"):
            if file.is_file() and not file.name.startswith("."):
                z.write(file, file.relative_to(pack_dir.parent))
        z.write(ROOT.parent / ".github/releases/phoenix-fantasy.txt", "README.txt")
    for case, name in [("escape", "../escape.txt"), ("link", "pack/link.png"),
                       ("case", "pack/MANIFEST.json"), ("wrong", "README.txt"),
                       ("corrupt", "pack/invalid.png"), ("limit", "pack/large.png")]:
        path = work / (case + ".zip")
        with zipfile.ZipFile(path, "w") as z:
            z.writestr("pack/manifest.json", "{}")
            z.writestr("pack/character.json", "{}")
            entry = zipfile.ZipInfo(name)
            if case == "link":
                entry.external_attr = 0o120777 << 16
            z.writestr(entry, "適用於桌寵 v0.0.1 程式" if case == "wrong" else "fixture")
        if case == "corrupt":
            path.write_bytes(path.read_bytes().replace(b"fixture", b"invalid"))
        if case == "limit":
            blob = bytearray(path.read_bytes())
            for offset in [blob.rfind(b"PK\x03\x04") + 22, blob.rfind(b"PK\x01\x02") + 24]:
                struct.pack_into("<I", blob, offset, 33 * 1024 * 1024)
                struct.pack_into("<I", blob, offset - 4, 33 * 1024 * 1024)
            path.write_bytes(blob)


def prepare_legacy_replay(work: Path, pack: Path) -> tuple[Path, Path]:
    # Keep the historic replay a true uncalibrated legacy-pack regression.
    # Calibrated geometry has its own actual-panel/body-scale test; no old
    # positional expectations are silently rewritten for the new sizes.
    resources = work / "legacy-replay-resources"
    resources.mkdir()
    legacy = resources / "pack"
    shutil.copytree(pack, legacy)
    shutil.copytree(ROOT / "Extras", resources / "Extras")
    character = legacy / "character.json"
    if character.exists():
        metadata = json.loads(character.read_text(encoding="utf-8"))
        metadata.pop("bodyScale", None)
        metadata.pop("gaitContact", None)
        character.write_text(json.dumps(metadata, ensure_ascii=False), encoding="utf-8")
    return legacy, resources


def verify_replay(stdout: str) -> None:
    expected = (V / "replay.expected").read_text(encoding="utf-8").splitlines(keepends=True)
    actual = [line for line in stdout.splitlines(keepends=True) if line.startswith("TRACE ")]
    if not actual or actual != expected:
        print(stdout)
        sys.exit("FAIL replay\n" + ''.join(difflib.unified_diff(expected, actual, "Build 40", "current")))
    print(f"PASS replay ({len(actual)} checkpoints)")


def main() -> None:
    args = parse_args()
    pack = args.pack.expanduser().resolve()
    suite = Suite(("cases",)) if args.case else SUITES[args.suite]
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        exe = compile_runner(work, suite, args.target, args.object_cache)
        if suite.zip_fixtures:
            build_zip_fixtures(work)
        resources = ROOT
        if suite.legacy_replay:
            pack, resources = prepare_legacy_replay(work, pack)
        result = subprocess.run([str(exe), str(pack), str(resources), *([args.case] if args.case else [])], cwd=work,
                                timeout=120, stdout=subprocess.PIPE if suite.legacy_replay else None,
                                text=True, encoding="utf-8")
        if result.returncode and result.stdout:
            print(result.stdout)
        result.check_returncode()
        if suite.legacy_replay:
            verify_replay(result.stdout)


if __name__ == "__main__":
    main()
