"""Embed the local matrix in a standalone, read-only comparison report."""
import csv
import json
from pathlib import Path
import sys


def read(path):
    with path.open(encoding="utf-8") as f:
        return list(csv.DictReader(f))


def build(folder):
    data=read(folder/"matrix.csv")
    native=read(folder/"native-summary.csv")
    stress=read(folder/"sensitivity.csv")
    if len(data)!=4608 or len(native)!=48 or len(stress)!=1200:
        raise ValueError("incomplete inputs")
    keys="pack width direction hz power clock mode phase check_pt head_jump_pt max_hold_ms window_jump_pt travel_pt drift_pt vertical_pt".split()
    rows=[[r[k] for k in keys] for r in data]
    sensitivity=[]
    for power in ("normal","low"):
        for clock in ("early","narrow","mixed","late","missed"):
            q=[r for r in stress if r["power"]==power and r["scenario"]==clock]
            if len(q)!=120: raise ValueError("incomplete clock coverage")
            counts=[]
            for key in ("max_hold_ms","check_pt","head_jump_pt"):
                values=[float(r["delta_"+key]) for r in q]
                counts.append([sum(v<0 for v in values),values.count(0),sum(v>0 for v in values)])
            sensitivity.append([power,clock,counts])
    turns=read(folder/"turns.csv")
    if len(turns)!=144: raise ValueError("turns incomplete")
    records=json.dumps([rows,native,sensitivity,turns],ensure_ascii=False,separators=(",",":")).replace("<",r"\u003c")
    template=Path(__file__).with_name("comparison.html").read_text(encoding="utf-8")
    (folder/"report.html").write_text(template.replace("/*DATA*/null",records),encoding="utf-8")


if __name__=="__main__":
    build(Path(sys.argv[1]))
