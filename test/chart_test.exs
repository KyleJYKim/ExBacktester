defmodule ExBacktesterWeb.ChartTest do
  use ExUnit.Case, async: true

  alias ExBacktesterWeb.Chart

  test "a scale maps the domain onto the range, and SVG's y is flipped by swapping the range" do
    x = Chart.scale({0, 10}, {50, 150})
    assert x.(0) == 50 and x.(5) == 100 and x.(10) == 150

    # Bottom of a 300px plot is y = 300: low values must land there.
    y = Chart.scale({100, 200}, {300, 0})
    assert y.(100) == 300 and y.(200) == 0
  end

  test "nice ticks are round numbers that cover the data" do
    assert {[95_000.0, 100_000.0, 105_000.0, 110_000.0, 115_000.0], 95_000.0, 115_000.0} =
             Chart.nice_ticks(97_312, 111_778, 4)

    {ticks, lo, hi} = Chart.nice_ticks(0.1, 345.9)
    assert lo <= 0.1 and hi >= 345.9
    assert Enum.all?(ticks, &(&1 == Float.round(&1)))

    # A flat series still gets an axis.
    assert {[_ | _], lo, hi} = Chart.nice_ticks(100_000, 100_000)
    assert lo < 100_000 and hi > 100_000
  end

  test "date ticks fall on year starts for long spans, month starts for short ones" do
    # 2020-01-01 .. 2023-12-31 (2020 is a leap year, so 1,460 days).
    years = Enum.map(0..(365 * 4), &Date.add(~D[2020-01-01], &1))
    assert Enum.map(Chart.date_ticks(years), &elem(&1, 1)) == ~w(2020 2021 2022 2023)

    # Starting mid-year: the partial first year gets no tick.
    mid = Enum.map(0..(365 * 3), &Date.add(~D[2020-06-15], &1))
    assert hd(Chart.date_ticks(mid)) |> elem(1) == "2021"

    months = Enum.map(0..120, &Date.add(~D[2024-01-01], &1))
    assert Enum.map(Chart.date_ticks(months), &elem(&1, 1)) == ["Jan 2024", "Feb 2024", "Mar 2024", "Apr 2024"]
  end

  test "log ticks: 1-2-5 steps, thinned to powers of ten over many decades" do
    assert {[50.0, 100.0, 200.0, 500.0], 50.0, 500.0} = Chart.log_ticks(56.1, 345.9)

    {ticks, lo, hi} = Chart.log_ticks(0.04, 345.9)
    assert lo <= 0.04 and hi >= 345.9
    assert length(ticks) <= 8
    assert Enum.map(ticks, &Float.round(&1, 2)) == [0.01, 0.1, 1.0, 10.0, 100.0, 1000.0]
  end

  test "date ticks are thinned to the maximum" do
    decades = Enum.map(0..(365 * 40), &Date.add(~D[1981-01-01], &1))
    assert length(Chart.date_ticks(decades, 8)) <= 8
  end

  test "decimate keeps every spike, the ends, and time order" do
    values = for i <- 0..9_999, do: if(i == 4_321, do: 1_000.0, else: :math.sin(i / 50))
    points = Chart.decimate(values, 600)

    assert length(points) <= 610
    assert hd(points) == {0, hd(values)}
    assert List.last(points) == {9_999, List.last(values)}
    assert {4_321, 1_000.0} in points
    assert points == Enum.sort_by(points, &elem(&1, 0))
  end

  test "short series are not decimated" do
    assert Chart.decimate([1.0, 2.0, 3.0]) == [{0, 1.0}, {1, 2.0}, {2, 3.0}]
  end

  test "sample_indices spreads evenly and keeps the last bar" do
    idx = Chart.sample_indices(11_586, 600)
    assert hd(idx) == 0 and List.last(idx) == 11_585
    assert length(idx) <= 601
  end

  test "path and money formatting" do
    assert Chart.path([{0, 10}, {5.25, 2}]) == "M0.0,10.0L5.3,2.0"
    assert Enum.map([0.25, 120.4, 9_500, 106_401.42, 1_234_567], &Chart.money/1) ==
             ["$0.25", "$120", "$9,500", "$106.4K", "$1.2M"]
    assert Chart.money(100_000) == "$100K"
    assert Chart.money(0.0) == "$0"
  end
end

defmodule ExBacktesterWeb.ChartsTest do
  # Builds charts from a real backtest of the sample file.
  use ExUnit.Case, async: false

  alias ExBacktester.Runner
  alias ExBacktesterWeb.{BacktestForm, Charts}

  setup_all do
    {plan, %{}} = BacktestForm.validate(BacktestForm.defaults("SAMPLE"), ["SAMPLE"], BacktestForm.dates("SAMPLE"))
    data = Runner.backtest(BacktestForm.path("SAMPLE"), "SAMPLE", BacktestForm.specs(plan), BacktestForm.run_opts(plan))
    %{data: data, charts: Charts.build(%{plan: plan, data: data})}
  end

  test "equity: one line per strategy plus the baseline, colors fixed per strategy", %{charts: c} do
    assert length(c.equity.lines) == 3
    assert Enum.map(c.equity.legend, & &1.label) == ["SMA 10/30", "Mean rev 20", "Buy & hold"]
    assert Enum.map(c.equity.legend, & &1.color) == ["#257de0", "#f47230", "#00b894"]
    assert c.equity.ref.label == "Starting cash"
  end

  test "price: one marker per fill", %{charts: c, data: data} do
    fills = data.results |> Enum.map(& &1.trades) |> Enum.sum()
    assert fills > 0
    assert length(c.price.markers) == fills
  end

  test "every point lies inside the plot", %{charts: c} do
    for chart <- [c.equity, c.price], line <- chart.lines do
      coords =
        Regex.scan(~r/(-?[\d.]+),(-?[\d.]+)/, line.d)
        |> Enum.map(fn [_, x, y] -> {String.to_float(x), String.to_float(y)} end)

      assert Enum.all?(coords, fn {x, y} ->
               x >= chart.plot.x0 - 0.1 and x <= chart.plot.x1 + 0.1 and
                 y >= chart.plot.y0 - 0.1 and y <= chart.plot.y1 + 0.1
             end)
    end
  end

  test "every fill marker stays inside the plot", %{charts: c} do
    for m <- c.price.markers do
      ys =
        Regex.scan(~r/,(-?[\d.]+)/, m.points)
        |> Enum.map(fn [_, y] -> String.to_float(y) end)

      assert Enum.all?(ys, &(&1 >= c.price.plot.y0 and &1 <= c.price.plot.y1))
    end
  end

  test "hover data lines up: one date and one value per series for every x", %{charts: c, data: data} do
    hover = JSON.decode!(c.equity.hover)
    n = length(hover["xs"])
    assert n == length(data.bars)
    assert length(hover["dates"]) == n
    assert Enum.all?(hover["series"], &(length(&1["values"]) == n))

    price = JSON.decode!(c.price.hover)
    events = price["events"] |> Map.values() |> List.flatten()
    assert length(events) == length(c.price.markers)
  end
end
