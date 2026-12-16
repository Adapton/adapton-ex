"""Run from repository root with the native command after run.py."""
import csv, random, subprocess, sys
from pathlib import Path
here = Path(__file__).resolve().parent
cases = []
for n in [4096,8192,16384,32768]:
    for r in range(6):
        steps = [0,1,2,4,8,16]
        random.Random(100*n+r).shuffle(steps)
        cases.extend((n,r,m,(r+i)%4) for i,m in enumerate(steps))
data = ''.join(f'{n} {10+r} {m} {rot}\n' for n,r,m,rot in cases)
proc = subprocess.run(sys.argv[1:],input=data,text=True,stdout=subprocess.PIPE,check=True)
rows = []
for case,line in zip(cases,proc.stdout.splitlines(),strict=True):
    times = list(map(int,line.split()))
    assert len(times)==4 and min(times)>0, line
    if case[1]:
        rows.append([*case,*times])
with (here/'samples.csv').open('w',newline='') as out:
    w = csv.writer(out,lineterminator='\n')
    w.writerow('size round edits rotation sort_ns one_ns tenth_ns all_ns'.split())
    w.writerows(rows)
