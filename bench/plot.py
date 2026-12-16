"""Render the measured checkpoints. Only the Python standard library is needed."""
import csv
import math
import statistics
from pathlib import Path

here = Path(__file__).resolve().parent
steps = [0, 1, 2, 4, 8, 16]
sizes = [4096, 8192, 16384, 32768]
series = ["sort_ns", "one_ns", "tenth_ns", "all_ns"]
labels = ["Full sort from scratch", "DCG · first 256", "DCG · first 10%", "DCG · all"]
colors = ["#c2410c", "#82b9ef", "#3874d6", "#173a80"]


def render(n, data):
    maximum = max(map(max, data))
    unit = 10 ** math.floor(math.log10(maximum / 5))
    tick = next(u * unit for u in [1, 1.5, 2, 2.5, 3, 4, 5, 6, 8, 10] if 5*u*unit >= maximum)
    svg = [f"""<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 960 580" width="960" height="580">
<title>Time through each edit checkpoint for {n:,} values</title>
<style>
svg {{ --paper:#ffffff; --ink:#1f2328; --line:#e3e0d8; }}
@media (prefers-color-scheme:dark) {{
svg {{ --paper:#0d1117; --ink:#e6edf3; --line:#30363d; }}
.s3 {{ stroke:#889aff }} .s2 {{ stroke:#4896ff }} .s0 {{ stroke:#ff8d4d }}
}}
text {{font:18px system-ui,sans-serif;fill:var(--ink)}}
.grid {{stroke:var(--line)}} .axis {{stroke:var(--ink)}}
</style>
<rect width="960" height="580" fill="var(--paper)"/>
<text x="92" y="34" style="font-size:23px;font-weight:600">{n:,} values</text>
<text x="931" y="34" text-anchor="end">Median of 5 runs</text>"""]
    add = svg.append
    for i in range(6):
        y = 506 - 80*i
        add(f'<path class="grid" d="M92 {y}H930"/><text x="79" y="{y+6}" text-anchor="end">{tick*i:g}</text>')
    for m in steps:
        x = 92+52*m
        add(f'<path class="grid" d="M{x} 106V506"/><text x="{x}" y="533" text-anchor="middle">{m}</text>')
    add('<path class="axis" fill="none" d="M92 106V506H930"/>')
    add('<text transform="translate(23 306) rotate(-90)" text-anchor="middle">Total time (ms)</text>')
    add('<text x="508" y="565" text-anchor="middle">Edits after initial demand</text>')
    for j, (label, color, left) in enumerate(zip(labels, colors, [92, 370, 582, 798])):
        dash = ' stroke-dasharray="9 6"' if j == 0 else ''
        style = f'class="s{j}" stroke="{color}" stroke-width="3.5"'
        add(f'<path {style}{dash} d="M{left} 70h40"/><text x="{left+48}" y="76">{label}</text>')
        pts = [(92+52*m,506-80*row[j]/tick) for m,row in zip(steps,data)]
        line = " ".join(f"{x},{y:.2f}" for x,y in pts)
        add(f'<polyline {style}{dash} points="{line}" fill="none"/>')
        for x,y in pts:
            add(f'<circle {style} cx="{x}" cy="{y:.2f}" r="3" fill="var(--paper)"/>')
    (here / f"{n}.svg").write_text("\n".join(svg+["</svg>",""]))


with (here/"samples.csv").open() as f:
    samples = list(csv.DictReader(f))
for n in sizes:
    data = []
    for m in steps:
        rows = [r for r in samples if int(r["size"])==n and int(r["edits"])==m]
        assert sorted(int(r["round"]) for r in rows)==[1,2,3,4,5]
        data.append([statistics.median(int(r[s]) for r in rows)/1e6 for s in series])
    render(n,data)
    crosses = [next((str(m) for i,m in enumerate(steps)
                     if all(v[j]<v[0] for v in data[i:])), "—") for j in (1,2,3)]
    print("|", " | ".join([f"{n:,}", *crosses, *(f"{v:.2f}" for v in data[-1])]), "|")
