defmodule ExBacktester.DataTest do
  use ExUnit.Case, async: true

  alias ExBacktester.Bar
  alias ExBacktester.Data.{CSV, Tiingo}

  @tmp Path.join(System.tmp_dir!(), "ex_backtester_data_test")

  setup do
    File.mkdir_p!(@tmp)
    on_exit(fn -> File.rm_rf!(@tmp) end)
    :ok
  end

  # The shape of Tiingo's /tiingo/daily/<ticker>/prices response (fields trimmed
  # to the ones we read, plus raw close to show they differ). Around AAPL's 4:1
  # split on 2020-08-31: raw close drops ~75%, adjusted close does not.
  @tiingo_body """
  [
    {"date": "2020-08-31T00:00:00.000Z", "close": 129.04, "adjOpen": 125.5, "adjHigh": 128.7,
     "adjLow": 123.2, "adjClose": 126.9, "adjVolume": 225702700, "splitFactor": 4.0},
    {"date": "2020-08-28T00:00:00.000Z", "close": 499.23, "adjOpen": 123.6, "adjHigh": 124.2,
     "adjLow": 121.9, "adjClose": 122.7, "adjVolume": 187629916, "splitFactor": 1.0}
  ]
  """

  describe "Tiingo.parse/2" do
    test "uses adjusted prices, oldest bar first" do
      {:ok, [first, second]} = Tiingo.parse(@tiingo_body, "AAPL")

      assert first == %Bar{
               ticker: "AAPL",
               date: ~D[2020-08-28],
               open: 123.6,
               high: 124.2,
               low: 121.9,
               close: 122.7,
               volume: 187_629_916
             }

      assert second.date == ~D[2020-08-31]
      # no fake -75% day at the split
      assert_in_delta second.close / first.close, 1.03, 0.01
    end

    test "an empty range is an error, not an empty backtest" do
      assert {:error, msg} = Tiingo.parse("[]", "AAPL")
      assert msg =~ "no bars"
    end

    test "Tiingo's error object becomes the error message" do
      assert {:error, "Tiingo: Error: Ticker 'NOPE' not found"} =
               Tiingo.parse(~s({"detail": "Error: Ticker 'NOPE' not found"}), "NOPE")
    end

    test "a non-JSON body (e.g. an HTML error page) is an error" do
      assert {:error, msg} = Tiingo.parse("<html>busy</html>", "AAPL")
      assert msg =~ "not JSON"
    end
  end

  describe "Tiingo.url/2" do
    test "lower-cases the ticker, sends dates, never the token" do
      url = Tiingo.url("BRK-B", from: ~D[2020-01-01], to: ~D[2020-12-31])
      assert url == "https://api.tiingo.com/tiingo/daily/brk-b/prices?startDate=2020-01-01&endDate=2020-12-31"
      refute url =~ "token"
    end

    test "defaults to all history" do
      assert Tiingo.url("SPY") =~ "startDate=1970-01-01"
      refute Tiingo.url("SPY") =~ "endDate"
    end
  end

  describe "CSV" do
    test "dump! then load! round-trips the bars" do
      {:ok, bars} = Tiingo.parse(@tiingo_body, "AAPL")
      path = Path.join(@tmp, "aapl.csv")
      :ok = CSV.dump!(path, bars)

      assert CSV.load!(path, "AAPL") == bars
    end

    test "load! keeps only the requested range, bounds inclusive" do
      path = Path.join(@tmp, "days.csv")
      bars = for d <- 1..10, do: bar(Date.new!(2024, 1, d))
      :ok = CSV.dump!(path, bars)

      loaded = CSV.load!(path, "X", from: ~D[2024-01-03], to: ~D[2024-01-05])
      assert Enum.map(loaded, & &1.date) == [~D[2024-01-03], ~D[2024-01-04], ~D[2024-01-05]]

      assert length(CSV.load!(path, "X", from: ~D[2024-01-08])) == 3
      assert length(CSV.load!(path, "X", to: ~D[2024-01-02])) == 2
    end

    test "load! raises on a range with no bars" do
      path = Path.join(@tmp, "days.csv")
      :ok = CSV.dump!(path, [bar(~D[2024-01-02])])

      assert_raise ArgumentError, ~r/no bars between 2025-01-01 and end/, fn ->
        CSV.load!(path, "X", from: ~D[2025-01-01])
      end
    end

    test "load! rejects a file with another header, e.g. a raw Yahoo export" do
      path = Path.join(@tmp, "yahoo.csv")
      File.write!(path, "Date,Open,High,Low,Close,Adj Close,Volume\n2024-01-02,1,1,1,1,1,1\n")

      assert_raise ArgumentError, ~r/expected header/, fn -> CSV.load!(path, "X") end
    end

    test "the bundled sample still loads" do
      assert length(CSV.load!("priv/data/sample.csv", "SAMPLE")) > 0
    end
  end

  defp bar(date) do
    %Bar{ticker: "X", date: date, open: 1.0, high: 1.0, low: 1.0, close: 1.0, volume: 1}
  end
end
