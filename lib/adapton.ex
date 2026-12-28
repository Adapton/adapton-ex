defmodule Adapton do
  @moduledoc """
  A synchronous demanded computation graph owned by the creating process.
  Use with_graph/2 for scoped cleanup. Keys must include changing captures.
  """
  defmodule Cell do
    @enforce_keys [:graph, :name]
    defstruct [:graph, :name]
  end

  defmodule Thunk do
    @enforce_keys [:graph, :name]
    defstruct [:graph, :name]
  end

  @top ["Here", "Now", 0]
  def new(options \\ []) do
    g = :ets.new(__MODULE__, [:private, :ordered_set])

    :ets.insert(g, [
      {:pending, nil},
      {:counting, Keyword.get(options, :history, false) or Keyword.get(options, :counts, true)},
      {:captures, []},
      {:logging, Keyword.get(options, :history, false)},
      {:clock, 0},
      {:serial, 1000},
      {:stack, []},
      {:scope, ""},
      {:counts, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0}
    ])

    # A single graph-scoped map keeps cached terms on the owner heap.
    # ETS would copy entire results on every node and edge lookup.
    Process.put({__MODULE__, g}, %{})
    g
  end

  def close(g) do
    :ets.delete(g)
    Process.delete({__MODULE__, g})
    true
  end

  def with_graph(options \\ [], fun) do
    g = new(options)

    try do
      fun.(g)
    after
      close(g)
    end
  end

  defp records(g) do
    Process.get({__MODULE__, g}) || raise ArgumentError, "closed graph or wrong owner"
  end

  defp fetch(g, {kind, _} = k) when kind in [:node, :edge], do: Map.fetch!(records(g), k)
  defp fetch(g, k), do: :ets.lookup_element(g, k, 2)

  defp store(g, {kind, _} = k, v) when kind in [:node, :edge] do
    Process.put({__MODULE__, g}, Map.put(records(g), k, v))
    true
  end

  defp store(g, k, v), do: :ets.insert(g, {k, v})
  defp tick(g), do: :ets.update_counter(g, :clock, 1)

  defp count(g, index) do
    if fetch(g, :counting), do: :ets.update_counter(g, :counts, {index + 1, 1})
  end

  def counts(g), do: Enum.take(counts_v8(g), 6)
  def reset_stats(g), do: :ets.insert(g, {:counts, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0})
  def counts_v8(g), do: :ets.lookup(g, :counts) |> hd() |> Tuple.to_list() |> tl()

  defp scope(g, x) do
    case fetch(g, :scope) do
      "" -> x
      outer -> outer <> "(" <> x <> ")"
    end
  end

  def within(g, x, f) do
    outer = fetch(g, :scope)
    store(g, :scope, scope(g, x))

    try do
      f.()
    after
      store(g, :scope, outer)
    end
  end

  def timed(g, span, f) do
    before = counts(g)
    event(g, "timeBegin", %{span: span})

    try do
      f.()
    after
      event(g, "timeEnd", %{span: span, counts: Enum.zip_with(counts(g), before, &Kernel.-/2)})
    end
  end

  # An ordered table keeps snapshots in append order independently of graph edits.
  defp log(g, stream, item) do
    i = :ets.update_counter(g, :sequence, 1, {:sequence, 0})
    store(g, {:log, stream, i}, Map.put(item, :metaTime, fetch(g, :clock)))
  end

  def history(g) do
    extra =
      case fetch(g, :captures) do
        [] -> %{}
        rows -> %{checkpoints: Enum.reverse(rows)}
      end

    for k <- [:events, :nodes, :edges], into: extra do
      {k, :ets.select(g, [{{{:log, k, :_}, :"$1"}, [], [:"$1"]}])}
    end
  end

  defp event(g, kind, fields) do
    if fetch(g, :logging), do: log(g, :events, Map.put(fields, :type, kind))
  end

  defp node_record(g, n) do
    if fetch(g, :logging) do
      data =
        if n.body do
          result =
            case n.result do
              nil -> nil
              {time, v} -> [time, inspect(v)]
            end

          %{
            type: "thunk",
            body: inspect(n.key),
            trace: n.trace,
            space: if(n.space == "", do: "Here", else: n.space),
            result: result
          }
        else
          %{type: "nonThunk", value: inspect(n.key)}
        end

      log(g, :nodes, %{nodeId: n.id, node: data})
    end
  end

  defp edge_record(g, e) do
    if fetch(g, :logging) do
      a = %{type: e.kind}
      a = if e.kind == "forceBegin", do: a, else: Map.put(a, :value, inspect(e.seen))

      a =
        if e.kind in ["force", "forceBegin"],
          do: Map.put(a, :thunk, inspect(node_at(g, hd(e.dst)).key)),
          else: a

      a = if e.label, do: Map.put(a, :projection, e.label), else: a

      data = %{
        source: e.src,
        target: e.dst,
        action: a,
        metaTimes: [e.start, e.stop],
        status: if(e.dirty, do: "signaled", else: "aligned")
      }

      log(g, :edges, %{edgeId: e.id, edge: data})
    end
  end

  defp node_at(g, x), do: fetch(g, {:node, x})
  defp edge(g, id), do: fetch(g, {:edge, id})
  defp readers(g, x), do: :ets.lookup_element(g, {:readers, x}, 2, [])
  defp tracking(g), do: fetch(g, :logging) or fetch(g, :stack) != []

  defp link(g, dst, kind, seen, projection \\ nil, label \\ nil) do
    id = :ets.update_counter(g, :serial, 1)

    src =
      case fetch(g, :stack) do
        [] ->
          @top

        [current | _] ->
          store(g, {:trace, current}, [id | fetch(g, {:trace, current})])
          current
      end

    time = fetch(g, :clock)

    e = %{
      id: id,
      src: src,
      dst: dst,
      kind: kind,
      seen: seen,
      project: projection,
      label: label,
      start: time,
      stop: time,
      dirty: false
    }

    if tracking(g) do
      store(g, {:readers, hd(dst)}, [id | readers(g, hd(dst))])
      store(g, {:edge, id}, e)
      edge_record(g, e)
    end

    e
  end

  defp unlink(g, n) do
    for id <- n.trace do
      x = hd(edge(g, id).dst)
      store(g, {:readers, x}, List.delete(readers(g, x), id))
      Process.put({__MODULE__, g}, Map.delete(records(g), {:edge, id}))
      event(g, "removeEdge", %{edgeId: id})
    end
  end

  defp mark(g, e, flag) do
    if e.src != @top, do: count(g, if(flag, do: 7, else: 8))
    e = %{e | dirty: flag}
    store(g, {:edge, e.id}, e)
    event(g, if(flag, do: "edgeSignaled", else: "edgeAligned"), %{edgeId: e.id})
    edge_record(g, e)
  end

  defp holds(%{kind: "put", seen: v}, n), do: v === n.key
  defp holds(%{kind: "get", seen: v, project: f}, n), do: v === f.(n.key)
  defp holds(_, _), do: false

  defp signal(g, n, [], started) do
    if started, do: event(g, "signalingEnd", %{nodeId: n.id})
  end

  defp signal(g, n, [{x, direct} | rest], started) do
    {pending, started} =
      Enum.reduce(Enum.reverse(readers(g, x)), {rest, started}, fn id, {work, begun} ->
        e = edge(g, id)

        if e.kind == "put" and e.src == @top do
          {work, begun}
        else
          unless begun, do: event(g, "signalingBegin", %{nodeId: n.id})

          if e.dirty or if(direct, do: holds(e, n), else: e.kind not in ["force", "forceBegin"]) do
            {work, true}
          else
            mark(g, e, true)
            {if(e.src == @top, do: work, else: [{hd(e.src), false} | work]), true}
          end
        end
      end)

    signal(g, n, pending, started)
  end

  defp allocate(g, x, key, body, poke \\ false) when is_binary(x) do
    time = tick(g)
    old = Map.get(records(g), {:node, x})
    if old && is_nil(old.body) != is_nil(body), do: raise(ArgumentError, "conflicting node kinds")
    changed = is_nil(old) or old.key !== key

    n =
      if changed do
        if old do
          active = fetch(g, :stack)
          if old.id in active, do: raise(ArgumentError, "active thunk")

          for id <- readers(g, x),
              e = edge(g, id),
              e.kind == "put",
              e.seen !== key,
              e.src in active do
            raise ArgumentError, "conflicting writes"
          end

          unless fetch(g, :logging), do: unlink(g, old)
        end

        n = %{
          id: [x, "Now", time],
          key: key,
          space: fetch(g, :scope),
          body: body,
          trace: [],
          result: nil
        }

        store(g, {:node, x}, n)
        node_record(g, n)
        event(g, if(poke, do: "pokeNode", else: "addNode"), %{nodeId: n.id})
        n
      else
        old
      end

    unless poke do
      if tracking(g), do: event(g, "addEdge", %{edgeId: link(g, n.id, "put", key).id})
      count(g, 1)
    end

    if old && changed, do: signal(g, n, [{x, true}], false)
    :ok
  end

  def cell_at(g, x), do: %Cell{graph: g, name: x}

  def cell(g, x, v) do
    c = cell_at(g, scope(g, x))
    put(g, c, v)
    c
  end

  def put(g, %Cell{graph: g, name: x}, v), do: allocate(g, x, v, nil)
  def poke(g, %Cell{graph: g, name: x}, v), do: allocate(g, x, v, nil, true)

  def peek(g, %Cell{graph: g, name: x}) do
    %{body: nil, key: v} = node_at(g, x)
    v
  end

  def get(g, c), do: get_at(g, c, nil, &Function.identity/1)

  def get_at(g, %Cell{graph: g, name: x} = c, label, p) do
    time = tick(g)
    v = p.(peek(g, c))

    if tracking(g),
      do: event(g, "addEdge", %{edgeId: link(g, [x, "Now", time], "get", v, p, label).id})

    count(g, 2)
    v
  end

  def thunk(g, name, key, body) when is_function(body, 0) do
    x = scope(g, name)
    allocate(g, x, key, body)
    %Thunk{graph: g, name: x}
  end

  def memo(g, x, key, body), do: force(g, thunk(g, x, key, body))

  def force(g, %Thunk{graph: g, name: x}) do
    v = demand(g, node_at(g, x), nil)
    if fetch(g, :logging) and fetch(g, :stack) == [], do: store(g, :pending, x)
    count(g, 3)
    v
  end

  defp dirty(g, n), do: Enum.any?(n.trace, &edge(g, &1).dirty)

  defp repair(g, n) do
    ok =
      Enum.all?(n.trace, fn id ->
        e = edge(g, id)

        if e.dirty do
          count(g, 10)
          child = node_at(g, hd(e.dst))

          valid =
            if e.kind == "force" do
              demand(g, child, e) === e.seen and not dirty(g, node_at(g, hd(e.dst)))
            else
              holds(e, child)
            end

          if valid, do: mark(g, edge(g, id), false)
          valid
        else
          true
        end
      end)

    if ok and dirty(g, n), do: repair(g, n), else: ok
  end

  defp demand(g, n, reuse) do
    if n.id in fetch(g, :stack), do: raise(ArgumentError, "cyclic demand")
    time = tick(g)
    dst = [hd(n.id), "Now", time]

    e =
      reuse ||
        case n.result do
          nil -> link(g, dst, "forceBegin", nil)
          {_, v} -> link(g, dst, "force", v)
        end

    case n.result do
      nil ->
        if is_nil(reuse), do: event(g, "addEdge", %{edgeId: e.id})
        event(g, "forceBegin", %{edgeId: e.id, cacheMiss: true})
        count(g, 4)
        evaluate(g, n, e)

      {t, v} ->
        event(g, "forceBegin", %{edgeId: e.id, cacheHit: t})
        stale = dirty(g, n)
        if stale, do: event(g, "repairBegin", %{nodeId: n.id})

        if not stale or repair(g, n) do
          if stale, do: count(g, 9)
          if stale, do: event(g, "repairEnd", %{nodeId: n.id, outcome: "aligned"})
          event(g, "forceEnd", %{edgeId: e.id})
          count(g, 6)
          v
        else
          unlink(g, n)
          old = n.id
          n = %{n | id: [hd(old), "Now", tick(g)], trace: [], result: nil}
          store(g, {:node, hd(old)}, n)
          node_record(g, n)
          event(g, "addNode", %{nodeId: n.id})
          event(g, "repairEnd", %{nodeId: old, outcome: "reevaluated"})
          count(g, 5)
          evaluate(g, n, e)
        end
    end
  end

  defp evaluate(g, n, e) do
    start = fetch(g, :clock)
    stack = fetch(g, :stack)
    outer = fetch(g, :scope)
    store(g, :scope, n.space)
    store(g, :stack, [n.id | stack])
    store(g, {:trace, n.id}, [])

    {v, trace} =
      try do
        {n.body.(), Enum.reverse(fetch(g, {:trace, n.id}))}
      catch
        kind, reason ->
          # Remove partial observations before restoring the caller's frame.
          unlink(g, %{n | trace: fetch(g, {:trace, n.id})})
          :erlang.raise(kind, reason, __STACKTRACE__)
      after
        :ets.delete(g, {:trace, n.id})
        store(g, :scope, outer)
        store(g, :stack, stack)
      end

    stop = tick(g)
    n = %{n | trace: trace, result: {stop, v}}
    store(g, {:node, hd(n.id)}, n)
    node_record(g, n)
    event(g, "forceEnd", %{edgeId: e.id})

    if tracking(g) do
      e = %{e | kind: "force", seen: v, start: start, stop: stop, dirty: false}
      store(g, {:edge, e.id}, e)
      if dirty(g, n), do: mark(g, e, true)
      event(g, "updateEdge", %{edgeId: e.id})
      edge_record(g, edge(g, e.id))
    end

    v
  end

  def checkpoint(g, %Thunk{graph: g, name: x}) do
    if fetch(g, :logging) do
      unless fetch(g, :stack) == [] and fetch(g, :pending) == x do
        raise ArgumentError, "expected last outer demand"
      end

      store(g, :pending, nil)
      key = {:baseline, x}

      {previous, old} =
        case :ets.lookup(g, key) do
          [] -> {nil, %{}}
          [{_, pair}] -> pair
        end

      current =
        for {{:node, name}, n} <- records(g), into: %{} do
          sample = if n.body, do: n.result, else: {0, n.key}
          {name, {n.id, sample}}
        end

      rows =
        for {name, {id, sample}} <- current do
          {before, prior} = Map.get(old, name, {nil, nil})

          relation =
            cond do
              is_nil(sample) -> "unevaluated"
              is_nil(before) -> "new"
              is_nil(prior) -> "unknown"
              elem(sample, 1) === elem(prior, 1) -> "same"
              true -> "changed"
            end

          kind = if node_at(g, name).body, do: "result", else: "cell"
          %{before: before, after: id, kind: kind, relation: relation}
        end

      size = :ets.select_count(g, [{{{:log, :events, :_}, :_}, [], [true]}])
      store(g, key, {size, current})

      cp = %{
        eventCount: size,
        previousEventCount: previous,
        root: node_at(g, x).id,
        comparisons: rows
      }

      store(g, :captures, [cp | fetch(g, :captures)])
      cp
    end
  end

  def group(g) do
    key = {:group, make_ref()}
    :ets.insert(g, {key, []})
    {g, key}
  end

  def observe({g, key} = group, root) do
    force(g, root)
    id = make_ref()
    :ets.insert(g, {key, [{id, root} | fetch(g, key)]})
    {group, id}
  end

  def stabilize({g, key}) do
    Enum.each(Enum.reverse(fetch(g, key)), fn {_, root} -> force(g, root) end)
  end

  def release({{g, key}, id}) do
    :ets.insert(g, {key, List.keydelete(fetch(g, key), id, 0)})
    :ok
  end

  def value({{g, key}, id}) do
    case List.keyfind(fetch(g, key), id, 0) do
      nil -> :released
      {_, root} -> {:ok, force(g, root)}
    end
  end
end
