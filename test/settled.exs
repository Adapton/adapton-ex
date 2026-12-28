defmodule Settled do
  import Adapton

  def task(g, tasks, [op | args]) do
    demand = fn x -> force(g, Map.fetch!(tasks, x)) end

    case [op | args] do
      ["bad", tag] ->
        if get(g, cell_at(g, "guard")) == [0], do: raise("root-failure-" <> tag)
        [1]

      ["panel", x] ->
        demand.(x)
        get(g, cell_at(g, "published"))

      ["checker", size] ->
        Enum.reduce(0..(String.to_integer(size) - 1), [], fn j, codes ->
          tokens = get(g, cell_at(g, "d#{j}"))
          [{ty, errors}] = Enum.reduce(tokens, [], &step(&1, &2, codes))
          codes ++ [100 * ty + errors]
        end)

      ["leaf", x] ->
        get(g, cell_at(g, x))

      ["end", x] ->
        [String.to_integer(x)]

      ["first"] ->
        [hd(get(g, cell_at(g, "published")))]

      ["wrap", x] ->
        demand.(x)

      ["publish", x] ->
        xs = demand.(x)
        cell(g, "published", xs)
        xs

      ["observe", x, y] ->
        xs = demand.(x)
        demand.(y)
        xs

      ["range", x, a, b] ->
        Enum.filter(demand.(x), &(String.to_integer(a) <= &1 and &1 < String.to_integer(b)))

      ["gate", k, x, y] ->
        if get(g, cell_at(g, "present")) == [1] do
          demand.(x) ++ demand.(y)
        else
          [String.to_integer(k)]
        end

      ["join", x, y] ->
        demand.(x) ++ demand.(y)

      ["merge", x, y] ->
        Enum.sort(demand.(x) ++ demand.(y))
    end
  end

  defp err(true), do: 1
  defp err(false), do: 0

  defp step(t, stack, codes) when t > 0, do: [{div(Enum.at(codes, t - 1), 100), 0} | stack]
  defp step(t, stack, _) when t >= -2, do: [{-t - 1, 0} | stack]

  defp step(-5, [{b, eb}, {a, ea}, {c, ec} | rest], _) do
    [{a, ea + eb + ec + err(c != 2) + err(a != b)} | rest]
  end

  defp step(t, [{b, eb}, {a, ea} | rest], _) do
    [{if(t == -4, do: 2, else: 0), ea + eb + err(a != 0) + err(b != 0)} | rest]
  end

  def run(g, [plan, output, mode]) do
    gr = group(g)

    Enum.reduce(File.stream!(plan), %{}, fn line, tasks ->
      case String.split(line) do
        ["cell", x | vs] ->
          cell(g, x, Enum.map(vs, &String.to_integer/1))
          tasks

        ["task", x | args] ->
          Map.put(tasks, x, thunk(g, x, args, fn -> task(g, tasks, args) end))

        ["read", _] ->
          value(tasks.handle)
          tasks

        ["sample", _] ->
          IO.puts("SAMPLE " <> JSON.encode!(counts_v8(g)))
          tasks

        ["inspect", x] ->
          IO.puts("OUT " <> JSON.encode!(get(g, cell_at(g, x))))
          tasks

        ["observe", x] ->
          handle = observe(gr, Map.fetch!(tasks, x))
          checkpoint(g, Map.fetch!(tasks, x))
          Map.put(tasks, :handle, handle)

        ["release", _] ->
          release(tasks.handle)
          tasks

        ["batch", x] ->
          stabilize(gr)
          if x != "paused", do: checkpoint(g, Map.fetch!(tasks, x))
          tasks

        ["manual", x] ->
          force(g, Map.fetch!(tasks, x))
          checkpoint(g, Map.fetch!(tasks, x))
          tasks

        ["idle", _] ->
          tasks

        ["demand", x] ->
          root = Map.fetch!(tasks, x)
          IO.puts("OUT " <> JSON.encode!(force(g, root)))
          if mode == "on", do: checkpoint(g, root)
          IO.puts("COUNTS " <> JSON.encode!(counts_v8(g)))
          tasks
      end
    end)

    File.write!(output, JSON.encode_to_iodata!(history(g)))
  end
end

Adapton.with_graph([history: true], fn g -> Settled.run(g, System.argv()) end)
