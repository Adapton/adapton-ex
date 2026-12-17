"""Run the upstream checker without modifying its checkout or the standard."""
import json, pathlib, subprocess, sys, tempfile

repo, *names = sys.argv[1:]
root = pathlib.Path(repo).resolve()
sys.path.insert(0, str(root / "tools"))
import compare

compare.IMPLS = ("elixir",)
failed = False
seen = set()
experiments = json.loads((root / "experiments.json").read_text())
if (root / "standard" / "VERSION").read_text().strip() != "6":
    sys.exit("Expected consensus v6")
else:
    required = {
        "typecheck": ("typecheck", None),
        "typecheck-rename-8": ("rename", None),
        "typecheck-rename-17": ("rename", None),
        "typecheck-scope": ("scope", None),
        "listtree-list": ("listtree", "list"),
        "listtree-tree": ("listtree", "tree"),
        "mergesort-list": ("listtree", "sort-list"),
        "mergesort-tree": ("listtree", "sort-tree"),
    }
    actual = {e["name"]: (e["kind"], e.get("mode")) for e in experiments}
    if len(actual) != len(experiments) or not required.items() <= actual.items():
        sys.exit("Incomplete, duplicate or misconfigured v6 experiments")

for ex in experiments:
    name = ex["name"]
    if names and name not in names:
        continue
    seen.add(name)
    if ex["kind"] in ("rename", "scope"):
        continue
    with tempfile.TemporaryDirectory() as tmp:
        d = pathlib.Path(tmp)
        with (d / "elixir.out").open("w") as out:
            subprocess.run(["mix", "run", "test/driver.exs", json.dumps(ex), str(d / "elixir.json")],
                           stdout=out, check=True)
        ok, report, summary = compare.against_standard(ex, tmp, str(root / "standard"))
        print(report, flush=True)
        failed |= not ok or summary.get("elixir") != "agrees"
import portable
portable.verify("elixir", ["mix", "run", "test/portable.exs"], names)
sys.exit(failed or not seen or bool(set(names)-seen))
