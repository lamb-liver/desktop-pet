"""Apply C's observed sole tracks to H's controller output, including window rounding."""
import csv
from itertools import groupby, product
import json
import math
from pathlib import Path
import sys

from metrics import projected, summary


def aggregate(data, profiles):
    def route(r):
        return r["pack"], int(r["width"]), r["initial"], int(r["battery"]), int(r["hz"])
    for key,group in groupby(data,route):
        pack,width,direction,battery,hz=key
        profile=profiles[pack]
        rows=list(group)
        if rows[-1]["phase"]!="end" or [int(r["tick"]) for r in rows]!=list(range(len(rows))):
            raise ValueError(("incomplete route",key))
        start=next(float(r["t"]) for r in rows if r["action"]=="request")
        returned=next(float(r["t"]) for r in rows if r["leg"]=="1")
        costs=sorted(float(r["tick_us"]) for r in rows[1:])
        out=dict(pack=pack,width=width,initial=direction,battery=battery,hz=hz,
                 reversal_ms=1000*(returned-start),duration_s=float(rows[-1]["t"]),
                 updates=len(costs),redraw_requests=sum(int(r["redraws"]) for r in rows),
                 p95_tick_us=costs[math.ceil(.95*len(costs))-1],max_tick_us=max(costs))
        for phase in ["start","walk","stop"]:
            segments=[]
            for (leg,state),block in groupby(rows,lambda r:(r["leg"],r["phase"])):
                if state!=phase: continue
                raw=[]
                for r in block:
                    if int(r["flip"]): raise ValueError("need native right clips")
                    clip=r["clip"]
                    i=int(r["frame"])
                    point=profile["clips"][clip][i]
                    raw.append(dict(x=int(r["x_px"]),clip=clip,frame=i,stance=point["stance"],
                                    t=float(r["t"]),tick=int(r["tick"])))
                path=list(projected(profile,width,raw))
                segments.append(summary(path,path[-1]["t"]+1/hz))
            if len(segments)!=2:
                raise ValueError(("missing leg",key,phase))
            for metric in ["drift_pt","check_pt","head_jump_pt","window_jump_pt","max_hold_ms"]:
                out[phase+"_"+metric]=max(s[metric] for s in segments)
        yield {k:round(v,6) if isinstance(v,float) else v for k,v in out.items()}


def main(raw,dest):
    profiles=json.loads((dest/"measurements.json").read_text(encoding="utf-8"))
    metrics=[]
    turns=[]
    for name in ("builtin","external"):
        with (raw/(name+".csv")).open(encoding="utf-8-sig") as f:
            metrics.extend(aggregate(csv.DictReader(f),profiles))
        with (raw/(name+"-turns.csv")).open(encoding="utf-8-sig") as f:
            turns.extend(csv.DictReader(f))
    phases=set(product(profiles,(144,216),"LR",range(18)))
    observed={(r["pack"],int(r["width"]),r["initial"],int(r["request_frame"])) for r in turns}
    if observed!=phases or len(turns)!=len(phases): raise ValueError("incomplete reversal sweep")
    for r in turns:
        if not (0<=float(r["brake_ms"])<=float(r["rest_ms"])<=float(r["reverse_ms"])
                and float(r["overshoot_pt"])>=0 and abs(float(r["goal_error_pt"]))<1e-5):
            raise ValueError(("reversal failed",r))
    with (dest/"turns.csv").open("w",newline="",encoding="utf-8") as f:
        writer=csv.DictWriter(f,fieldnames=turns[0].keys())
        writer.writeheader()
        writer.writerows(turns)
    expected=set(product(profiles,(108,144,180,216),"LR",[(0,30),(1,30),(1,8)]))
    actual={(m["pack"],m["width"],m["initial"],(m["battery"],m["hz"])) for m in metrics}
    if actual!=expected or len(metrics)!=len(expected):
        raise ValueError("native matrix incomplete")
    with (dest/"native-summary.csv").open("w",newline="",encoding="utf-8") as f:
        writer=csv.DictWriter(f,fieldnames=metrics[0].keys())
        writer.writeheader()
        writer.writerows(metrics)
    print(len(metrics),"native routes OK")


if __name__=="__main__":
    main(Path(sys.argv[1]),Path(sys.argv[2]))
