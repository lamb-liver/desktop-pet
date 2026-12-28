import tempfile
import tarfile
import struct
import unittest
import zipfile
import io
import json
import shutil
import plistlib
from pathlib import Path
from unittest.mock import patch

import release_bundle as bundle


class ReleaseBundleTests(unittest.TestCase):
    def test_version_guard(self):
        v = bundle.version()
        bundle.check_versions(v, f"v{v}")
        with self.assertRaisesRegex(ValueError, "does not match"):
            bundle.check_versions(v, "v0.0.0")

    def test_missing_payload(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            with self.assertRaisesRegex(ValueError, "missing or empty build artifact"):
                bundle.collect(base, base / "stage")

    def test_windows_archive_guard(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "windows.zip"
            with zipfile.ZipFile(path, "w") as z:
                z.writestr("DesktopPet.exe", b"MZ")
            with self.assertRaisesRegex(ValueError, "missing pack/manifest.json"):
                bundle.check_zip(path, "windows", bundle.version())

    def test_ditto_utf8_without_zip_flag(self):
        # Recreate a common macOS ditto filename encoding: UTF-8 filename
        # bytes without bit 11 in the local and central ZIP headers.
        v = bundle.version()
        notice = (bundle.ROOT / "macos/NOTICE.txt").read_bytes()
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "mac.zip"
            root = "桌寵.app/Contents/"
            entries = {"MacOS/DesktopPet": b"fixture", "Info.plist": plistlib.dumps({
                "CFBundleVersion": v, "CFBundleShortVersionString": v, "CFBundleName": "桌寵",
                "CFBundleDisplayName": "桌寵", "CFBundleIconFile": "AppIcon.icns"}),
                "Resources/pack/manifest.json": b"{}", "Resources/Extras/manifest.json": b"{}",
                "Resources/Extras/release-pose.json": b"{}", "Resources/fonts/OFL.txt": b"",
                "Resources/AppIcon.icns": b"icns", "Resources/NOTICE.txt": notice, "_CodeSignature/CodeResources": b"fixture"}
            with zipfile.ZipFile(path, "w") as z:
                for entry, contents in entries.items():
                    z.writestr(root + entry, contents)
            raw = bytearray(path.read_bytes())
            for marker, offset in ((b"PK\x03\x04", 6), (b"PK\x01\x02", 8)):
                start = 0
                while (pos := raw.find(marker, start)) != -1:
                    flags, = struct.unpack_from("<H", raw, pos + offset)
                    struct.pack_into("<H", raw, pos + offset, flags & ~0x800)
                    start = pos + 4
            path.write_bytes(raw)
            with zipfile.ZipFile(path) as z:
                self.assertNotIn(root + "Info.plist", z.namelist())
            bundle.check_zip(path, "macos", v)

    def test_public_payload_rejects_models_paths_and_raw_texture(self):
        with tempfile.TemporaryDirectory() as tmp:
            src = Path(tmp) / "role"
            src.mkdir()
            render = src / "frames" / "idle" / "000.png"
            render.parent.mkdir(parents=True)
            render.write_bytes(b"frame")
            self.assertEqual(len(bundle.pack_files(src)), 1)
            for filename in ("source.PMX", "original.rar", "texture.png"):
                illegal = src / filename
                illegal.write_bytes(b"fixture")
                with self.assertRaises(ValueError):
                    bundle.pack_files(src)
                illegal.unlink()
            for entry in ("pack/../model.pmx", "pack/texture.png", "source/model.PMX", "model.rar", "/absolute"):
                path = Path(tmp) / "archive.zip"
                with zipfile.ZipFile(path, "w") as z:
                    z.writestr(entry, b"fixture")
                with zipfile.ZipFile(path) as z:
                    with self.assertRaises(ValueError):
                        bundle.zip_entries(z, "windows")
            path = Path(tmp) / "link.zip"
            with zipfile.ZipFile(path, "w") as z:
                info = zipfile.ZipInfo("pack/frames/idle/000.png")
                info.create_system = 3
                info.external_attr = 0o120777 << 16
                z.writestr(info, b"target")
            with zipfile.ZipFile(path) as z:
                with self.assertRaisesRegex(ValueError, "non-regular ZIP"):
                    bundle.zip_entries(z, "windows")
            for name, type_ in (("source.pmx", tarfile.REGTYPE), ("pack/texture.png", tarfile.REGTYPE),
                                ("pack/link", tarfile.SYMTYPE), ("../escaped", tarfile.REGTYPE)):
                v = bundle.version()
                path = Path(tmp) / "linux.tar.gz"
                with tarfile.open(path, "w:gz") as t:
                    info = tarfile.TarInfo("desktop-pet-linux-" + v + "/" + name)
                    info.type = type_
                    t.addfile(info)
                with self.assertRaises(ValueError):
                    bundle.check_tar(path, v)

    def test_registry_rejects_reserved_or_duplicate_ids(self):
        with tempfile.TemporaryDirectory() as tmp:
            registry = Path(tmp) / bundle.PACK_REGISTRY
            registry.parent.mkdir(parents=True)
            with patch.object(bundle, "ROOT", Path(tmp)):
                for ids in (["role", "role"], ["../role"], ["dereqina"], ["desktop-pet-linux"]):
                    registry.write_text(json.dumps([{"id": x, "required": []} for x in ids]))
                    with self.assertRaises(ValueError):
                        bundle.character_registry()

    def test_full_fixture_and_hashes(self):
        v = bundle.version()
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            root = base / "checkout"
            for rel in ("shared/version.hpp", "macos/src/Info-pet.plist", "windows/res/DereqinaPet.rc",
                        "linux/dereqina-pet.desktop", "macos/NOTICE.txt"):
                target = root / rel
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(bundle.ROOT / rel, target)
            notice = (root / "macos/NOTICE.txt").read_bytes()
            roles = ["phoenix-fantasy", "remielle-shadow-pool", "fourth-test-role"]
            registry = root / bundle.PACK_REGISTRY
            registry.parent.mkdir(parents=True)
            registry.write_text(json.dumps([{"id": role, "required": [] if i == 2 else ["Extras/manifest.json", "Extras/release-pose.json", "dialogue.json"]}
                                            for i, role in enumerate(roles)]))
            for i, role in enumerate(roles):
                source = root / "packs" / role
                for name in (["manifest.json", "dialogue.json", "Extras/manifest.json", "Extras/release-pose.json"] if i < 2 else ["manifest.json"]):
                    f = source / name
                    f.parent.mkdir(parents=True, exist_ok=True)
                    f.write_text("{}")
                (source / "character.json").write_text(json.dumps({"id": role}))
                (registry.parent / f"{role}.txt").write_text(f"适用於桌寵 v{v}")
            with patch.object(bundle, "ROOT", root):
                packroot = base / "artifacts" / bundle.character_artifact(v)
                bundle.make_packs(packroot)
                self.assertEqual({p.name for p in packroot.iterdir()}, set(bundle.character_assets(v).values()))
                for folder, name in bundle.platform_assets(v).items():
                    parent = base / "artifacts" / folder
                    parent.mkdir(parents=True)
                    path = parent / name
                    if "linux" in folder:
                        with tarfile.open(path, "w:gz") as t:
                            for entry, contents in {
                                "desktop-pet": b"\x7fELF", "install.sh": b"",
                                "pack/manifest.json": b"{}", "Extras/manifest.json": b"{}",
                                "Extras/release-pose.json": b"{}", "fonts/OFL.txt": b"",
                                "README.md": b"", "NOTICE.txt": notice,
                            }.items():
                                info = tarfile.TarInfo(f"desktop-pet-linux-{v}/{entry}")
                                info.size = len(contents)
                                info.mode = 0o755 if entry == "desktop-pet" else 0o644
                                t.addfile(info, io.BytesIO(contents))
                    else:
                        with zipfile.ZipFile(path, "w") as z:
                            files = {"pack/manifest.json": b"{}", "Extras/manifest.json": b"{}",
                                     "Extras/release-pose.json": b"{}", "fonts/OFL.txt": b"",
                                     "NOTICE.txt": notice}
                            if "macos" in folder:
                                prefix = "桌寵.app/Contents/"
                                for entry, contents in files.items():
                                    z.writestr(prefix + "Resources/" + entry, contents)
                                z.writestr(prefix + "Info.plist", plistlib.dumps({
                                    "CFBundleVersion": v, "CFBundleShortVersionString": v, "CFBundleName": "桌寵",
                                    "CFBundleDisplayName": "桌寵", "CFBundleIconFile": "AppIcon.icns"}))
                                z.writestr(prefix + "Resources/AppIcon.icns", b"icns")
                                z.writestr(prefix + "MacOS/DesktopPet", b"fixture")
                                z.writestr(prefix + "_CodeSignature/CodeResources", b"fixture")
                            else:
                                for entry, contents in files.items():
                                    z.writestr(entry, contents)
                                z.writestr("DesktopPet.exe", b"MZ")
                                z.writestr("README.md", b"fixture")
                out = base / "stage"
                bundle.collect(base / "artifacts", out, f"v{v}")
                parsed = dict(line.split("  ", 1)[::-1] for line in
                              (out / "SHA256SUMS.txt").read_text().splitlines())
                self.assertEqual(set(parsed), set(bundle.assets(v).values()))
                for name, sha in parsed.items():
                    self.assertEqual(bundle.digest(out / name), sha)
                # Unknown files cannot silently join the release, even in a registered artifact folder.
                (packroot / "unregistered.zip").write_bytes(b"fixture")
                with self.assertRaisesRegex(ValueError, "unexpected or missing"):
                    bundle.collect(base / "artifacts", base / "unexpected")
                (packroot / "unregistered.zip").unlink()
                archive = packroot / bundle.character_assets(v)[roles[1]]
                with zipfile.ZipFile(archive, "a") as z:
                    z.writestr(roles[1]+"/original.pmx", b"blocked")
                with self.assertRaises(ValueError):
                    bundle.check_zip(archive, "pack", v, roles[1])


if __name__ == "__main__":
    unittest.main()
