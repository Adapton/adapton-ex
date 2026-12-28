defmodule Settled do
  import Adapton

  def task(g, tasks, [op | args]) do
    demand = fn x -> force(g, Map.fetch!(tasks, x)) end

    case [op | args] do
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

  def run(g, [plan, output, mode]) do
    Enum.reduce(File.stream!(plan), %{}, fn line, tasks ->
      case String.split(line) do
        ["cell", x | vs] ->
          cell(g, x, Enum.map(vs, &String.to_integer/1))
          tasks

        ["task", x | args] ->
          Map.put(tasks, x, thunk(g, x, args, fn -> task(g, tasks, args) end))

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
