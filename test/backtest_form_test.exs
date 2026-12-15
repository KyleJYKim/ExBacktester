defmodule ExBacktesterWeb.BacktestFormTest do
  use ExUnit.Case, async: true

  alias ExBacktesterWeb.BacktestForm, as: Form

  @tickers ["AAPL", "SAMPLE"]
  @dates Enum.map(0..99, &Date.add(~D[2024-01-01], &1))

  defp validate(changes),
    do: Form.validate(Map.merge(Form.defaults("SAMPLE"), changes), @tickers, @dates)

  test "the defaults are a valid plan over the whole file" do
    {plan, errors} = validate(%{})
    assert errors == %{}
    assert plan.from == ~D[2024-01-01] and plan.to == ~D[2024-04-09]
    assert plan.bars == 100
    assert plan.strategies == [{:sma, 10, 30}, {:meanrev, 20, 2.0}]
  end

  test "a date range counts only the bars inside it" do
    {plan, _} = validate(%{"from" => "2024-01-11", "to" => "2024-01-20"})
    assert plan.bars == 10
  end

  test "each bad field gets its own message, and there is no plan" do
    {plan, errors} = validate(%{"fast" => "ten", "entry" => "99", "from" => "2024-13-01"})
    assert plan == nil
    assert errors["fast"] == "must be a whole number"
    assert errors["entry"] == "must be between 0.1 and 10.0"
    assert errors["from"] =~ "YYYY-MM-DD"
  end

  test "rules across fields" do
    assert {nil, %{"slow" => _}} = validate(%{"fast" => "30", "slow" => "10"})

    assert {nil, %{"to" => "must be on or after from"}} =
             validate(%{"from" => "2024-02-01", "to" => "2024-01-01"})

    assert {nil, %{"from" => "is after the file's last bar (2024-04-09)"}} =
             validate(%{"from" => "2030-01-01"})

    assert {nil, %{"to" => "is before the file's first bar (2024-01-01)"}} =
             validate(%{"to" => "2020-01-01"})

    assert {nil, %{"strategies" => _}} = validate(%{"sma" => "false", "meanrev" => "false"})
  end

  test "an unchecked strategy's fields are not compared" do
    {plan, errors} = validate(%{"sma" => "false", "fast" => "30", "slow" => "10"})
    assert errors == %{}
    assert plan.strategies == [{:meanrev, 20, 2.0}]
  end

  test "a ticker without a data file is rejected (it becomes a file path)" do
    assert {nil, %{"ticker" => _}} = validate(%{"ticker" => "../../etc/passwd"})
  end

  test "a plan becomes Runner arguments, with fixed strategy names" do
    {plan, _} = validate(%{"fast" => "5", "slow" => "20", "qty" => "7", "from" => "2024-01-11"})

    assert [{ExBacktester.Strategy.SmaCrossover, sma}, {ExBacktester.Strategy.MeanReversion, mr}] =
             Form.specs(plan)

    assert sma[:name] == :sma and sma[:fast] == 5 and sma[:slow] == 20 and sma[:qty] == 7
    assert mr[:name] == :meanrev and mr[:window] == 20 and mr[:entry] == 2.0

    assert Form.run_opts(plan) == [from: ~D[2024-01-11], to: ~D[2024-04-09], benchmark_qty: 7]
  end

  test "a range too short to trade is a note, not an error" do
    # 20 bars: enough for a 20-bar mean reversion, not for a 30-bar SMA.
    {plan, errors} = validate(%{"to" => "2024-01-20"})
    assert errors == %{}
    assert [sma_note] = plan.notes
    assert sma_note =~ "will not trade"

    {plan, _} = validate(%{"to" => "2024-01-19"})
    assert length(plan.notes) == 2
  end

  test "a qty above 1,000 is a note, not an error" do
    {plan, errors} = validate(%{"qty" => "1001"})
    assert errors == %{}
    assert Enum.any?(plan.notes, &(&1 =~ "lack of cash"))

    {plan, _} = validate(%{"qty" => "1000"})
    refute Enum.any?(plan.notes, &(&1 =~ "lack of cash"))
  end
end
