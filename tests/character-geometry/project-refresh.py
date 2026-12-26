"""Replay fixed sweep CSVs against simulated refresh boundaries. Requires NumPy.
This deliberately does not emulate Windows timers or measure hardware latency.
"""
import json, runpy, sys
from pathlib import Path
from collections import defaultdict
import numpy as np

io = runpy.run_path(str(Path(__file__).with_name("stride-stats.py")))
rng = np.random.default_rng(2220)
reps = 12
buckets = defaultdict(lambda: defaultdict(list))
count = 0
for key, rows in io['legs'](sorted(sys.argv[1:])):
    t = np.array([r[0] for r in rows])
    x = np.array([r[3] for r in rows])
    c, b, e = [next(j for j,r in enumerate(rows) if r[-1]==n) for n in (1,2,3)]
    s = next(j for j,r in enumerate(rows) if j>b and r[1].endswith("start"))
    walk = np.array([j for j,r in enumerate(rows[:b]) if r[1].endswith('walk')])
    frames = np.array([r[2] for r in rows])
    for hz in (60,120,144):
        interval = 1000/hz
        for busy in (False,True):
            dest = buckets['/'.join([key[0],key[1],key[4],str(hz),'busy' if busy else 'idle'])]
            lag = rng.uniform(0,5 if busy else 1,(reps,len(t)))
            if busy:
                lag += (rng.random(lag.shape)<.10)*rng.uniform(12,35,lag.shape)
            # Input is issued on the recorded controller tick, before display.
            ready = np.maximum.accumulate(t+lag, axis=1)
            phase = rng.uniform(0,interval,(reps,1))
            visible = np.ceil((ready+phase)/interval)*interval-phase
            for name,j in [('wait',b),('reverse_start',s),('total',e)]:
                dest[name].extend(visible[:,j]-t[c])
            for timeline in visible:
                # Only the final submission per display boundary is visible.
                indices = walk[timeline[walk]<timeline[walk+1]]
                unique = indices[np.r_[True,np.diff(frames[indices])!=0]]
                dest['gap'].extend(np.diff(timeline[unique]))
                dest['jump'].extend(abs(np.diff(x[indices])).tolist())
                dest['merged_ticks'].append(len(walk)-len(indices))
            count += reps
if count==0:
    raise ValueError("supply fixed sweep CSVs")
print(json.dumps(dict(seed=2220,repeats=reps,plays=count,stats={
    k:{name:io['pct'](data) for name,data in values.items()} for k,values in buckets.items()
}),indent=1))
