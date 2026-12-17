defmodule Portable do
  import Adapton

  def trial(dir) do
    lines = File.stream!(Path.join(dir, "program")) |> Enum.map(&String.split/1)
    bodies = for ["B", id, result | ops] <- lines, into: %{}, do: {id, {result, ops}}

    with_graph([history: true], fn g ->
      exec = fn id -> execute(g, bodies, id) end

      File.open!(Path.join(dir, "elixir.out"), [:write], fn out ->
        Enum.each(lines, fn
          ["B" | _] ->
            :ok

          ["I", id] ->
            exec.(id)

          ["T", name, id] ->
            thunk(g, name, id, fn -> exec.(id) end)

          ["D" | ids] ->
            row = Enum.flat_map(ids, fn id -> values(exec.(id)) end)
            IO.puts(out, ["OUT ", JSON.encode_to_iodata!(row)])
        end)
      end)

      File.write!(Path.join(dir, "elixir.json"), JSON.encode_to_iodata!(history(g)))
    end)
  end

  defp values(0), do: []
  defp values({x, rest}), do: [x | values(rest)]

  defp execute(g, bodies, id) do
    {result, ops} = Map.fetch!(bodies, id)
    Map.fetch!(run(g, bodies, ops, %{}), result)
  end

  defp run(_, _, [], regs), do: regs

  defp run(g, bodies, ops, r) do
    {v, rest} =
      case ops do
        ["N", n | xs] ->
          {String.to_integer(n), xs}

        ["P", a, b | xs] ->
          {{Map.fetch!(r, a), Map.fetch!(r, b)}, xs}

        ["F", a | xs] ->
          {elem(Map.fetch!(r, a), 0), xs}

        ["S", a | xs] ->
          {elem(Map.fetch!(r, a), 1), xs}

        ["A", a, b | xs] ->
          {Map.fetch!(r, a) + Map.fetch!(r, b), xs}

        ["C", a, b, x, y | xs] ->
          {Map.fetch!(r, if(Map.fetch!(r, a) == Map.fetch!(r, b), do: x, else: y)), xs}

        ["R", name | xs] ->
          {cell_at(g, name), xs}

        ["G", a | xs] ->
          {get(g, Map.fetch!(r, a)), xs}

        ["W", name, a | xs] ->
          {cell(g, name, Map.fetch!(r, a)), xs}

        ["Q", name | xs] ->
          {force(g, %Adapton.Thunk{graph: g, name: name}), xs}

        ["M", name, id | xs] ->
          {memo(g, name, id, fn -> execute(g, bodies, id) end), xs}
      end

    run(g, bodies, rest, Map.put(r, Integer.to_string(map_size(r)), v))
  end
end

Enum.each(System.argv(), &Portable.trial/1)
