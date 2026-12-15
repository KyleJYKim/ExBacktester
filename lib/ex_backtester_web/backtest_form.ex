defmodule ExBacktesterWeb.BacktestForm do
  @moduledoc """
  The rules of the backtest form, with no web code in it: which values are
  allowed, and what a valid form means ("the plan": what Run would do).

  A browser sends every form field as a **string**, e.g. `%{"fast" => "10"}`,
  and a user can type anything into it. So this module turns strings into
  typed values and collects an error message per bad field. Keeping it apart
  from the LiveView means it can be tested with plain ExUnit, and the LiveView
  only wires events to these functions.

  See ui/GUIDE.md, step 2.
  """

  alias ExBacktester.Data.CSV
  alias ExBacktester.Strategy.{SmaCrossover, MeanReversion}

  @data_dir "priv/data"

  @doc "Tickers with a data file in priv/data, e.g. `[\"AAPL\", \"SAMPLE\"]`."
  def tickers do
    Path.join(@data_dir, "*.csv")
    |> Path.wildcard()
    |> Enum.map(&(&1 |> Path.basename(".csv") |> String.upcase()))
    |> Enum.sort()
  end

  @doc "The data file for a ticker (the same place `mix data.fetch` writes)."
  def path(ticker), do: Path.join(@data_dir, String.downcase(ticker) <> ".csv")

  @doc "Every bar date in a ticker's file, oldest first."
  def dates(ticker), do: path(ticker) |> CSV.load!(ticker) |> Enum.map(& &1.date)

  @doc "The form's starting values, as the strings a browser would send."
  def defaults(ticker) do
    %{
      "ticker" => ticker,
      "from" => "",
      "to" => "",
      "qty" => "100",
      "sma" => "true",
      "fast" => "10",
      "slow" => "30",
      "meanrev" => "true",
      "window" => "20",
      "entry" => "2.0"
    }
  end

  @doc """
  Check the form. `dates` are the ticker's bar dates (from `dates/1`).

  Returns `{plan, errors}`: `errors` maps a field name to a message, and `plan`
  is `nil` unless there are no errors. A plan is

      %{ticker, from, to, bars, qty, strategies: [{:sma, fast, slow} | {:meanrev, window, entry}], notes}

  `notes` are warnings that do not block a run (e.g. "too few bars to trade").
  """
  def validate(params, tickers, dates) do
    {values, errors} =
      {%{}, %{}}
      |> check("ticker", fn -> one_of(params["ticker"], tickers) end)
      |> check("from", fn -> date_or_blank(params["from"]) end)
      |> check("to", fn -> date_or_blank(params["to"]) end)
      |> check("qty", fn -> int(params["qty"], 1, 100_000) end)
      |> check("fast", fn -> int(params["fast"], 1, 500) end)
      |> check("slow", fn -> int(params["slow"], 2, 500) end)
      |> check("window", fn -> int(params["window"], 2, 500) end)
      |> check("entry", fn -> float(params["entry"], 0.1, 10.0) end)

    sma? = params["sma"] == "true"
    meanrev? = params["meanrev"] == "true"

    # Rules that compare two fields, checked only once each field is valid on its own.
    errors =
      errors
      |> add_if(
        sma? and ok?(values, ["fast", "slow"]) and values["fast"] >= values["slow"],
        "slow",
        "must be larger than fast (#{values["fast"]})"
      )
      |> add_if(not sma? and not meanrev?, "strategies", "pick at least one strategy")

    {from, to, bars} = window(values, dates)
    {first, last} = if dates == [], do: {nil, nil}, else: {hd(dates), List.last(dates)}

    # Say what is wrong with the field the user actually typed in: a blank `to`
    # means "the last bar", so "from is past the data" is the useful message there.
    errors =
      if ok?(values, ["from", "to"]) and first do
        errors
        |> add_if(after?(values["from"], last), "from", "is after the file's last bar (#{last})")
        |> add_if(after?(first, values["to"]), "to", "is before the file's first bar (#{first})")
        |> add_if(after?(values["from"], values["to"]), "to", "must be on or after from")
        |> add_if(bars == 0, "to", "no bars in this range")
      else
        errors
      end

    if errors == %{} do
      strategies =
        if(sma?, do: [{:sma, values["fast"], values["slow"]}], else: []) ++
          if(meanrev?, do: [{:meanrev, values["window"], values["entry"]}], else: [])

      plan = %{
        ticker: values["ticker"],
        from: from,
        to: to,
        bars: bars,
        qty: values["qty"],
        strategies: strategies,
        # new rule
        notes: notes(strategies, bars) ++ qty_notes(values["qty"])
      }

      {plan, errors}
    else
      {nil, errors}
    end
  end

  @doc """
  The strategy specs `Runner.backtest/4` takes, for a plan.

  The names are fixed atoms (`:sma`, `:meanrev`), not built from the numbers like
  `mix backtest` does (`:sma_10_30`): atoms are never garbage-collected, so a page
  must not create a new one for every value someone types.
  """
  def specs(plan) do
    Enum.map(plan.strategies, fn
      {:sma, fast, slow} ->
        {SmaCrossover, [name: :sma, ticker: plan.ticker, fast: fast, slow: slow, qty: plan.qty]}

      {:meanrev, window, entry} ->
        {MeanReversion,
         [
           name: :meanrev,
           ticker: plan.ticker,
           window: window,
           entry: entry,
           exit: 0.0,
           qty: plan.qty
         ]}
    end)
  end

  @doc "The options `Runner.backtest/4` takes, for a plan."
  def run_opts(plan), do: [from: plan.from, to: plan.to, benchmark_qty: plan.qty]

  # ── window ─────────────────────────────────────────────────

  # A blank date means "the file's first/last bar".
  defp window(values, []), do: {values["from"], values["to"], 0}

  defp window(values, dates) do
    from = values["from"] || hd(dates)
    to = values["to"] || List.last(dates)
    bars = Enum.count(dates, &(Date.compare(&1, from) != :lt and Date.compare(&1, to) != :gt))
    {from, to, bars}
  end

  # Strategies start with empty rolling windows at `from` (see `mix help backtest`).
  defp notes(strategies, bars) do
    Enum.flat_map(strategies, fn
      {:sma, _fast, slow} when bars <= slow ->
        [
          "SMA needs more than #{slow} bars before its first signal; the range has #{bars}, so it will not trade."
        ]

      {:meanrev, window, _} when bars < window ->
        [
          "Mean reversion needs at least #{window} bars; the range has #{bars}, so it will not trade."
        ]

      _ ->
        []
    end)
  end

  defp qty_notes(qty) when qty > 1_000,
    do: ["#{qty} shares per order is large; orders may be rejected for lack of cash."]

  defp qty_notes(_qty), do: []

  # ── field checks: each returns {:ok, value} or {:error, message} ──

  defp check({values, errors}, field, fun) do
    case fun.() do
      {:ok, value} -> {Map.put(values, field, value), errors}
      {:error, msg} -> {values, Map.put(errors, field, msg)}
    end
  end

  defp ok?(values, fields), do: Enum.all?(fields, &Map.has_key?(values, &1))

  # Is date a after date b? False when either is blank.
  defp after?(%Date{} = a, %Date{} = b), do: Date.compare(a, b) == :gt
  defp after?(_a, _b), do: false

  defp add_if(errors, true, field, msg), do: Map.put_new(errors, field, msg)
  defp add_if(errors, _, _field, _msg), do: errors

  defp one_of(value, allowed) do
    if value in allowed, do: {:ok, value}, else: {:error, "no data file for #{inspect(value)}"}
  end

  defp date_or_blank(blank) when blank in [nil, ""], do: {:ok, nil}

  defp date_or_blank(s) do
    case Date.from_iso8601(s) do
      {:ok, date} -> {:ok, date}
      {:error, _} -> {:error, "must be a date, YYYY-MM-DD"}
    end
  end

  defp int(s, min, max) do
    case Integer.parse(to_string(s)) do
      {n, ""} when n >= min and n <= max -> {:ok, n}
      {_n, ""} -> {:error, "must be between #{min} and #{max}"}
      _ -> {:error, "must be a whole number"}
    end
  end

  defp float(s, min, max) do
    case Float.parse(to_string(s)) do
      {x, ""} when x >= min and x <= max -> {:ok, x}
      {_x, ""} -> {:error, "must be between #{min} and #{max}"}
      _ -> {:error, "must be a number"}
    end
  end
end
