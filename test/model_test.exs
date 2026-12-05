defmodule ExBacktester.Bench.ModelTest do
  @moduledoc """
  Checks the queueing model against the course notes' worked examples and against laws MVA must satisfy at every population.
  """

  use ExUnit.Case, async: true

  alias ExBacktester.Bench.Model

  # Notes, Example 3.7: three stations, V2 = 1, V3 = 0.6, V4 = 0.5,
  # service times 3s, 4s, 3s, think time Z = 40s.
  @demands [3.0, 0.6*4.0, 0.5*3.0]  # 3.0 + 0.6*4.0 + 0.5*3.0 = 6.9
  @z 40.0

  test "knee matches notes Example 3.8 (N_opt = 15.63)" do
    assert_in_delta Model.knee(@demands, @z), 15.63, 0.01
  end

  test "bounds use D = sum of demands and D_b = max demand" do
    b1 = Model.bounds(1, @demands, @z)
    # light load: 1 / (6.9 + 40)
    assert_in_delta b1.x_upper, 1 / 46.9, 1.0e-9
    assert_in_delta b1.r_lower, 6.9, 1.0e-9

    b100 = Model.bounds(100, @demands, @z)
    # heavy load: 1 / D_b and N * D_b - Z
    assert_in_delta b100.x_upper, 1 / 3.0, 1.0e-9
    assert_in_delta b100.r_lower, 100 * 3.0 - 40.0, 1.0e-9
  end

  test "MVA with one job: no queueing, R = D and X = 1 / (D + Z)" do
    [row | _] = Model.mva(1, @demands, @z)
    assert_in_delta row.r, 6.9, 1.0e-9
    assert_in_delta row.x, 1 / 46.9, 1.0e-9
  end

  test "MVA stays inside the asymptotic bounds at every N" do
    for row <- Model.mva(60, @demands, @z) do
      b = Model.bounds(row.n, @demands, @z)
      assert row.x <= b.x_upper + 1.0e-9
      assert row.r >= b.r_lower - 1.0e-9
    end
  end

  test "MVA conserves jobs: queues plus thinkers equals N (Little's law)" do
    for row <- Model.mva(60, @demands, @z) do
      thinking = row.x * @z
      assert_in_delta Enum.sum(row.q) + thinking, row.n, 1.0e-6
    end
  end

  test "MVA throughput approaches the bottleneck ceiling 1 / D_b" do
    last = List.last(Model.mva(500, @demands, @z))
    assert_in_delta last.x, 1 / 3.0, 1.0e-3
    # and the bottleneck is the station that saturates
    assert_in_delta hd(last.u), 1.0, 1.0e-3
  end
end
