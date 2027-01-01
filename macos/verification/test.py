"""Build the actual Swift sources with an isolated AppKit test entry point."""
from pathlib import Path
import difflib, json, shutil, subprocess, sys, tempfile, zipfile

v = Path(__file__).resolve().parent
root = v.parent
pack = Path(sys.argv[1]).expanduser().resolve()
real = '--real' in sys.argv
def read(name):
    return (v / (name + '.swift')).read_text() + '\n'

begin = read('begin')
sources = sorted(str(x) for x in (root / 'src').glob('*.swift') if x.name != 'main.swift')
head = 'import AppKit\nimport QuartzCore\n'
setup = """PetRuntime.defaults = prefs
CharacterPackCatalog.supportRootOverride = URL(fileURLWithPath: FileManager.default.currentDirectoryPath).appendingPathComponent("dereqina-support")
CharacterPackCatalog.packsRootOverride = CharacterPackCatalog.supportRoot.appendingPathComponent("packs")
PetRuntime.resources = URL(fileURLWithPath:CommandLine.arguments[2])
PetRuntime.cursor = { mockCursor }
PetRuntime.buttons = { 0 }
print("Host reduce motion:", PetRuntime.systemReduceMotion())
PetRuntime.systemReduceMotion = { false }
"""
if not real and '--recovery' not in sys.argv:
    setup += 'PetRuntime.windows = { _ in mockWindows }\n'
suite = read('helpers') + (read('AppKitSmokeHelpers') + read('real') if real else read('regression') + read('routing') + read('cases') + read('extra') + read('timing') + read('interaction') + read('TestPackBuilder') + read('character_pack'))
case_args = []
if '--case' in sys.argv:
    case_args = sys.argv[sys.argv.index('--case') + 1:]
    if len(case_args) != 1:
        sys.exit('usage: --case landing|pass|stroke|sill|walk|timer')
    suite = read('helpers') + read('cases')
elif '--recovery' in sys.argv:
    suite = read('helpers') + read('recovery')
elif '--startup' in sys.argv:
    suite = read('helpers') + read('startup')
elif '--desktop' in sys.argv:
    suite = read('helpers') + read('desktop')
elif '--replay' in sys.argv:
    suite = read('helpers') + read('replay')
elif '--dialog' in sys.argv:
    suite = read('helpers') + read('AppKitSmokeHelpers') + read('dialog')
elif '--body-scale' in sys.argv:
    suite = read('helpers') + read('body_scale')
main = head + '''
let app = NSApplication.shared
app.setActivationPolicy(.accessory)
''' + begin + setup + 'let companion = Companion3D()\n' + read('panels') + suite
with tempfile.TemporaryDirectory() as d:
    f = Path(d)/'main.swift'
    f.write_text(main)
    exe = Path(d)/'runner'
    shared = root.parent/'shared'
    obj = Path(d)/'pack_import.o'
    subprocess.run(['clang++','-target','arm64-apple-macos13.0','-std=c++17','-O2','-DPET_USE_ZLIB','-c',str(shared/'pack_import.cpp'),'-o',str(obj)],check=True)
    subprocess.run(['swiftc','-import-objc-header',str(shared/'pack_import.h'),str(obj),'-lc++','-lz','-Onone','-target','arm64-apple-macos13.0',*sources,str(f),'-o',str(exe)],check=True)
    if "func characterPackChecks()" in suite or "--dialog" in sys.argv:
        pack_dir = root.parent/'packs/phoenix-fantasy'
        with zipfile.ZipFile(Path(d)/'valid.zip', 'w', zipfile.ZIP_DEFLATED, compresslevel=1) as z:
            for file in pack_dir.rglob('*'):
                if file.is_file() and not file.name.startswith('.'):
                    z.write(file, file.relative_to(pack_dir.parent))
            z.write(root.parent/'.github/releases/phoenix-fantasy.txt', 'README.txt')
        for case, name in [('escape','../escape.txt'), ('link','pack/link.png'),
                           ('case','pack/MANIFEST.json'), ('wrong','README.txt'),
                           ('corrupt','pack/invalid.png'), ('limit','pack/large.png')]:
            path = Path(d)/(case+'.zip')
            with zipfile.ZipFile(path,'w') as z:
                z.writestr('pack/manifest.json','{}')
                z.writestr('pack/character.json','{}')
                entry = zipfile.ZipInfo(name)
                if case == 'link':
                    entry.external_attr = 0o120777 << 16
                z.writestr(entry, '適用於桌寵 v0.0.1 程式' if case == 'wrong' else 'fixture')
            if case == 'corrupt':
                path.write_bytes(path.read_bytes().replace(b'fixture', b'invalid'))
            if case == 'limit':
                import struct
                blob = bytearray(path.read_bytes())
                for offset in [blob.rfind(b'PK\x03\x04')+22, blob.rfind(b'PK\x01\x02')+24]:
                    struct.pack_into('<I',blob,offset,33*1024*1024)
                    struct.pack_into('<I',blob,offset-4,33*1024*1024)
                path.write_bytes(blob)
    replay = '--replay' in sys.argv
    resources = root
    if replay:
        # Keep the historic replay a true uncalibrated legacy-pack regression.
        # Calibrated geometry has its own actual-panel/body-scale test; no old
        # positional expectations are silently rewritten for the new sizes.
        resources = Path(d)/'legacy-replay-resources'
        resources.mkdir()
        legacy = resources/'pack'
        shutil.copytree(pack, legacy)
        shutil.copytree(root/'Extras', resources/'Extras')
        character = legacy/'character.json'
        if character.exists():
            metadata = json.loads(character.read_text())
            metadata.pop('bodyScale', None)
            metadata.pop('gaitContact', None)
            character.write_text(json.dumps(metadata, ensure_ascii=False))
        pack = legacy
    result = subprocess.run([str(exe),str(pack),str(resources),*case_args], cwd=d, timeout=120,
                            stdout=subprocess.PIPE if replay else None, text=True)
    if result.returncode and result.stdout:
        print(result.stdout)
    result.check_returncode()
    if replay:
        expected = (v / 'replay.expected').read_text().splitlines(keepends=True)
        actual = [line for line in result.stdout.splitlines(keepends=True) if line.startswith('TRACE ')]
        if not actual or actual != expected:
            print(result.stdout)
            sys.exit("FAIL replay\n" + ''.join(difflib.unified_diff(expected, actual, 'Build 40', 'current')))
        print(f'PASS replay ({len(actual)} checkpoints)')
