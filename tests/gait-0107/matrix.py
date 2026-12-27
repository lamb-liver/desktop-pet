"""Portable dual-pack gait matrix. Results never enter the runtime pack roots."""
import argparse
import csv
import gzip
import json
import time
from contextlib import ExitStack
from itertools import product
from pathlib import Path

from measure import measure_all
from metrics import PHASES, analyze, projected
from replay import MODES, JITTER, simulate

WIDTHS = (108,144,180,216)
RATES = (60,120,144)
CLOCKS = {"ideal":None,"jitter":JITTER}


def rounded(obj):
    return {k:round(v,6) if isinstance(v,float) else v for k,v in obj.items()}


def run(dest, trace=False):
    started = time.perf_counter()
    profiles=measure_all()
    if set(profiles) != {"dereqina","phoenix-fantasy"}:
        raise ValueError("both reference packs required")
    dest.mkdir(parents=True,exist_ok=True)
    (dest/"measurements.json").write_text(json.dumps(profiles,ensure_ascii=False,indent=2,allow_nan=False),encoding="utf-8")
    summary_rows=[]
    samples=cases=0
    with ExitStack() as stack:
        if trace:
            stream=stack.enter_context(gzip.open(dest/"ticks.csv.gz","wt",encoding="utf-8",newline="",compresslevel=3))
            writer=None
        for name,width,left,hz,power,clock in product(profiles,WIDTHS,(True,False),RATES,(False,True),CLOCKS):
            profile=profiles[name]
            ref=None
            for mode in MODES:
                config=dict(pack=name,width=width,direction="L" if left else "R",hz=hz,
                            power="low" if power else "normal",clock=clock,mode=mode)
                sim=simulate(profile,width,left,hz,power,mode,jitter=CLOCKS[clock])
                rows=list(projected(profile,width,sim))
                result=analyze(rows,hz)
                if not all(result[p]["contacts"] for p in PHASES):
                    raise ValueError(("missing contact measurements",config))
                if (result["walk"]["net_pt"]<0)!=left or (result["turn"]["net_pt"]<0)==left:
                    raise ValueError(("unexpected direction",config))
                distance=sum(r["travel_pt"] for r in result.values())
                if mode!="win_locked":
                    if ref is None: ref=(rows[0]["x"],rows[-1]["x"],rows[-1]["t"],distance)
                    if any(abs(v-r)>1e-5 for v,r in zip((rows[0]["x"],rows[-1]["x"],rows[-1]["t"]),ref)):
                        raise ValueError(("path or duration changed",config))
                for phase,stats in result.items():
                    summary_rows.append(rounded(dict(**config,phase=phase,**stats,path_pt=distance,
                        travel_delta_pt=None if mode=="win_locked" else distance-ref[3])))
                cases+=1
                samples+=len(rows)
                if trace:
                    previous=None
                    for r in rows:
                        if previous==r["tick"]: continue
                        previous=r["tick"]
                        line=rounded({**config,**r})
                        if writer is None:
                            writer=csv.DictWriter(stream,fieldnames=line.keys())
                            writer.writeheader()
                        writer.writerow(line)
    expected=len(profiles)*len(WIDTHS)*2*len(RATES)*2*len(CLOCKS)*len(MODES)
    if cases!=expected or len(summary_rows)!=4*expected:
        raise ValueError("incomplete matrix")
    with (dest/"matrix.csv").open("w",encoding="utf-8",newline="") as out:
        w=csv.DictWriter(out,fieldnames=summary_rows[0].keys())
        w.writeheader()
        w.writerows(summary_rows)
    print(f"{cases} trajectories, {len(summary_rows)} phase rows, {samples} refresh samples, {time.perf_counter()-started:.2f}s offline")


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("dest",type=Path)
    p.add_argument("--trace",action="store_true",help="also save first presentation of each tick")
    args=p.parse_args()
    run(args.dest,args.trace)
