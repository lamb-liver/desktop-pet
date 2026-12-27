"""Read-only, native-pixel observations of the two reference gait packs."""
import json
from pathlib import Path

from PIL import Image

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]


def read_json(path):
    return json.loads(path.read_text(encoding="utf-8"))


def shoe(mask, row, edge_index, right, landing):
    """Track the supporting shoe in travel order, return left-origin X."""
    if not 0 <= row < mask.height or edge_index not in (2, 3):
        raise ValueError("bad sole calibration")
    pixels = mask.crop((0, row, mask.width, row + 1)).tobytes()
    if right:
        pixels = pixels[::-1]
    if pixels[0] or pixels[-1]:
        raise ValueError("clipped sole")
    edges = [i for i in range(1, len(pixels)) if pixels[i] != pixels[i-1]]
    # At double contact on the last sample the trailing shoe is still planted.
    offset = 4 if landing and len(edges) == 8 else 0
    if len(edges) not in (4, 6, 8):
        raise ValueError(f"ambiguous shoe at row {row}: {edges}")
    x = (edges[offset] + edges[offset + edge_index]) / 2
    return mask.width - x if right else x


def observe(path, profile, right, stance, landing):
    with Image.open(path) as image:
        if image.size != (profile["width"], profile["height"]) or "A" not in image.getbands():
            raise ValueError("unexpected frame dimensions or alpha channel")
        mask = image.getchannel("A").point([0]*128 + [1]*128)
    bounds = mask.getbbox()
    if not bounds:
        raise ValueError("empty silhouette")
    x0, top, x1, bottom = bounds
    # Approximate head motion with the horizontal centroid of the top fifth.
    band = mask.crop((x0, top, x1, top + max(1, (bottom-top)//5)))
    pixels = band.tobytes()
    columns = [sum(pixels[x::band.width]) for x in range(band.width)]
    head = x0 + .5 + sum(x*n for x, n in enumerate(columns))/sum(columns)
    foot = check = None
    if stance is not None:
        foot, check = (shoe(mask, row, profile["edgeIndex"], right, landing)
                       for row in profile["rows"])
    return dict(foot=foot, check=check, bottom=bottom, head=head, stance=stance)


def measure(name, profile):
    sources = [ROOT / d for d in profile["sources"]]
    if read_json(sources[0] / "character.json")["id"] != name:
        raise ValueError(f"{name}: wrong pack")
    clips = {}
    for root in sources:
        manifest = read_json(root / "manifest.json")
        for clip in manifest["clips"]:
            if profile["builtin"] or clip["id"] not in clips:
                clips[clip["id"]] = (root, clip)
    result = {k: profile[k] for k in ("width", "height", "fps", "speed", "win", "builtin")}
    result["clips"] = {}
    for right in (False, True):
        for phase, count in (("start", 24), ("walk", 18), ("stop", 18)):
            key = ("right" if right else "") + phase
            root, clip = clips[key]
            if (clip["frames"] != count or len(clip["frameFiles"]) != count or
                    any(clip[k] != profile[k] for k in ("width", "height", "fps"))):
                raise ValueError(f"{name}/{key}: incompatible clip")
            contacts = [(None, False)] * count
            for number, (start, end) in enumerate(profile["stances"][phase]):
                if not 0 <= start < end <= count or any(n is not None for n, _ in contacts[start:end]):
                    raise ValueError(f"{name}/{key}: invalid support interval")
                for i in range(start, end):
                    contacts[i] = (number, phase != "stop" and i == end-1)
            frames = result["clips"][key] = []
            for i, file in enumerate(clip["frameFiles"]):
                path = (root / file).resolve()
                if not path.is_relative_to(root.resolve()):
                    raise ValueError(f"{name}/{key}: frame outside pack")
                try:
                    frames.append(observe(path, profile, right, *contacts[i]))
                except ValueError as error:
                    raise ValueError(f"{name}/{key}/{i}: {error}") from error
    return result


def measure_all():
    return {name: measure(name, profile)
            for name, profile in read_json(HERE / "profiles.json").items()}


if __name__ == "__main__":
    print(json.dumps(measure_all(), allow_nan=False))
