import tempfile
import tarfile
import struct
import unittest
import zipfile
import io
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

    def test_full_fixture_and_hashes(self):
        v = bundle.version()
        notice = (bundle.ROOT / "macos/NOTICE.txt").read_bytes()
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            source = base / "pack"
            source.mkdir()
            for name in ("manifest.json", "dialogue.json", "Extras/manifest.json", "Extras/release-pose.json"):
                p = source / name
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_text("{}")
            (source / "character.json").write_text('{"id":"phoenix-fantasy"}')
            with patch.object(bundle, "pack_files", return_value=[
                (path, f"phoenix-fantasy/{path.relative_to(source).as_posix()}")
                for path in source.rglob("*") if path.is_file()
            ]):
                for folder, name in bundle.assets(v).items():
                    parent = base / "artifacts" / folder
                    parent.mkdir(parents=True)
                    path = parent / name
                    if folder.startswith("phoenix"):
                        bundle.make_pack(parent)
                    elif "linux" in folder:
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
                                root = "桌寵.app/Contents/"
                                for entry, contents in files.items():
                                    z.writestr(root + "Resources/" + entry, contents)
                                z.writestr(root + "Info.plist", plistlib.dumps({
                                    "CFBundleVersion": v, "CFBundleShortVersionString": v, "CFBundleName": "桌寵",
                                    "CFBundleDisplayName": "桌寵", "CFBundleIconFile": "AppIcon.icns"}))
                                z.writestr(root + "Resources/AppIcon.icns", b"icns")
                                z.writestr(root + "MacOS/DesktopPet", b"fixture")
                                z.writestr(root + "_CodeSignature/CodeResources", b"fixture")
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


if __name__ == "__main__":
    unittest.main()
