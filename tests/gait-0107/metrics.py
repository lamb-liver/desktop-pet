"""Screen-space measurements. All deltas are points, not source pixels."""
from itertools import groupby, pairwise
from math import isfinite

PHASES = ("start", "walk", "stop", "turn")


def projected(profile, width, samples):
    scale = width / profile["width"]
    for row in samples:
        clip = profile["clips"][row["clip"]]
        i = row["frame"]
        if not 0 <= i < len(clip) or not isfinite(row["x"]):
            raise ValueError("invalid presentation sample")
        point = clip[i]
        def screen(key):
            return None if point[key] is None else row["x"] + scale * point[key]
        yield dict(row, sole_x=screen("foot"), check_x=screen("check"),
                   head_x=screen("head"), bottom_y=scale * point["bottom"])


def span(values):
    return max(values) - min(values)


def summary(rows, end_time):
    """Exclude transitions from contact spans; include them in jump and distance."""
    if not rows or end_time <= rows[0]["t"]:
        raise ValueError("no measurable phase")
    spans, checks, vertical = [], [], []
    for (_, stance), group in groupby(rows, lambda r: (r["clip"], r["stance"])):
        block = list(group)
        if stance is None or len({r["frame"] for r in block}) < 2:
            continue
        for key, out in [("sole_x", spans), ("check_x", checks), ("bottom_y", vertical)]:
            vals = [r[key] for r in block if r[key] is not None]
            if len(vals) > 1:
                out.append(span(vals))
    changes = [rows[0]["t"]]
    for a, b in pairwise(rows):
        if b["t"] <= a["t"]:
            raise ValueError("nonmonotonic display time")
        if (a["clip"], a["frame"]) != (b["clip"], b["frame"]):
            changes.append(b["t"])
    changes.append(end_time)
    moves = [abs(b["x"] - a["x"]) for a,b in pairwise(rows)]
    heads = [abs(b["head_x"] - a["head_x"]) for a,b in pairwise(rows)]
    elapsed = end_time - rows[0]["t"]
    return dict(contacts=len(spans), drift_pt=max(spans,default=None),
                check_pt=max(checks,default=None), vertical_pt=max(vertical,default=None),
                head_jump_pt=max(heads,default=0), window_jump_pt=max(moves,default=0),
                max_hold_ms=1000*max(b-a for a,b in pairwise(changes)),
                travel_pt=sum(moves), net_pt=rows[-1]["x"]-rows[0]["x"],
                duration_s=elapsed, poses=len(changes)-1,
                updates=len({r["tick"] for r in rows}))


def analyze(rows, hz):
    blocks = [(phase,list(g)) for phase,g in groupby(rows,lambda r:r["phase"])]
    if tuple(k for k,_ in blocks) != PHASES:
        raise ValueError("missing or repeated phase")
    out = {}
    for i,(phase,block) in enumerate(blocks):
        nxt = blocks[i+1][1][0] if i+1<len(blocks) else None
        end = nxt["t"] if nxt else block[-1]["t"]+1/hz
        metrics = summary(block,end)
        if nxt:
            # Assign the boundary displacement once, to the preceding phase.
            dx = nxt["x"] - block[-1]["x"]
            metrics["travel_pt"] += abs(dx)
            metrics["net_pt"] += dx
            metrics["window_jump_pt"] = max(metrics["window_jump_pt"],abs(dx))
            metrics["head_jump_pt"] = max(metrics["head_jump_pt"],abs(nxt["head_x"]-block[-1]["head_x"]))
        metrics["net_speed"] = abs(metrics["net_pt"])/metrics["duration_s"]
        out[phase] = metrics
    return out
