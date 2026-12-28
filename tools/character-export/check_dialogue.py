"""Run built probes with temporary local fixtures. Never publish the mock ZIP."""
import json
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import zipfile


def main(bin_dir):
    source = Path("packs/phoenix-fantasy")
    draft = Path("tools/character-export/drafts/remielle-shadow-pool")
    version = re.search(r'#define DEREQINA_VERSION "([^"]+)"',
                        Path("shared/version.hpp").read_text(encoding="utf8"))[1]

    def run(name, *args):
        executable = name + (".exe" if sys.platform == "win32" else "")
        subprocess.run([(bin_dir / executable).resolve(), *args], check=True)

    with tempfile.TemporaryDirectory(dir=bin_dir) as temp:
        root = bin_dir / Path(temp).name
        mock = root / "remielle-shadow-pool"
        shutil.copytree(source, mock)
        for file in ("character.json", "dialogue.json"):
            shutil.copyfile(draft / file, mock / file)
        builtin = Path("macos/dialogue.inc").read_text(encoding="utf8")
        run("dialogue_rules", "builtin", str(sum("|" in line for line in builtin.splitlines())))
        archives = []
        for pack in (source, mock):
            archive = root / (pack.name + ".zip")
            with zipfile.ZipFile(archive, "w", zipfile.ZIP_DEFLATED, compresslevel=1) as out:
                out.writestr("README.txt", f"適用於桌寵 v{version}\n")
                for file in sorted(pack.rglob("*")):
                    if file.is_file():
                        out.write(file, file.relative_to(pack.parent).as_posix())
            archives.append(archive)
            data = json.loads((pack / "dialogue.json").read_text(encoding="utf8"))
            count = sum(len(v) for v in data.values() if isinstance(v, list))
            run("dialogue_rules", pack, str(count))
        run("pack_switch", "macos/pack", "macos/Extras", source, mock)
        run("host", "macos/pack", "macos/Extras", *archives)
        # Replace only the disposable mock pack's dialogue after its normal tests.
        invalid = {"_delivery": {"version": 1, "specialPercent": 10},
                   "lines": [{"event": "head", "text": "valid"},
                             {"event": "head", "text": "bad|field", "special": True},
                             {"event": "bad|event", "text": "invalid"},
                             {"event": "bad\tkey", "text": "invalid"},
                             {"event": "head", "text": "bad\u2028split", "special": True},
                             {"event": "head", "text": "bad\u0085split"}]}
        (mock / "dialogue.json").write_text(json.dumps(invalid), encoding="utf8")
        run("dialogue_rules", "format", mock)
        if sys.platform == "win32":
            run("bubbles_win")


if __name__ == "__main__":
    main(Path(sys.argv[1]))
