# adapton-ex

[Run the type checker and explore the experiment drivers](EXAMPLES.md)

Demand-driven incremental computation in Elixir.

```elixir
import Adapton

with_graph(fn graph ->
  x = cell(graph, "input", {2, "a"})
  odd = thunk(graph, "odd", x, fn ->
    rem(get_at(graph, x, "first", &elem(&1, 0)), 2) == 1
  end)

  false = force(graph, odd)
  put(graph, x, {2, "b"})
  false = force(graph, odd)
  put(graph, x, {3, "b"})
  true = force(graph, odd)
end)
```

Each graph stores nodes and edges in one map in the owner's process
dictionary, keyed by graph identity. A private ETS table holds metadata
and optional history. Closing a graph releases both stores.
Use with_graph for cleanup on return or exception. For a long-lived graph,
create it with new/0 in its owner and use close/1 when finished. Keep all
operations in that process. A GenServer can own a graph and serve requests
by returning ordinary values. The engine does not distribute repair across
processes.

A name resolves within the current scope. Include all changing captures in
the thunk key. Reusing a name and an equal key asserts that the bodies
are interchangeable. Reads and results use strict equality. Projections
must be pure. Use peek only for observers outside the graph. Discard a graph
after a failed evaluation because earlier writes are not rolled back.

Use new(history: true) to retain snapshots for history/1. The six counts
are puts, gets, forces, misses, re-evaluations and reuses.

## Install from source

Version 0.2.0 implements [Adapton standard v9](https://github.com/Adapton/adapton-consensus/blob/v9/standard/release-v9.md), including Standing Demand.

Add this tuple to your Mix dependencies and run `mix deps.get`.

```elixir
{:adapton, github: "Adapton/adapton-ex", tag: "v0.2.0"}
```

## Crossover plots

For 32,768 values and 16 edits, the DCG ran 1.73× as fast as repeated sorting for **full output**
(59.70 vs 103.34 ms). Requesting just the first 256 took 9.96 ms.

Each point includes the initial demand and all subsequent edits and demands.
The dashed orange line sorts the whole input from scratch each time.
Solid blue lines use the demanded computation graph (DCG). Lines connect
measured medians. The vertical scale varies by panel.

| 4,096 values | 8,192 values |
|---|---|
| ![4,096 values](bench/4096.svg) | ![8,192 values](bench/8192.svg) |
| **16,384 values** | **32,768 values** |
| ![16,384 values](bench/16384.svg) | ![32,768 values](bench/32768.svg) |

The first three result columns give the earliest **measured edit count**
at which the median DCG time beats a full sort and stays ahead at every
later sample. Zero includes the initial build. A dash means no sustained
crossover through edit 16. The last four columns are total milliseconds at edit 16.

| Values | First 256 | First 10% | All | Sort ms | 256 ms | 10% ms | All ms |
|---:|---:|---:|---:|---:|---:|---:|---:|
| 4,096 | 1 | 2 | 4 | 8.95 | 2.02 | 2.25 | 7.14 |
| 8,192 | 1 | 2 | 4 | 23.64 | 4.24 | 4.51 | 11.00 |
| 16,384 | 1 | 1 | 4 | 55.51 | 6.06 | 9.71 | 22.38 |
| 32,768 | 1 | 2 | 8 | 103.34 | 9.96 | 19.75 | 59.70 |

This [benchmark](bench/) uses a balanced merge tree with 256-value leaves.
It follows the [Rust crossover plots](https://github.com/Adapton/adapton-rs#crossover-plots)
in presentation. The fixed blocks and point replacements differ from report 94
and the shared consensus experiments. Prefix comparisons combine reduced demand
and reuse. Only the full-output comparison asks both strategies for the same result.

<details>
<summary>Method, raw timings and reproduction</summary>

Each leaf sorts its block. Each internal thunk merges up to the requested
prefix length. Each edit replaces one block with a copy whose first value is
a new minimum. This changes every requested prefix. The baseline uses
Enum.sort. Both start with prepared blocks and edits.
Timing includes applying edits and retaining each output, excludes input
generation and verification, and uses history off. Every prefix was checked
element for element against the corresponding fresh sort after timing.

For each size, [the runner](bench/run.py) discards one warm-up round and measures
five seeds (11–15), rotating strategy order and shuffling checkpoints.
Each checkpoint starts a fresh graph. Input values follow the Park–Miller
recurrence (multiplier 48271). Edit i, starting at zero, writes −i−1 to
block (11 + 37i) modulo the block count. The 10% demand rounds down.
[Raw nanoseconds](bench/samples.csv) include runtime and GC noise.
The owner process keeps cached values on its heap so that graph lookups
can share lists without copying them through ETS.

Measured on a shared Linux Xeon Platinum 8573C host with Elixir 1.18.3 and OTP 27.
Use these results for comparisons within this port. Near ties can change
across runs. From the repository root, with Python 3.12 available, run

```sh
mix compile
python3 bench/run.py mix run bench/main.exs
python3 bench/plot.py
```

The plot script regenerates the SVGs and prints the replacement table rows.
</details>

## Consensus

CI uses [`consensus-ref`](consensus-ref) to select the [adapton-consensus](https://github.com/Adapton/adapton-consensus) checkout.
Run the shared experiments with that checkout to reproduce the check. The checker compares
outputs with fresh computations and normalized DCG histories with the standard.
Timing and crossover points are measured separately.

This port is a **Secondary** member. Once the Core implementations agree on a change,
Secondary ports can advance independently by updating their reference and rerunning the checks.
See the [adoption process](https://github.com/Adapton/adapton-consensus/blob/main/WORKFLOW.md) and [member status](https://github.com/Adapton/adapton-consensus/blob/main/members.json).

Use Elixir 1.18, OTP 27, Python 3 and a sibling checkout of
[adapton-consensus](https://github.com/Adapton/adapton-consensus) at the revision in `consensus-ref`.

```sh
mix format --check-formatted
mix test
python3 test/check.py ../consensus
```

The Elixir driver receives experiment inputs and executes the small type
checker and both list-tree edit paths with and without sorting. Python
compares the resulting histories and outputs using the upstream checker.
Adapted from [adapton-py](https://github.com/Adapton/adapton-py) under Apache-2.0.


## Standing Demand (v9)

Use `group`, `observe`, `value`, `stabilize` and `release` inside a graph session. Capture `checkpoint` immediately after demanding the root. Observe forces a root before registering it. Stabilization forces live registrations in order, including duplicates. Release affects just one registration. Discard a failed session. Keep published values immutable for settled comparisons.

Run `python3 test/standing.py ../consensus` after the normal build with the consensus checkout at v9. The driver checks the six v8 count windows and both v9 observer scripts against ordinary demands.

For timing without counters, use `counts: false` with history disabled. Run `python3 test/v8.py ../consensus` for the settled fixtures and `python3 test/mixed.py ../consensus` for ordered failures and the shared Problems panel. The mixed checker uses a flat context with one input cell per definition. It checks both programs against fresh answers, and compares histories and counts with ordinary demand on the same graph.
