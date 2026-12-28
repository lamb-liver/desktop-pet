"""Synthetic shared ZIP extractor tests; never access a real profile or model."""
from pathlib import Path
import struct
import subprocess
import sys
import tempfile
import zipfile

def main(exe):
    with tempfile.TemporaryDirectory(prefix="pet-zip-security-") as temp:
        root = Path(temp)
        base = [("role/manifest.json", b"{}"), ("role/character.json", b'{"id":"fixture"}')]
        cases = [("valid", True, base),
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
            with zipfile.ZipFile(arc, "w", zipfile.ZIP_STORED) as z:
                for filename, data in entries:
                    z.writestr(filename, data)
            if name in ("crc", "oversize_header"):
                raw = bytearray(arc.read_bytes())
                local, central = raw.find(b"PK\x03\x04"), raw.find(b"PK\x01\x02")
                assert local >= 0 and central >= 0
                if name == "crc":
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
            assert not (root / "escaped.txt").exists()
        print(f"PASS shared extractor: {len(cases)} synthetic ZIP cases, {len(cases)-1} rejected")

if __name__ == "__main__":
    main(Path(sys.argv[1]).resolve())
