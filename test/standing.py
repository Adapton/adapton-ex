"""Compile the pinned v8 counter probe and v9 command fixture into native tests."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile

consensus = Path(sys.argv[1]).resolve()
windows = (consensus / 'standard/counts-v8.txt').read_text().strip().splitlines()
scripts = json.loads((consensus / 'experiments/standing/observer.json').read_text())['scripts']
scripts = [dict(s, mode=mode) for s in scripts for mode in ('plain', 'capture', 'span')]
setup = """g = group(e)
h = group(e)
branch = cell(e,"branch",true)
x = cell(e,"left-input",2)
y = cell(e,"right-input",2)
pick = thunk(e,"pick-input",0,fn -> get(e,if(get(e,branch),do: x,else: y)) end)
lhs = thunk(e,"left-root",0,fn -> force(e,pick)+1 end)
rhs = thunk(e,"right-root",0,fn -> force(e,pick)*2 end)
rows = []"""
parity = """x = cell(e,"x",0)
p = thunk(e,"parity",0,fn -> rem(get(e,x),2) end)
outer = thunk(e,"outer",0,fn -> force(e,p) end)"""
names = {'left-input': 'x', 'right-input': 'y', 'branch': 'branch',
         'left-root': 'lhs', 'right-root': 'rhs'}
put = 'put(e,{x},{v})'
force = '{v} = force(e,{r})'
check = '{row} = counts_v8(e)'


def probe():
    yield parity
    for edits, answer, row in zip([[], [2], [], [], [3], [4, 3]],
                                   [0, None, 0, 0, 1, 1], windows, strict=True):
        for v in edits:
            yield put.format(x='x', v=v)
        if answer is not None:
            yield force.format(r='outer', v=answer)
        yield check.format(row='[' + ','.join(row.split()) + ']')
        yield 'reset_stats(e)'


def replay(script, auto):
    yield setup
    for index, step in enumerate(script['steps']):
        op, *args = step['command']
        demands = step['demands']
        timed = op == 'stabilize' and script['mode'] == 'span'
        if timed:
            g = args[0]
            yield f'timed(e,"{g}",fn ->'
        prefix = '    ' if timed else ''
        if op == 'put':
            key, v = args
            yield put.format(x=names[key], v=json.dumps(v))
        elif not auto or op == 'force':
            for root, v in demands:
                yield prefix + force.format(r=names[root], v=v)
        elif op == 'observe':
            g, h, root = args
            r = names[root]
            yield f'{h} = observe({g},{r})'
        elif op == 'release':
            h, = args
            yield f'release({h})'
        elif op == 'value':
            h, = args
            if step['error'] == 'released':
                yield prefix + f':released = value({h})'
            else:
                v = demands[0][1]
                yield f'{{:ok,{v}}} = value({h})'
        elif op == 'stabilize':
            g, = args
            yield prefix + f'stabilize({g})'
        else:
            raise ValueError(step)
        if timed:
            yield '    :ok'
            yield 'end)'
        if demands and script['mode'] == 'capture':
            r = names[demands[-1][0]]
            yield f'checkpoint(e,{r})'
        yield f'rows = [counts_v8(e) | rows]'


header = r"""import Adapton
"""
source = header + 'for logging <- [true,false] do\nwith_graph([history: logging], fn e ->\n' + '\n'.join(probe()) + '\nend)\nend\n'
source += 'with_graph([counts: false], fn e ->\n' + parity.replace("", "") + '\n' + force.format(r="outer",v=0) + '\n' + 'true = counts_v8(e) == List.duplicate(0,10)' + '\nend)\n'
for script in scripts:
    for auto in (False,True):
        source += f'run{auto} = with_graph([history: true], fn e ->\n' + '\n'.join(replay(script,auto)) + '\n{rows,history(e)}\nend)\n'
    source += 'true = runTrue === runFalse\n'
with tempfile.TemporaryDirectory(dir='.') as tmp:
    path = Path(tmp) / 'main.exs'
    path.write_text(source)
    subprocess.run(['elixir','-r','lib/adapton.ex',path], check=True)
