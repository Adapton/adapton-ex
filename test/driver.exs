defmodule Names do
  import Bitwise
  @mask 0xFFFFFFFFFFFFFFFF
  defp rot(x, n), do: (x <<< n ||| x >>> (64 - n)) &&& @mask

  defp mix({a, b, c, d}) do
    a = a + b &&& @mask
    b = bxor(rot(b, 13), a)
    a = rot(a, 32)
    c = c + d &&& @mask
    d = bxor(rot(d, 16), c)
    a = a + d &&& @mask
    d = bxor(rot(d, 21), a)
    c = c + b &&& @mask
    b = bxor(rot(b, 17), c)
    {a, b, rot(c, 32), d}
  end

  # SipHash-1-3 with the consensus key and little endian block order.
  def hash(s) do
    n = byte_size(s)
    data = <<s::binary, 0::size(8 * (7 - rem(n, 8))), n::8>>
    init = {0x736F6D6570736575, 0x646F72616E646F6D, 0x6C7967656E657261, 0x7465646279746573}

    {a, b, c, d} =
      for <<m::little-64 <- data>>, reduce: init do
        {a, b, c, d} ->
          {a, b, c, d} = mix({a, b, c, bxor(d, m)})
          {bxor(a, m), b, c, d}
      end

    {a, b, c, d} = mix(mix(mix({a, b, bxor(c, 255), d})))
    bxor(bxor(a, b), bxor(c, d))
  end

  defp zeros(n) when rem(n, 2) == 1, do: 0
  defp zeros(n), do: 1 + zeros(n >>> 1)

  def level(s) do
    h = hash(s)
    Enum.sum(for i <- 0..3, do: zeros((h >>> (16 * i) &&& 65535) ||| 65536) <<< (6 * i))
  end

  def emit(xs), do: IO.puts("OUT " <> JSON.encode!(xs))
end

defmodule Checker do
  import Adapton
  import Names
  import Bitwise

  defp empty(g, path, 0), do: cell(g, "ctx(#{path})", %{})

  defp empty(g, path, n) do
    r = empty(g, path <> "1", n - 1)
    cell(g, "ctx(#{path})", {empty(g, path <> "0", n - 1), r})
  end

  defp insert(g, c, x, ty, path \\ "/") do
    value =
      case get(g, c) do
        {l, r} ->
          if (hash(x) >>> (byte_size(path) - 1) &&& 1) == 1 do
            {l, insert(g, r, x, ty, path <> "1")}
          else
            {insert(g, l, x, ty, path <> "0"), r}
          end

        bucket ->
          Map.put(bucket, x, ty)
      end

    cell(g, "ctx-#{x}(#{path})", value)
  end

  defp lookup(g, c, x, depth) do
    h = hash(x)

    bucket =
      Enum.reduce(0..(depth - 1)//1, c, fn i, cur ->
        bit = h >>> i &&& 1
        get_at(g, cur, if(bit == 1, do: "right", else: "left"), &elem(&1, bit))
      end)

    get_at(g, bucket, "key " <> x, &Map.get(&1, x, 3))
  end

  defp dest(g, x), do: cell_at(g, "defs(def-#{x}-value)")
  defp errors(g, x), do: cell_at(g, "errors(#{x})")

  defp infer(g, c, {l, r}, depth) do
    {0, Enum.count([l, r], fn x -> is_binary(x) and lookup(g, c, x, depth) != 0 end)}
  end

  defp infer(_, _, e, _), do: {if(is_float(e), do: 1, else: 0), 0}

  defp make(g, [{name, _, _} | _] = steps, depth) do
    s = "def-" <> name

    t =
      thunk(g, "defs(#{s}-step)", steps, fn ->
        Enum.each(steps, fn {x, e, before} ->
          prev = get(g, before)
          {ty, n} = memo(g, "check-" <> x, {prev, e}, fn -> infer(g, prev, e, depth) end)
          put(g, errors(g, x), n)
          put(g, dest(g, x), insert(g, prev, x, ty))
        end)
      end)

    {s, t}
  end

  defp tree(_, []), do: nil

  defp tree(g, items) do
    {s, t} = chosen = Enum.max_by(items, fn {s, _} -> level(s) end)
    {a, [_ | b]} = Enum.split_while(items, &(&1 != chosen))
    l = tree(g, a)
    r = tree(g, b)

    thunk(g, "defs(#{s}-node)", {l, t, r}, fn ->
      if l, do: force(g, l)
      force(g, t)
      if r, do: force(g, r)
      :ok
    end)
  end

  def run(g, %{"shape" => "small", "n" => n, "k" => k, "edits" => edits}) do
    depth = if n == 1, do: 0, else: byte_size(Integer.to_string(n - 1, 2))
    init = cell(g, "defs(init)", empty(g, "/", depth))

    steps =
      Enum.flat_map(0..(n - 1), fn i ->
        a = "a#{i}"
        b = "b#{i - 1}"

        [
          {a, i, if(i == 0, do: init, else: dest(g, b))},
          {"b#{i}", {a, if(i == 0, do: 0, else: b)}, dest(g, a)}
        ]
      end)

    chunks =
      Enum.reduce(steps, [], fn {x, _, _} = step, acc ->
        if acc == [] or level("def-" <> x) >= k * 262_144,
          do: [[step] | acc],
          else: [[step | hd(acc)] | tl(acc)]
      end)
      |> Enum.reverse()
      |> Enum.map(&Enum.reverse/1)

    root = tree(g, Enum.map(chunks, &make(g, &1, depth)))
    last = dest(g, "b#{n - 1}")

    observe = fn ->
      force(g, root)
      get(g, last)
      ctx = get(g, last)
      emit(for {x, _, _} <- steps, do: 100 * lookup(g, ctx, x, depth) + get(g, errors(g, x)))
    end

    observe.()

    Enum.reduce(edits, chunks, fn [i, op], chunks ->
      x = "a#{i}"

      e =
        case op do
          "same" -> {i, 1000}
          "new" -> 1.5
          "orig" -> i
        end

      updated =
        Enum.map(chunks, fn chunk ->
          case List.keyfind(chunk, x, 0) do
            nil ->
              chunk

            {_, _, before} ->
              next = List.keyreplace(chunk, x, 0, {x, e, before})
              make(g, next, depth)
              next
          end
        end)

      observe.()
      updated
    end)
  end
end

Code.require_file("trees.exs", __DIR__)
[spec, path] = System.argv()
ex = JSON.decode!(spec)

Adapton.with_graph([history: true], fn g ->
  case ex["kind"] do
    "typecheck" -> Checker.run(g, ex)
    "listtree" -> Trees.run(g, ex)
  end

  File.write!(path, JSON.encode_to_iodata!(Adapton.history(g)))
end)
