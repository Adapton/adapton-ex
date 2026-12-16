defmodule Benchmark do
  import Adapton
  defp merge(_, _, 0), do: []
  defp merge([], b, k), do: Enum.take(b, k)
  defp merge(a, [], k), do: Enum.take(a, k)
  defp merge([x | xs], [y | _] = b, k) when x <= y, do: [x | merge(xs, b, k - 1)]
  defp merge(a, [y | ys], k), do: [y | merge(a, ys, k - 1)]

  defp build(g, cells, i, l, r, _cap) when l + 1 == r do
    x = elem(cells, l)
    thunk(g, "t#{i}", x, fn -> Enum.sort(get(g, x)) end)
  end

  defp build(g, cells, i, l, r, cap) do
    mid = div(l + r, 2)
    a = build(g, cells, i * 2, l, mid, cap)
    b = build(g, cells, i * 2 + 1, mid, r, cap)
    thunk(g, "t#{i}", {a, b, cap}, fn -> merge(force(g, a), force(g, b), cap) end)
  end

  defp run(xs, edits, 0) do
    [xs | Enum.scan(edits, xs, fn {i, x}, bs -> List.replace_at(bs, i, x) end)]
    |> Enum.map(fn bs -> Enum.sort(Enum.concat(bs)) end)
  end

  defp run(xs, edits, cap) do
    with_graph(fn g ->
      cells = Enum.with_index(xs, fn x, i -> cell(g, "x#{i}", x) end) |> List.to_tuple()
      root = build(g, cells, 1, 0, tuple_size(cells), cap)
      first = force(g, root)

      [
        first
        | Enum.map(edits, fn {i, x} ->
            put(g, elem(cells, i), x)
            force(g, root)
          end)
      ]
    end)
  end

  def trial([n, s, m, rot]) do
    {raw, _} =
      Enum.map_reduce(1..n, s, fn _, seed ->
        v = rem(seed * 48271, 2_147_483_647)
        {v, v}
      end)

    xs = Enum.chunk_every(raw, 256)

    edits =
      for i <- 0..(m - 1)//1 do
        p = rem(11 + 37 * i, length(xs))
        {p, [-i - 1 | tl(Enum.at(xs, p))]}
      end

    caps = [0, 256, div(n, 10), n]

    samples =
      Map.new(0..3, fn i ->
        cap = Enum.at(caps, rem(i + rot, 4))
        t = System.monotonic_time(:nanosecond)
        rows = run(xs, edits, cap)
        {cap, {System.monotonic_time(:nanosecond) - t, rows}}
      end)

    for cap <- tl(caps) do
      expected = Enum.map(elem(samples[0], 1), &Enum.take(&1, cap))
      unless elem(samples[cap], 1) == expected, do: raise("wrong prefix")
    end

    IO.puts(Enum.map_join(caps, " ", &elem(samples[&1], 0)))
  end
end

for line <- IO.stream(:stdio, :line),
    do: line |> String.split() |> Enum.map(&String.to_integer/1) |> Benchmark.trial()
