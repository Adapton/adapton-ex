defmodule Trees do
  import Adapton
  import Names
  import Bitwise

  defp boundary(w, s), do: level(s) >= 262_144 * w.k

  defp input_list(g, n, seed) do
    {items, _} =
      Enum.map_reduce(1..n, seed, fn i, seed ->
        next = rem(seed * 48271 &&& 0xFFFFFFFF, 0x7FFFFFFF)
        {{Integer.to_string(i), rem(next, n * 137)}, next}
      end)

    within(g, "inputList", fn ->
      tail =
        Enum.reduce(Enum.reverse(items), nil, fn {s, _} = item, rest ->
          {s, [item], cell(g, s, rest)}
        end)

      cell(g, "inputHead", tail)
    end)
  end

  defp collect(w, c, acc) do
    case get(w.g, c) do
      nil ->
        {Enum.reverse(acc), c}

      {s, [item], next} ->
        if boundary(w, s), do: {Enum.reverse(acc), c}, else: collect(w, next, [item | acc])
    end
  end

  defp chunk(w, {s, xs, next}) do
    {items, rest} = collect(w, next, xs)
    {cell(w.g, s <> "-leaf", {:leaf, s, items}), rest}
  end

  defp build(w, c, l, parent, stop) do
    g = w.g

    case get(g, c) do
      nil ->
        {l, stop}

      {s, _, _} = x ->
        h = level(s)

        if h > parent do
          {l, c}
        else
          {a, rest} = chunk(w, x)
          {r, t} = memo(g, s <> "-rec1", {rest, a, h, stop}, fn -> build(w, rest, a, h, stop) end)
          f = cell(g, s <> "-binary", {:fork, s, l, r})
          memo(g, s <> "-rec2", {t, f, parent, stop}, fn -> build(w, t, f, parent, stop) end)
        end
    end
  end

  defp input_tree(w, head) do
    g = w.g

    within(g, "inputTree", fn ->
      if x = get(g, head) do
        stop = cell(g, "(nilList)", nil)
        {l, c} = chunk(w, x)
        elem(build(w, c, l, :infinity, stop), 0)
      end
    end)
  end

  # Instrumentation counters have no allocation edges.
  defp bump(w, name, n) do
    total = :ets.update_counter(w.counters, name, n, {name, 0})
    poke(w.g, cell_at(w.g, name), total)
  end

  defp append(_, nil, b), do: b

  defp append(w, {s, xs, next} = a, b) do
    {s, xs, thunk(w.g, s, {a, b}, fn -> append(w, force(w.g, next), b) end)}
  end

  # Keep the source chunk and its remaining suffix in each cursor.
  defp cursor(nil), do: nil
  defp cursor({_, xs, _} = c), do: {c, xs}
  defp advance(g, {{_, _, next}, [_]}), do: cursor(force(g, next))
  defp advance(_, {c, [_ | rest]}), do: {c, rest}
  defp left?(nil, _), do: false
  defp left?(_, nil), do: true
  defp left?({_, [{_, a} | _]}, {_, [{_, b} | _]}), do: a <= b
  defp finish(_, [], _), do: nil

  defp finish(_w, acc, next) do
    xs = Enum.reverse(acc)
    {elem(hd(xs), 0), xs, next}
  end

  defp merge(w, nil, nil, acc) do
    if acc != [], do: bump(w, "chunkMerged", length(acc))
    finish(w, acc, w.stop)
  end

  defp merge(w, a, b, acc) do
    left = left?(a, b)
    {_, [{s, _} = e | _]} = if left, do: a, else: b

    cond do
      acc != [] and boundary(w, s) ->
        bump(w, "chunkMerged", length(acc))
        finish(w, acc, thunk(w.g, s, {a, b}, fn -> merge(w, a, b, []) end))

      left ->
        merge(w, advance(w.g, a), b, [e | acc])

      true ->
        merge(w, a, advance(w.g, b), [e | acc])
    end
  end

  defp reduce_up(w, t) do
    g = w.g

    case get(g, t) do
      {:leaf, s, xs} when w.sort ->
        memo(g, "chunkSort(#{s})", xs, fn ->
          bump(w, "chunkElements", length(xs))
          bump(w, "chunks", 1)
          {s, Enum.sort_by(xs, &elem(&1, 1)), w.stop}
        end)

      {:leaf, s, xs} ->
        {s, xs, w.stop}

      {:fork, s, l, r} = node ->
        memo(g, s, node, fn ->
          a = reduce_up(w, l)
          b = reduce_up(w, r)

          if w.sort do
            within(g, "cmerge(#{s})", fn -> merge(w, cursor(a), cursor(b), []) end)
          else
            within(g, "append(#{s})", fn -> append(w, a, b) end)
          end
        end)
    end
  end

  defp leaf(g, {s, xs, _}), do: cell(g, s <> "-oelement", {:leaf, s, xs})
  defp grow(_, nil, l, _), do: {l, nil}

  defp grow(g, {s, _, next} = x, l, parent) do
    h = level(s)

    if h > parent do
      {l, x}
    else
      a = leaf(g, x)
      {r, rest} = memo(g, s <> "-orec1", {x, a, h}, fn -> grow(g, force(g, next), a, h) end)
      f = cell(g, s <> "-obinary", {:fork, s, l, r})
      memo(g, s <> "-orec2", {rest, f, parent}, fn -> grow(g, rest, f, parent) end)
    end
  end

  defp output(w, tree, root) do
    g = w.g

    within(g, "outputTree", fn ->
      t = if root, do: get(g, root), else: force(g, tree)

      if t do
        {_, _, next} = x = reduce_up(w, t)
        elem(grow(g, force(g, next), leaf(g, x), :infinity), 0)
      end
    end)
  end

  defp values(_, nil), do: []

  defp values(g, t) do
    case peek(g, t) do
      {:leaf, _, xs} -> Enum.map(xs, &elem(&1, 1))
      {:fork, _, l, r} -> values(g, l) ++ values(g, r)
    end
  end

  defp first(g, t) do
    case get(g, t) do
      {:leaf, _, xs} -> xs
      {:fork, _, l, _} -> first(g, l)
    end
  end

  defp join(g, l, r, tail) do
    a = get(g, l)
    b = get(g, r)

    cond do
      elem(a, 0) == :leaf and elem(b, 0) == :leaf ->
        put(g, l, put_elem(a, 2, elem(a, 2) ++ tail))
        l

      elem(a, 0) == :fork and (elem(b, 0) == :leaf or level(elem(a, 1)) >= level(elem(b, 1))) ->
        put(g, l, put_elem(a, 3, join(g, elem(a, 3), r, tail)))
        l

      true ->
        put(g, r, put_elem(b, 2, join(g, l, elem(b, 2), tail)))
        r
    end
  end

  defp replace(g, root, [], sub), do: put(g, root, sub)

  defp replace(g, _, [{parent, node, index} | _], sub),
    do: put(g, parent, put_elem(node, index, sub))

  defp edit(g, root, t, path, s, v) do
    case get(g, t) do
      {:leaf, name, xs} when v != "remove" ->
        put(g, t, {:leaf, name, List.keyreplace(xs, s, 0, {s, v})})

      {:leaf, name, xs} when name != s ->
        put(g, t, {:leaf, name, List.keydelete(xs, s, 0)})

      {:leaf, _, [_, {name, _} | _] = xs} ->
        sub = within(g, "inputTree", fn -> cell(g, name <> "-leaf", {:leaf, name, tl(xs)}) end)
        replace(g, root, path, sub)

      {:leaf, _, [_]} ->
        case path do
          [] -> replace(g, root, [], nil)
          [{_, node, _} | rest] -> replace(g, root, rest, elem(node, 3))
        end

      {:fork, ^s, l, r} when v == "remove" ->
        replace(g, root, path, join(g, l, r, tl(first(g, r))))

      {:fork, name, _, _} = node ->
        index = if String.to_integer(s) < String.to_integer(name), do: 2, else: 3
        edit(g, root, elem(node, index), [{t, node, index} | path], s, v)
    end
  end

  defp at(_, head, -1), do: head
  defp at(g, _, i), do: cell_at(g, "inputList(#{i + 1})")

  def run(g, %{"mode" => mode, "n" => n} = ex) do
    counters = :ets.new(:counters, [:private])

    try do
      head = input_list(g, n, ex["seed"])
      stop = thunk(g, "(nilChunks)", :nil_chunks, fn -> nil end)

      w = %{
        g: g,
        k: ex["k"],
        sort: String.starts_with?(mode, "sort-"),
        stop: stop,
        counters: counters
      }

      tree = thunk(g, "InTree", head, fn -> input_tree(w, head) end)

      root =
        timed(g, "inputTree", fn ->
          t = force(g, tree)
          if String.ends_with?(mode, "tree"), do: cell(g, "treeRoot", t)
        end)

      out = thunk(g, "OutTree", {tree, root}, fn -> output(w, tree, root) end)

      observe = fn span ->
        emit(values(g, timed(g, span, fn -> force(g, out) end)))
      end

      observe.("outputTree")
      prev = Map.new(0..(n - 1), &{&1, &1 - 1})
      next = Map.new(0..(n - 1), &{&1, &1 + 1})

      Enum.reduce(ex["edits"], {prev, next}, fn [p, v], {prev, next} ->
        timed(g, "edit", fn ->
          cond do
            root ->
              edit(g, root, get(g, root), [], Integer.to_string(p + 1), v)

            v == "remove" ->
              put(g, at(g, head, prev[p]), get(g, at(g, head, p)))

            true ->
              s = Integer.to_string(p + 1)
              put(g, at(g, head, prev[p]), {s, [{s, v}], at(g, head, p)})
          end
        end)

        observe.("repair")

        if v == "remove",
          do: {Map.put(prev, next[p], prev[p]), Map.put(next, prev[p], next[p])},
          else: {prev, next}
      end)
    after
      :ets.delete(counters)
    end
  end
end
