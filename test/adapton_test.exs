defmodule AdaptonTest do
  use ExUnit.Case, async: true
  import Adapton

  test "a quiet sibling retains only its current reader" do
    with_graph(fn g ->
      x = cell(g, "x", 0)
      y = cell(g, "y", 0)
      total = thunk(g, "sum", {x, y}, fn -> get(g, x) + get(g, y) end)
      root = thunk(g, "root", total, fn -> force(g, total) end)
      assert force(g, root) == 0

      for i <- 1..100 do
        put(g, x, rem(i, 2))
        assert force(g, root) == rem(i, 2)
        lists = for {{:readers, _}, ids} <- :ets.tab2list(g), do: ids
        assert Enum.sum(Enum.map(lists, &length/1)) == 3
      end

      put(g, y, 7)
      assert force(g, root) == 7
    end)
  end

  test "graph records are isolated and released even on exceptions" do
    with_graph(fn outer ->
      x = cell(outer, "x", [1])
      before = Process.get_keys() |> MapSet.new()

      assert_raise RuntimeError, "stop", fn ->
        with_graph(fn inner ->
          y = cell(inner, "x", [2])
          t = thunk(inner, "read", y, fn -> get(inner, y) end)
          assert force(inner, t) == [2]
          assert get(outer, x) == [1]
          raise "stop"
        end)
      end

      assert MapSet.new(Process.get_keys()) == before
      assert get(outer, x) == [1]
    end)
  end

  test "projected reads and repair" do
    for logging <- [false, true] do
      with_graph([history: logging], fn g ->
        x = cell(g, "x", {2, 0})
        odd = thunk(g, "odd", x, fn -> rem(get_at(g, x, "first", &elem(&1, 0)), 2) == 1 end)
        view = thunk(g, "view", odd, fn -> force(g, odd) end)
        refute force(g, view)

        for {value, want, n} <- [{{2, 1}, false, 0}, {{4, 1}, false, 1}, {{5, 1}, true, 3}] do
          put(g, x, value)
          assert force(g, view) == want
          assert Enum.at(counts(g), 4) == n
        end
      end)
    end
  end

  test "graph lifetime and isolation" do
    g =
      with_graph(fn g ->
        x = cell(g, "x", 1)

        with_graph(fn other ->
          assert_raise FunctionClauseError, fn -> get(other, x) end
        end)

        assert Task.await(Task.async(fn -> assert_raise ArgumentError, fn -> get(g, x) end end))
        g
      end)

    assert :ets.info(g) == :undefined
  end

  test "a failed evaluation detaches projected reads" do
    with_graph(fn g ->
      x = cell(g, "x", 1)

      t =
        thunk(g, "fail", x, fn ->
          get_at(g, x, "read", fn v ->
            send(self(), {:read, v})
            v
          end)

          raise "interrupted"
        end)

      assert_raise RuntimeError, "interrupted", fn -> force(g, t) end
      assert_received {:read, 1}
      put(g, x, 2)
      refute_received {:read, 2}
    end)
  end

  test "a branch change removes the obsolete read" do
    with_graph(fn g ->
      flag = cell(g, "flag", true)
      a = cell(g, "a", 1)
      b = cell(g, "b", 2)
      t = thunk(g, "choose", {flag, a, b}, fn -> get(g, if(get(g, flag), do: a, else: b)) end)
      assert force(g, t) == 1
      put(g, flag, false)
      assert force(g, t) == 2
      put(g, a, 10)
      assert force(g, t) == 2
      assert Enum.at(counts(g), 4) == 1
      put(g, b, 3)
      assert force(g, t) == 3
    end)
  end

  test "reject conflicting writes" do
    with_graph(fn g ->
      assert_raise ArgumentError, "conflicting writes", fn ->
        memo(g, "bad", 0, fn ->
          cell(g, "x", 1)
          cell(g, "x", 2)
        end)
      end
    end)
  end
end
