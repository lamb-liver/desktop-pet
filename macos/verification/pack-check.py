"""Exercise the release binary on copied packs only."""
from pathlib import Path
import json, os, subprocess, tempfile, shutil, zlib
root = Path(__file__).resolve().parents[1]
app = root.parent / '桌寵.app/Contents'
exe = app/'MacOS/DesktopPet'
def run(folder, valid=True, specs=29, reason=None):
    r = subprocess.run([str(exe),'--self-test','--pack',str(folder)],text=True,capture_output=True,timeout=30)
    assert 'PASS isolated self-test preferences and support root' in r.stdout, 'self-test must use isolated state'
    if valid:
        assert r.returncode == 0 and f'specs={specs},' in r.stdout and '完整播放' in r.stdout, r.returncode
    else:
        assert r.returncode == 1 and 'ERROR:' in r.stderr, r.returncode
        assert str(folder) not in r.stderr + r.stdout, 'private pack path in diagnostics'
        if reason:
            assert reason in r.stderr, reason
run(app/'Resources/pack')
print('PASS standalone bundled resources and full stretch')
import hashlib
base_meta=json.loads((root/'pack'/'manifest.json').read_text())
extras_meta=json.loads((root/'Extras'/'manifest.json').read_text())
base_ids={clip['id']:clip for clip in base_meta['clips']}
extras_ids={clip['id']:clip for clip in extras_meta['clips']}
assert len(base_ids)==len(base_meta['clips']) and len(extras_ids)==len(extras_meta['clips'])
assert not set(base_ids)&set(extras_ids), 'a shipped clip must have one effective source'
known={"start":"1f4fa86d52cdd09a3df319809335d4cd79df4680ae0bf6df070a3094a7114def","stop":"7d67e11b7b9b8bfa8b8c734a990fa8e77e991674bb7ef134b6ca4ac6458e2f88","stretch":"b8f2270ff3c8e9e48c73c8ff6d88933d8e3e4774a1ccd2c4a24cbba8b0e75b67","greeting":"b5929c459a63456730d3bd01b65c11879bb060d82b403b681c2de3d9b59738e2"}
for cid,expected in known.items():
    clip=base_ids[cid]; h=hashlib.sha256()
    for rel in clip['frameFiles']+[clip['maskFile']]: h.update((root/'pack'/rel).read_bytes())
    assert h.hexdigest()==expected, f'{cid}: approved effective bytes changed'
for cid, frames, seated, angle in [('tilt', 36, False, 0), ('seattilt', 36, True, 35), ('twirl', 48, False, 0),
                                  ('stretch', 69, False, 0), ('greeting', 60, False, 0),
                                  ('flight', 18, True, 35), ('wriggle', 24, False, 0),
                                  ('wind', 240, False, 0), ('boot', 30, False, 0), ('leftboot', 30, False, 0)]:
    clip = base_ids.get(cid) or extras_ids[cid]
    source = root / ('pack' if cid in base_ids else 'Extras')
    assert clip['frames'] == frames and clip['fps'] == 15
    assert clip['seated'] is seated and clip['angle'] == angle
    assert (source/clip['maskFile']).is_file()
    for rel in clip['frameFiles']:
        assert (source/rel).is_file(), rel
print('PASS unique effective clip sources and approved canonical bytes')
with tempfile.TemporaryDirectory() as d:
    f = Path(d)/'copy'
    shutil.copytree(root/'pack', f)
    for name in ['frames/idle/003.png', 'masks/stretch.deflate','manifest.json']:
        path = f/name
        before = path.read_bytes()
        path.write_bytes(before[:31])
        run(f,False)
        path.write_bytes(before)
    manifest = f/'manifest.json'
    saved = manifest.read_bytes()
    # An external copy without its own Extras never borrows the bundled overlays.
    manifest.write_bytes(saved.ljust(2_000_000))
    run(f,specs=12)
    manifest.write_bytes(saved.ljust(2_000_001))
    run(f,False,reason='manifest.json 超過')
    meta = json.loads(saved)
    meta['clips'] *= 6
    manifest.write_text(json.dumps(meta))
    run(f,False,reason='64 段')
    manifest.write_bytes(saved)
    for name, limit, category in [('frames/idle/003.png', 8_000_000, 'PNG 影格'),
                                  ('masks/idle.deflate', 20_000_000, '壓縮遮罩')]:
        path = f/name
        before = path.read_bytes()
        with path.open('wb') as stream:
            stream.truncate(limit + 1)
        run(f,False,reason=category+' 超過')
        path.write_bytes(before)
    frame = f/'frames/idle/003.png'
    before = frame.read_bytes()
    frame.write_bytes(before[:16] + (144).to_bytes(4,'big') + before[20:])
    run(f,False,reason='PNG 損壞或尺寸不符')
    frame.write_bytes(before)
    if os.geteuid() != 0:
        mode = frame.stat().st_mode
        try:
            frame.chmod(0)
            run(f,False,reason='PNG 影格 缺少或無法讀取')
        finally:
            frame.chmod(mode)
        print('PASS unreadable frame')
    print('PASS exact manifest limit, clip count, file limits, PNG dimensions and private diagnostics')
    mask = f/'masks/idle.deflate'
    outside = f.parent/'outside.deflate'
    mask.rename(outside)
    mask.symlink_to(outside)
    run(f,False)
    mask.unlink()
    outside.rename(mask)
    moved = f.rename(f.parent/'moved')
    run(f,False)
    run(moved,specs=12)
    print('PASS oversized manifest, external symlink and relocated pack')
    print('PASS rejected truncated PNG, mask and manifest, restored pack valid')
m = zlib.decompress((app/'Resources/pack/masks/stretch.deflate').read_bytes(),-15)
assert len(m)==69*156*144
for i in range(69):
    frame=m[i*156*144:(i+1)*156*144]
    assert max(frame[:144]+frame[-144:]+frame[::144]+frame[143::144])<=24
    assert max(frame[150*144:151*144])>24 and max(frame[151*144:])<=24
print('PASS 69 masks, four clear edges and stable foot row 150')
