"""Exercise the release binary on copied packs only."""
import hashlib
import json
import os
import shutil
import subprocess
import tempfile
import zlib
from contextlib import contextmanager
from pathlib import Path

root = Path(__file__).resolve().parents[1]
app = root.parent / '桌寵.app/Contents'
exe = app / 'MacOS/DesktopPet'
ALPHA_THRESHOLD = 24
FOOT_ROW = 150


def run(folder, valid=True, specs=29, reason=None):
    result = subprocess.run([str(exe), '--self-test', '--pack', str(folder)],
                            encoding='utf-8', capture_output=True, timeout=30)
    output = f'rc={result.returncode}\nstdout={result.stdout}\nstderr={result.stderr}'
    message = output.replace(str(folder), '<pack>')
    assert 'PASS isolated self-test preferences and support root' in result.stdout, message
    if valid:
        assert result.returncode == 0 and f'specs={specs},' in result.stdout and '完整播放' in result.stdout, message
    else:
        assert result.returncode == 1 and 'ERROR:' in result.stderr, message
        assert str(folder) not in output, 'private pack path in diagnostics\n' + message
        if reason:
            assert reason in result.stderr, f'expected {reason!r}\n{message}'


@contextmanager
def restored(path: Path):
    before = path.read_bytes()
    try:
        yield before
    finally:
        path.write_bytes(before)


def clips(folder):
    entries = json.loads((folder / 'manifest.json').read_text(encoding='utf-8'))['clips']
    by_id = {clip['id']: clip for clip in entries}
    assert len(by_id) == len(entries), f'duplicate clip in {folder.name}'
    return by_id


def test_bundled_and_canonical_assets():
    run(app / 'Resources/pack')
    print('PASS standalone bundled resources and full stretch')
    base_ids = clips(root / 'pack')
    extras_ids = clips(root / 'Extras')
    assert base_ids.keys().isdisjoint(extras_ids), 'a shipped clip must have one effective source'
    known = {
        "start": "1f4fa86d52cdd09a3df319809335d4cd79df4680ae0bf6df070a3094a7114def",
        "stop": "7d67e11b7b9b8bfa8b8c734a990fa8e77e991674bb7ef134b6ca4ac6458e2f88",
        "stretch": "b8f2270ff3c8e9e48c73c8ff6d88933d8e3e4774a1ccd2c4a24cbba8b0e75b67",
        "greeting": "b5929c459a63456730d3bd01b65c11879bb060d82b403b681c2de3d9b59738e2"
    }
    for cid, expected in known.items():
        clip = base_ids[cid]
        sha = hashlib.sha256()
        for rel in clip['frameFiles'] + [clip['maskFile']]:
            sha.update((root / 'pack' / rel).read_bytes())
        assert sha.hexdigest() == expected, f'{cid}: approved effective bytes changed'
    for cid, frames, seated, angle in [('tilt', 36, False, 0), ('seattilt', 36, True, 35), ('twirl', 48, False, 0),
                                      ('stretch', 69, False, 0), ('greeting', 60, False, 0),
                                      ('flight', 18, True, 35), ('wriggle', 24, False, 0),
                                      ('wind', 240, False, 0), ('boot', 30, False, 0), ('leftboot', 30, False, 0)]:
        clip = base_ids.get(cid) or extras_ids[cid]
        source = root / ('pack' if cid in base_ids else 'Extras')
        assert clip['frames'] == frames and clip['fps'] == 15, cid
        assert clip['seated'] is seated and clip['angle'] == angle, cid
        assert (source / clip['maskFile']).is_file()
        for rel in clip['frameFiles']:
            assert (source / rel).is_file(), rel
    print('PASS unique effective clip sources and approved canonical bytes')


def test_corruption_and_limits(copy_dir):
    frame = copy_dir / 'frames/idle/003.png'
    manifest = copy_dir / 'manifest.json'
    for path in (frame, copy_dir / 'masks/stretch.deflate', manifest):
        with restored(path) as before:
            path.write_bytes(before[:31])
            run(copy_dir, False)

    with restored(manifest) as saved:
        # An external copy without its own Extras never borrows bundled overlays.
        manifest.write_bytes(saved.ljust(2_000_000))
        run(copy_dir, specs=12)
        manifest.write_bytes(saved.ljust(2_000_001))
        run(copy_dir, False, reason='manifest.json 超過')
        meta = json.loads(saved)
        meta['clips'] *= 6
        manifest.write_text(json.dumps(meta), encoding='utf-8')
        run(copy_dir, False, reason='64 段')

    for path, limit, category in [(frame, 8_000_000, 'PNG 影格'),
                                  (copy_dir / 'masks/idle.deflate', 20_000_000, '壓縮遮罩')]:
        with restored(path):
            with path.open('wb') as stream:
                stream.truncate(limit + 1)
            run(copy_dir, False, reason=category + ' 超過')
    with restored(frame) as before:
        frame.write_bytes(before[:16] + (144).to_bytes(4, 'big') + before[20:])
        run(copy_dir, False, reason='PNG 損壞或尺寸不符')
    if os.geteuid() != 0:
        mode = frame.stat().st_mode
        try:
            frame.chmod(0)
            run(copy_dir, False, reason='PNG 影格 缺少或無法讀取')
        finally:
            frame.chmod(mode)
        print('PASS unreadable frame')
    run(copy_dir, specs=12)
    print('PASS truncation, manifest and file limits, clip count, PNG dimensions and private diagnostics')


def test_symlink_and_relocation(copy_dir):
    mask = copy_dir / 'masks/idle.deflate'
    outside = mask.rename(copy_dir.parent / 'outside.deflate')
    try:
        mask.symlink_to(outside)
        run(copy_dir, False)
    finally:
        if mask.is_symlink():
            mask.unlink()
        outside.rename(mask)
    moved = copy_dir.rename(copy_dir.parent / 'moved')
    try:
        run(copy_dir, False)
        run(moved, specs=12)
    finally:
        moved.rename(copy_dir)
    print('PASS external symlink and relocated pack')


def test_stretch_mask_geometry():
    stretch = clips(root / 'pack')['stretch']
    width, height, count = stretch['maskWidth'], stretch['maskHeight'], stretch['frames']
    raw = (app / 'Resources/pack' / stretch['maskFile']).read_bytes()
    masks = zlib.decompress(raw, -zlib.MAX_WBITS)
    size = width * height
    assert len(masks) == count * size and FOOT_ROW < height - 1
    for index in range(count):
        frame = masks[index * size:(index + 1) * size]
        edges = frame[:width] + frame[-width:] + frame[::width] + frame[width - 1::width]
        assert max(edges) <= ALPHA_THRESHOLD, f'stretch {index}: occupied edge'
        end = (FOOT_ROW + 1) * width
        assert max(frame[FOOT_ROW * width:end]) > ALPHA_THRESHOLD, f'stretch {index}: missing foot'
        assert max(frame[end:]) <= ALPHA_THRESHOLD, f'stretch {index}: pixels below foot'
    print(f'PASS {count} masks, four clear edges and stable foot row {FOOT_ROW}')


def main():
    test_bundled_and_canonical_assets()
    with tempfile.TemporaryDirectory() as tmp:
        copy_dir = shutil.copytree(root / 'pack', Path(tmp) / 'copy')
        test_corruption_and_limits(copy_dir)
        test_symlink_and_relocation(copy_dir)
    test_stretch_mask_geometry()


if __name__ == '__main__':
    main()
