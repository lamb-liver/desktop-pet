"""Paired time stress tests. No changes to the display or OS timers."""
import csv
from itertools import product
from pathlib import Path
from random import Random
import sys

from measure import measure_all
from replay import simulate
from metrics import analyze, projected


CASES=("early","narrow","mixed","late","missed")


def scenario(name,rate,seed):
    rng=Random(seed)
    # Same offsets for both candidates and every width, pack and display rate.
    delta={"early":(-.0029,0),"narrow":(-.0029,.0029),"mixed":(-.006,.006),"late":(0,.012),"missed":(0,0)}
    values=[rng.uniform(*delta[name]) for _ in range(300)]
    if name=="missed":
        # Skip two nominal deadlines during cruise, keeping the original time grid.
        first=round(2.4*rate)+seed
        return lambda i: 2/rate if i>=first else 0.
    return values


def compare(profiles):
    for pack,width,left,hz,power,name,seed in product(profiles,(144,216),(True,False),
            (60,120,144),(False,True),CASES,range(5)):
        p=profiles[pack]
        jitter=scenario(name,8 if power else 30,seed)
        def play(mode):
            samples=simulate(p,width,left,hz,power,mode,jitter=jitter)
            return analyze(list(projected(p,width,samples)),hz)["walk"]
        a,b=play("A_unaligned"),play("A_aligned")
        if abs(a["travel_pt"]-b["travel_pt"])>1e-6:
            raise ValueError("unmatched travel")
        row=dict(pack=pack,width=width,direction="L" if left else "R",hz=hz,
                 power="low" if power else "normal",scenario=name,seed=seed)
        for metric in ("max_hold_ms","check_pt","head_jump_pt","poses"):
            for key,val in (("before",a[metric]),("after",b[metric]),("delta",b[metric]-a[metric])):
                row[key+"_"+metric]=round(val,6)
        yield row


if __name__=="__main__":
    data=list(compare(measure_all()))
    with (Path(sys.argv[1])/"sensitivity.csv").open("w",encoding="utf-8",newline="") as f:
        writer=csv.DictWriter(f,fieldnames=data[0].keys())
        writer.writeheader()
        writer.writerows(data)
    for power,name in product(("normal","low"),CASES):
        group=[r for r in data if r["power"]==power and r["scenario"]==name]
        print(power,name,len(group),"better/equal/worse for hold, sole, head")
        for k in ("max_hold_ms","check_pt","head_jump_pt"):
            vals=[r["delta_"+k] for r in group]
            print(k,sum(x<0 for x in vals),vals.count(0),sum(x>0 for x in vals),min(vals),max(vals))
