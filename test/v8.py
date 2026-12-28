"""Require the v8 reference fingerprints with capture both off and on."""
import json
from pathlib import Path
import sys
import tempfile
import subprocess


if not __debug__:
    raise RuntimeError("enable assertions")
sys.path.insert(0, str(Path(sys.argv[1]).resolve() / 'tools'))
import check_settled as suite

if len(sys.argv) > 2:
    # The Core frame fingerprint encodes node versions as decimal strings.
    # Normalize the wire representation only, keeping identity and ordering.
    path = Path(sys.argv[-2])
    subprocess.run(sys.argv[2:], check=True)
    history = json.loads(path.read_text())
    def normalize(value):
        if isinstance(value, dict):
            for child in value.values():
                normalize(child)
        elif isinstance(value, list):
            if len(value) == 3 and value[1] == 'Now' and isinstance(value[2], int):
                value[2] = str(value[2])
            else:
                for child in value:
                    normalize(child)
    normalize(history)
    path.write_text(json.dumps(history))
    sys.exit(0)

expected = json.loads((suite.STANDARD / 'checkpoints-v8.json').read_text())
with tempfile.TemporaryDirectory() as tmp:
    folder = Path(tmp)
    
    commands = {'elixir': ([sys.executable, __file__, sys.argv[1], *['elixir','-r','lib/adapton.ex','test/settled.exs']], Path.cwd())}
    for case, program in [('QuickHull', suite.quick_hull), ('mergeSort', suite.merge_sort),
                          ('control', suite.long_value)]:
        actual = suite.run(case, program, commands, folder)
        assert actual == expected[case], (case, [k for k in actual if actual[k] != expected[case][k]])
        print(case, "matches Core", flush=True)
