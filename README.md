# adapton-ex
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

Each graph lives in a private ETS table owned by the calling process.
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

## Consensus v4

Use Elixir 1.18, OTP 27, Python 3 and a sibling checkout of
[adapton-consensus](https://github.com/Adapton/adapton-consensus) at tag v4.

```sh
mix format --check-formatted
mix test
python3 test/check.py ../consensus
```

The Elixir driver receives experiment inputs and executes the small type
checker and both list-tree edit paths with and without sorting. Python
compares the resulting histories and outputs using the upstream checker.
Adapted from [adapton-py](https://github.com/Adapton/adapton-py) under Apache-2.0.
