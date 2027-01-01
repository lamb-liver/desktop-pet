"""Synthetic shared ZIP extractor tests; never access a real profile or model."""
from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile
import zipfile

def main(exe):
    with tempfile.TemporaryDirectory(prefix="pet-zip-security-") as temp:
        root = Path(temp)
        base = [("role/manifest.json", b"{}"), ("role/character.json", b'{"id":"fixture"}')]
        header = (Path(__file__).resolve().parents[2] / "shared/version.hpp").read_text(encoding="utf-8")
        version = re.search(r'#define DEREQINA_VERSION "([^"]+)"', header)[1]
        readme = f"適用於桌寵 v{version}".encode("utf-8")
        cases = [("valid", True, base),
                 ("stored_empty", True, base + [("role/empty.txt", b"")]),
                 ("deflated", True, base + [("role/empty.txt", b""), ("README.txt", readme)]),
                 ("wrong_version", False, base + [("README.txt", readme + b"-wrong")]),
                 ("deflated_crc", False, base),
                 ("traversal", False, base + [("role/../../escaped.txt", b"x")]),
                 ("absolute", False, base + [("/escaped.txt", b"x")]),
                 ("drive", False, base + [("role/C:stream.txt", b"x")]),
                 ("backslash", False, base + [("role/..\\escaped.txt", b"x")]),
                 ("hidden", False, base + [("role/.git/config.txt", b"x")]),
                 ("device", False, base + [("role/CON.txt", b"x")]),
                 ("duplicate", False, base + [("role/Frames.png", b"x"), ("role/frames.png", b"x")]),
                 ("second_role", False, base + [("other/file.txt", b"x")]),
                 ("model", False, base + [("role/source.pmx", b"x")]),
                 ("missing_manifest", False, base[1:])]
        link = zipfile.ZipInfo("role/link.txt")
        link.create_system = 3
        link.external_attr = 0o120777 << 16
        cases += [("symlink", False, base + [(link, b"../../escaped.txt")]),
                  ("crc", False, base), ("oversize_header", False, base)]
        for name, allow, entries in cases:
            arc, stage = root / (name + ".zip"), root / name
            stage.mkdir()
            method = zipfile.ZIP_DEFLATED if name.startswith("deflated") or name == "oversize_header" else zipfile.ZIP_STORED
            with zipfile.ZipFile(arc, "w", method) as z:
                for filename, data in entries:
                    z.writestr(filename, data)
            if name == "valid":
                subprocess.run([str(exe), "limits", str(arc), str(stage)], check=True)
            if name in ("crc", "deflated_crc", "oversize_header"):
                raw = bytearray(arc.read_bytes())
                local, central = raw.find(b"PK\x03\x04"), raw.find(b"PK\x01\x02")
                assert local >= 0 and central >= 0
                if name.endswith("crc"):
                    original = struct.unpack_from("<I", raw, local + 14)[0] ^ 1
                    struct.pack_into("<I", raw, local + 14, original)
                    struct.pack_into("<I", raw, central + 16, original)
                else:
                    struct.pack_into("<I", raw, local + 22, 32 * 1024 * 1024 + 1)
                    struct.pack_into("<I", raw, central + 24, 32 * 1024 * 1024 + 1)
                arc.write_bytes(raw)
            subprocess.run([str(exe), "allow" if allow else "reject", str(arc), str(stage)], check=True)
            if allow:
                assert (stage / "manifest.json").read_bytes() == b"{}"
            if name in ("stored_empty", "deflated"):
                assert (stage / "empty.txt").read_bytes() == b""
            if name == "deflated":
                assert (stage / ".release").read_text(encoding="utf-8") == version
            assert not (root / "escaped.txt").exists()
        rejected = sum(not allowed for _, allowed, _ in cases)
        print(f"PASS shared extractor: {len(cases)} synthetic ZIP cases, {rejected} rejected, null paths and total limit")

if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve())
