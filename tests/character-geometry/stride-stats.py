"""Aggregate fixed or live traces; live timing is post-submit, not scan-out."""
from collections import defaultdict
import csv,sys,json,math
from itertools import groupby
from pathlib import Path
def pct(seq):
    a=sorted(seq)
    return [round(a[math.ceil(len(a)*q)-1],4) for q in [.5,.95,.99,1]] if a else []
def legs(paths):
    for file in paths:
        with open(file,encoding='utf-8-sig') as f:
            for k,group in groupby((r for r in csv.reader(f) if len(r)==15),lambda r:tuple(r[:6])):
                rows=[(float(r[6]),r[8],int(r[9]),int(r[11]),float(r[12]),float(r[13]),int(r[14])) for r in group]
                yield k,rows
def measure(rows):
    cmd,brake,cruise=[next(i for i,r in enumerate(rows) if r[-1]==e) for e in (1,2,3)]
    start=next(i for i,r in enumerate(rows) if i>brake and r[1].endswith('start'))
    m=defaultdict(list)
    for key,i in [('wait',brake),('reverse_start',start),('total',cruise)]:
        m[key].append(rows[i][0]-rows[cmd][0])
    # Leading-foot identity is ambiguous during double support in stock.
    m['leading_change'].append(abs(rows[brake][4]-rows[brake-1][4]))
    prior=None
    last=None
    for j,(ms,clip,i,x,shoe,adj,e) in enumerate(rows[:cruise]):
        stage=clip.removeprefix('right')
        if not shoe:prior=None;continue
        group=(clip,i//9 if stage=='walk' else 0)
        if group!=prior:
            ref,check=shoe,adj
            prior=group
        m[stage].append(abs(shoe-ref))
        if stage=='walk':
            m['adj'].append(abs(adj-check))
            if last is not None:
                m['jump'].append(abs(x-prev))
                if i!=last:
                    m['gap'].append(ms-ts)
                    m['step'].append(abs(x-lastX))
                else:m['hold'].append(abs(x-lastX))
            if last!=i:ts=ms;lastX=x
            last=i;prev=x
    return m
def summary(paths, repeats=None, details=False):
    out={}
    seen=set()
    for k,rows in legs(paths):
        if k in seen or [r[-1] for r in rows if r[-1]]!=[1,2,3]:
            raise ValueError(f"Duplicate or incomplete leg {k}")
        seen.add(k)
        labels=['/'.join([k[0],k[1],k[4]])]
        if details:
            labels.append(labels[0]+'/'+k[2])
            labels.append(labels[0]+'/phase-'+k[3])
        measurements=measure(rows)
        for label in labels:
            d=out.setdefault(label,defaultdict(list))
            for a,b in measurements.items():
                d[a]+=b
    if not seen:
        raise ValueError('No sweep data')
    if repeats is not None:
        from itertools import product
        expected=set(product(['dereqina','phoenix-fantasy'],['108','144','216'],'LR',
                             map(str,range(18)),map(str,range(4)),map(str,range(repeats))))
        if seen!=expected:
            raise ValueError(f"Missing {len(expected-seen)} legs, unexpected {len(seen-expected)}")
    return {k:{name:pct(s) for name,s in v.items()} for k,v in out.items()}

if __name__=='__main__':
    import argparse
    parser=argparse.ArgumentParser()
    parser.add_argument('--repeats',type=int,help="require every leg for both roles")
    parser.add_argument('paths',nargs='+')
    args=parser.parse_args()
    print(json.dumps(summary(args.paths,args.repeats,True),indent=1))
