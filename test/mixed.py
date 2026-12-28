"""Run both mixed programs using native checker and Problems roots.

The checker evaluates postfix expressions, one cell per definition. It uses
a flat context, so compare histories with the same native graph under manual
force expansion. Check diagnostics against the shared from-scratch oracle.
"""
import json
import subprocess
import sys
import tempfile
from pathlib import Path

if not __debug__:
    raise RuntimeError('assertions required')
root = Path(sys.argv[1]).resolve()
sys.path.insert(0, str(root / 'tools'))
import typecheck_ref

# Schedules from experiments/standing/mixed.py in the pinned v9 standard.
standard=next(e for e in json.loads((root/'experiments.json').read_text()) if e['name']=='typecheck')
assert standard['edits']==[[0,'same'],[0,'new'],[0,'orig'],[4,'new'],[4,'orig'],[7,'same'],[7,'new']]
large=dict(shape='large',n=16,k=2,edits=standard['edits']+[[15,'new'],[0,'new'],[15,'orig'],[0,'orig'],[7,'orig']])
policies=['closed','occasional','always','early','pause']

def schedule(ex,policy,verify):
    rows=[]
    active=True
    for i in range(len(ex['edits'])+1):
        def emit(cmd):
            rows.append((i,cmd))
        if i==0:
            emit('observe')
        else:
            if policy=='pause' and i==3:
                emit('release')
                active=False
            j,k=ex['edits'][i-1]
            emit(f'edit {j} {k}')
            if policy=='early' and i in (2,5,7,10):
                emit('panel')
            emit('batch')
            if policy=='pause' and i==6:
                emit('observe')
                active=True
        if active and verify:
            emit('inspect')
        if policy=='always' or (policy in ('occasional','pause') and i in (0,2,5,7,10)) or (policy=='early' and i==0):
            emit('panel')
    return rows


def encode(expr):
    # -1 and -2 push Int and Float. Positive tokens refer to earlier
    # definitions by one-based index. -3, -4, -5 combine typed operands.
    tag, *args = expr
    if tag == 'int':
        return [-1]
    if tag == 'float':
        return [-2]
    if tag == 'var':
        x, = args
        return [1 + 2*int(x[1:]) + int(x[0]=='b')]
    if tag == 'bin':
        args = args[1:]
    return [x for arg in args for x in encode(arg)] + [{'bin':-3,'gt':-4,'if':-5}[tag]]


def build(ex, policy, verify, auto):
    steps, answers = [], []
    defs = typecheck_ref.program(ex['shape']=='large', ex['n'])
    def put(i,expr):
        steps.append('cell d' + str(i) + ' ' + ' '.join(map(str,encode(expr))))
    for i, (_,expr) in enumerate(defs):
        put(i,expr)
    steps.extend([f'task check checker {len(defs)}', 'task editor publish check',
                  'task problems panel editor'])
    oracle = typecheck_ref.expected(ex)
    active = False
    for i,cmd in schedule(ex,policy,verify):
        if cmd.startswith('edit '):
            _, j, kind = cmd.split()
            put(2*int(j), typecheck_ref.edit_exp(int(j),kind))
        elif cmd == 'observe':
            active = True
            steps.append('observe editor' if auto else 'manual editor')
        elif cmd == 'release':
            active = False
            steps.append('release editor' if auto else 'idle editor')
        elif cmd == 'batch':
            steps.append(('batch ' if auto else 'manual ' if active else 'idle ') +
                         ('editor' if active else 'paused'))
        else:
            steps.append('demand problems' if cmd == 'panel' else 'inspect published')
            answers.append(oracle[i])
        steps.append('sample ' + ('quiet' if cmd=='batch' and not active else 'counts'))
    return '\n'.join(steps)+'\n', answers


with tempfile.TemporaryDirectory() as tmp:
    folder = Path(tmp)
    plan, out = folder/'plan', folder/'history'

    # Each interrupted evaluation owns its process. Resumption always uses
    # a fresh graph. Distinct failures let us check registration order.
    driver = ['elixir','-r','lib/adapton.ex','test/settled.exs']
    setup = 'cell guard 1\ntask a bad alpha\ntask b bad beta\n'
    for cmds, expected in [
        ('cell guard 0\nobserve a', 'alpha'),
        ('observe a\ncell guard 0\nread a', 'alpha'),
        ('observe a\nobserve b\ncell guard 0\nbatch b', 'alpha'),
        ('observe b\nobserve a\ncell guard 0\nbatch a', 'beta'),
    ]:
        plan.write_text(setup + cmds + '\n')
        error = subprocess.run([*driver,plan,out,'on'],capture_output=True,text=True)
        assert error.returncode and 'root-failure-' + expected in error.stderr, error.stderr[-1200:]
    print("Ordered failures passed",flush=True)

    def replay(ex,policy,verify,auto):
        program, answers = build(ex,policy,verify,auto)
        plan.write_text(program)
        out.unlink(missing_ok=True)
        lines = subprocess.check_output([*driver, plan, out, 'on'], text=True).splitlines()
        actual = [json.loads(s[4:]) for s in lines if s.startswith('OUT ')]
        counts = [json.loads(s[7:]) for s in lines if s.startswith('SAMPLE ')]
        assert actual == answers, (policy,actual,answers)
        commands = [s for s in program.splitlines() if s.startswith('sample ')]
        for j,(cmd,row) in enumerate(zip(commands,counts,strict=True)):
            assert len(row)==10 and (cmd!='sample quiet' or row==counts[j-1])
        return counts,json.loads(out.read_text())
    for ex in (standard,large):
        for policy in policies:
            for verify in (False,True):
                assert replay(ex,policy,verify,True) == replay(ex,policy,verify,False), policy
            print(ex['shape'],policy,'passed',flush=True)
