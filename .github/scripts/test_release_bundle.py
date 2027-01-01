import hashlib
import io
import json
import plistlib
import struct
import tarfile
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import patch

import release_bundle as bundle


ROLES = ("phoenix-fantasy", "remielle-shadow-pool", "fourth-test-role")
NOTICE = "桌寵測試\n".encode("utf-8")


def info_plist(v):
    return plistlib.dumps({
        "CFBundleVersion": v, "CFBundleShortVersionString": v, "CFBundleName": "桌寵",
        "CFBundleDisplayName": "桌寵", "CFBundleIconFile": "AppIcon.icns",
    })


def make_fake_checkout(root, version="1.2.3"):
    def write(name, contents):
        path = root / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(contents if isinstance(contents, bytes) else contents.encode("utf-8"))

    write("shared/version.hpp", f'#define DEREQINA_VERSION "{version}"\n')
    write("macos/NOTICE.txt", NOTICE)
    write("macos/src/Info-pet.plist", info_plist(version))
    number = version.replace(".", ",") + ",0"
    write("windows/res/DereqinaPet.rc",
          f'FILEVERSION {number}\nPRODUCTVERSION {number}\n'
          f'VALUE "FileVersion", "{version}"\nVALUE "ProductVersion", "{version}"\n')
    write("linux/dereqina-pet.desktop", f"Comment=桌寵 {version} fixture\n")
    registry = []
    for i, role in enumerate(ROLES):
        required = ["Extras/manifest.json", "Extras/release-pose.json", "dialogue.json"] if i < 2 else []
        registry.append({"id": role, "required": required})
        for name in ["manifest.json", *required]:
            write(f"packs/{role}/{name}", "{}")
        write(f"packs/{role}/character.json", json.dumps({"id": role}))
        write(f".github/releases/{role}.txt", f"適用於桌寵 v{version}")
    write(bundle.PACK_REGISTRY, json.dumps(registry))
    return bundle.ReleaseContext(root)


def resources(notice):
    return {"pack/manifest.json": b"{}", "Extras/manifest.json": b"{}",
            "Extras/release-pose.json": b"{}", "fonts/OFL.txt": b"", "NOTICE.txt": notice}


def build_macos_zip(path, v, notice):
    prefix = "桌寵.app/Contents/"
    with zipfile.ZipFile(path, "w") as z:
        for name, contents in resources(notice).items():
            z.writestr(prefix + "Resources/" + name, contents)
        z.writestr(prefix + "Info.plist", info_plist(v))
        z.writestr(prefix + "Resources/AppIcon.icns", b"icns")
        z.writestr(prefix + "MacOS/DesktopPet", b"fixture")
        z.writestr(prefix + "_CodeSignature/CodeResources", b"fixture")


def build_windows_zip(path, notice):
    with zipfile.ZipFile(path, "w") as z:
        for name, contents in resources(notice).items():
            z.writestr(name, contents)
        z.writestr("DesktopPet.exe", b"MZ")
        z.writestr("README.md", b"fixture")


def build_linux_tar(path, v, notice, extra=None):
    files = {**resources(notice), "desktop-pet": b"\x7fELF", "install.sh": b"", "README.md": b""}
    with tarfile.open(path, "w:gz") as t:
        for name, contents in files.items():
            info = tarfile.TarInfo(f"desktop-pet-linux-{v}/{name}")
            info.size = len(contents)
            info.mode = 0o755 if name == "desktop-pet" else 0o644
            t.addfile(info, io.BytesIO(contents))
        if extra:
            t.addfile(extra)


class ReleaseBundleTests(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.base = Path(tmp.name)
        self.ctx = make_fake_checkout(self.base / "checkout")
        self.artifacts = self.base / "artifacts"
        self.packs = self.artifacts / bundle.character_artifact(self.ctx.version)
        root = patch.object(bundle, "ROOT", self.ctx.root)
        root.start()
        self.addCleanup(root.stop)

    def test_version_guard(self):
        self.assertEqual(bundle.version(), "1.2.3")
        bundle.check_versions("1.2.3", "v1.2.3")
        with self.assertRaisesRegex(ValueError, "does not match"):
            bundle.check_versions("1.2.3", "v0.0.0")

    def test_cache_is_local_to_context(self):
        self.assertEqual(self.ctx.notice_bytes, NOTICE)
        self.assertEqual(tuple(self.ctx.registry), ROLES)
        (self.ctx.root / "macos/NOTICE.txt").unlink()
        (self.ctx.root / bundle.PACK_REGISTRY).unlink()
        with patch.object(bundle, "ROOT", make_fake_checkout(self.base / "other", "2.0.1").root):
            self.assertEqual(bundle.version(), "2.0.1")
            self.assertEqual(self.ctx.version, "1.2.3")
            self.assertEqual(self.ctx.notice_bytes, NOTICE)
            self.assertEqual(tuple(self.ctx.registry), ROLES)
        self.assertEqual(bundle.version(), "1.2.3")
        with self.assertRaises(FileNotFoundError):
            bundle.character_registry()

    def test_missing_payload(self):
        with self.assertRaisesRegex(ValueError, "missing or empty build artifact"):
            bundle.collect(self.artifacts, self.base / "stage")

    def test_windows_archive_guard(self):
        path = self.base / "windows.zip"
        with zipfile.ZipFile(path, "w") as z:
            z.writestr("DesktopPet.exe", b"MZ")
        with self.assertRaisesRegex(ValueError, "missing pack/manifest.json"):
            bundle.check_zip(path, "windows", self.ctx.version)
        build_windows_zip(path, b"wrong")
        with self.assertRaisesRegex(ValueError, "windows.zip: notice differs"):
            bundle.check_zip(path, "windows", self.ctx.version)

    def test_ditto_utf8_without_zip_flag(self):
        v = self.ctx.version
        path = self.base / "mac.zip"
        build_macos_zip(path, v, NOTICE)
        # ditto can write UTF-8 names without bit 11 in either ZIP header.
        raw = bytearray(path.read_bytes())
        for marker, offset in ((b"PK\x03\x04", 6), (b"PK\x01\x02", 8)):
            start = 0
            while (pos := raw.find(marker, start)) != -1:
                flags, = struct.unpack_from("<H", raw, pos + offset)
                struct.pack_into("<H", raw, pos + offset, flags & ~0x800)
                start = pos + 4
        path.write_bytes(raw)
        with zipfile.ZipFile(path) as z:
            self.assertNotIn("桌寵.app/Contents/Info.plist", z.namelist())
        bundle.check_zip(path, "macos", v)

    def test_pack_files_reject_sources(self):
        src = self.base / "role"
        render = src / "frames/idle/000.png"
        render.parent.mkdir(parents=True)
        render.write_bytes(b"frame")
        self.assertEqual(len(bundle.pack_files(src)), 1)
        for filename in ("source.PMX", "original.rar", "texture.png"):
            with self.subTest(filename=filename):
                illegal = src / filename
                illegal.write_bytes(b"fixture")
                try:
                    with self.assertRaises(ValueError):
                        bundle.pack_files(src)
                finally:
                    illegal.unlink()

    def test_zip_paths(self):
        for name in ("pack/../model.pmx", "pack/texture.png", "source/model.PMX", "model.rar", "/absolute"):
            with self.subTest(name=name):
                with zipfile.ZipFile(self.base / "archive.zip", "w") as z:
                    z.writestr(name, b"fixture")
                    with self.assertRaises(ValueError):
                        bundle.zip_entries(z, "windows")

    def test_zip_symlink(self):
        with zipfile.ZipFile(self.base / "link.zip", "w") as z:
            info = zipfile.ZipInfo("pack/frames/idle/000.png")
            info.create_system = 3
            info.external_attr = 0o120777 << 16
            z.writestr(info, b"target")
            with self.assertRaisesRegex(ValueError, "non-regular ZIP"):
                bundle.zip_entries(z, "windows")

    def test_tar_paths_and_symlink(self):
        path = self.base / "linux.tar.gz"
        for name in ("source.pmx", "pack/texture.png", "pack/link", "../escaped"):
            with self.subTest(name=name):
                info = tarfile.TarInfo(f"desktop-pet-linux-{self.ctx.version}/{name}")
                if name == "pack/link":
                    info.type = tarfile.SYMTYPE
                build_linux_tar(path, self.ctx.version, NOTICE, extra=info)
                with self.assertRaises(ValueError):
                    bundle.check_tar(path, self.ctx.version)

    def test_registry_rejects_reserved_or_duplicate_ids(self):
        registry = self.ctx.root / bundle.PACK_REGISTRY
        for ids in (["role", "role"], ["../role"], ["dereqina"], ["desktop-pet-linux"]):
            with self.subTest(ids=ids):
                data = [{"id": x, "required": []} for x in ids]
                registry.write_text(json.dumps(data), encoding="utf-8")
                with self.assertRaises(ValueError):
                    bundle.character_registry()

    def build_artifacts(self):
        v = self.ctx.version
        bundle.make_packs(self.packs)
        self.assertEqual({p.name for p in self.packs.iterdir()}, {f"{role}-{v}.zip" for role in ROLES})
        for spec in bundle.platform_specs(v):
            path = self.artifacts / spec.rel_path
            path.parent.mkdir(parents=True)
            if spec.kind == "linux":
                build_linux_tar(path, v, NOTICE)
            elif spec.kind == "macos":
                build_macos_zip(path, v, NOTICE)
            else:
                build_windows_zip(path, NOTICE)

    def test_full_fixture_and_hashes(self):
        self.build_artifacts()
        out = self.base / "stage"
        bundle.collect(self.artifacts, out, "v1.2.3")
        lines = (out / "SHA256SUMS.txt").read_text(encoding="ascii").splitlines()
        parsed = dict(line.split("  ", 1)[::-1] for line in lines)
        self.assertEqual(set(parsed), set(bundle.assets(self.ctx.version).values()))
        for spec in bundle.expected_artifacts(self.ctx):
            with self.subTest(name=spec.filename):
                src = (self.artifacts / spec.rel_path).read_bytes()
                self.assertEqual((out / spec.filename).read_bytes(), src)
                self.assertEqual(parsed[spec.filename], hashlib.sha256(src).hexdigest())

    def test_unregistered_archive(self):
        self.build_artifacts()
        (self.packs / "unregistered.zip").write_bytes(b"fixture")
        with self.assertRaisesRegex(ValueError, "unexpected or missing"):
            bundle.collect(self.artifacts, self.base / "unexpected")

    def test_tampered_pack(self):
        role = ROLES[1]
        bundle.make_pack(self.packs, role)
        archive = self.packs / bundle.character_assets(self.ctx.version)[role]
        with zipfile.ZipFile(archive, "a") as z:
            z.writestr(role + "/original.pmx", b"blocked")
        with self.assertRaises(ValueError):
            bundle.check_zip(archive, "pack", self.ctx.version, role)

    def test_copy_and_digest_multiple_chunks(self):
        src, dst = self.base / "input", self.base / "output"
        payload = b"x" * (1024 * 1024) + b"last"
        src.write_bytes(payload)
        self.assertEqual(bundle.copy_and_digest(src, dst), hashlib.sha256(payload).hexdigest())
        self.assertEqual(dst.read_bytes(), payload)


if __name__ == "__main__":
    unittest.main()
