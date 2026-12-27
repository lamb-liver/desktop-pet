"""Compare two builds of the same native driver. Run after matrix.py."""
import csv
from itertools import groupby, product
import json
from pathlib import Path
import sys

from metrics import projected, summary


def read(path):
    with path.open(encoding="utf-8-sig", newline="") as f:
        return list(csv.DictReader(f))


def straight(rows, profiles):
    def key(r):
        return r["pack"], int(r["width"]), r["initial"], int(r["locked"]), r["pattern"]

    for route, group in groupby(rows, key):
        pack, width, *_ = route
        profile = profiles[pack]
        data = list(group)
        if [phase for phase, _ in groupby(r["phase"] for r in data)] != ["start", "walk", "stop", "end"]:
            raise ValueError(route)
        raw = []
        for tick, r in enumerate(data):
            if int(r["tick"]) != tick:
                raise ValueError(route)
            if r["phase"] == "walk":
                clip, frame = r["clip"], int(r["frame"])
                raw.append(dict(x=int(r["x_px"]), clip=clip, frame=frame,
                                stance=profile["clips"][clip][frame]["stance"],
                                t=float(r["t"]), tick=tick))
        stop = next(r for r in data if r["phase"] == "stop")
        stats = summary(list(projected(profile, width, raw)), float(stop["t"]))
        stats.update(stop_frame=int(stop["frame"]), end_s=float(data[-1]["t"]),
                     final_jump=abs(int(data[-1]["x_px"]) - int(data[-2]["x_px"])))
        yield route, stats


def main(src, dest):
    profiles = json.loads((dest / "measurements.json").read_text(encoding="utf-8"))
    expected = set(product(profiles, (144, 216), "LR", (0, 1), ("ideal", "mixed", "missed", "narrow")))
    output = []
    for name in ("builtin", "external"):
        for suffix in (".csv", "-turns.csv", "-straight.csv"):
            old, new = [read(src / (prefix + name + suffix)) for prefix in ("old-", "")]
            if suffix != "-straight.csv":
                for row in old + new:
                    row.pop("tick_us", None)
                if not new or new != old:
                    raise ValueError(f"fixed-clock change: {name}{suffix}")
                print(name, suffix, len(new), "identical")
                continue
            before, after = [list(straight(group, profiles)) for group in (old, new)]
            for (key, a), (other, b) in zip(before, after, strict=True):
                if key != other:
                    raise ValueError((key, other))
                expected.remove(key)
                row = dict(zip(("pack", "width", "initial", "locked", "pattern"), key))
                for metric in ("max_hold_ms", "check_pt", "head_jump_pt", "window_jump_pt",
                               "poses", "stop_frame", "end_s", "final_jump"):
                    row["old_" + metric] = round(a[metric], 6)
                    row["new_" + metric] = round(b[metric], 6)
                output.append(row)
    if expected:
        raise ValueError(expected)
    with (dest / "paired.csv").open("w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=output[0])
        writer.writeheader()
        writer.writerows(output)
    print(len(output), "paired routes")


if __name__ == "__main__":
    main(*map(Path, sys.argv[1:]))
