defmodule ExBacktesterWeb.BacktestLiveTest do
  # Phoenix.LiveViewTest plays the browser: it opens the page, sends the same
  # events a browser would (form change, submit) and reads the HTML that comes back.
  use ExUnit.Case, async: true

  import Phoenix.ConnTest
  import Phoenix.LiveViewTest

  @endpoint ExBacktesterWeb.Endpoint

  setup do
    {:ok, view, html} = live(build_conn(), "/")
    %{view: view, html: html}
  end

  test "the page opens with a valid plan", %{html: html} do
    assert html =~ "What Run will do"
    assert html =~ "SMA crossover, 10 / 30 bars"
  end

  test "a bad value shows its error and disables Run, a good one clears it", %{view: view} do
    html = view |> form("#backtest", bt: %{fast: "40"}) |> render_change()
    assert html =~ "must be larger than fast (40)"
    assert view |> element("button[type=submit][disabled]") |> has_element?()

    html = view |> form("#backtest", bt: %{fast: "5"}) |> render_change()
    refute html =~ "must be larger than fast"
    assert html =~ "SMA crossover, 5 / 30 bars"
    refute view |> element("button[type=submit][disabled]") |> has_element?()
  end

  test "the state panel counts events", %{view: view} do
    view |> form("#backtest", bt: %{qty: "50"}) |> render_change()
    html = view |> form("#backtest", bt: %{qty: "60"}) |> render_change()
    assert html =~ ~r{<dt>Events</dt>\s*<dd>2</dd>}
  end

  describe "Run" do
    # The committed sample file, so these tests do not need a fetched AAPL.
    setup %{view: view} do
      view |> form("#backtest", bt: %{ticker: "SAMPLE"}) |> render_change()
      :ok
    end

    test "shows Running… at once, then the results", %{view: view} do
      # render_submit returns the page right after handle_event: the backtest is
      # still running in its task.
      html = view |> form("#backtest") |> render_submit()
      assert html =~ "Running…"
      refute html =~ "Results:"

      # render_async waits for the task, then returns the page after handle_async.
      html = render_async(view)
      assert html =~ "Results: SAMPLE"
      assert html =~ "SMA crossover, 10 / 30 bars"
      assert html =~ "Buy and hold (100 shares)"
      assert html =~ "Run backtest"
      refute html =~ "Running…"

      # Step 4: both charts, each with the browser hook attached.
      assert view |> element("#equity-chart[phx-hook=Crosshair]") |> has_element?()
      assert view |> element("#price-chart[phx-hook=Crosshair]") |> has_element?()
      assert html =~ "Account value per strategy"
    end

    test "results match the Runner called directly", %{view: view} do
      view |> form("#backtest", bt: %{meanrev: "false"}) |> render_submit()
      html = render_async(view)

      %{results: [sma]} =
        ExBacktester.Runner.backtest("priv/data/sample.csv", "SAMPLE", [
          {ExBacktester.Strategy.SmaCrossover, [name: :sma, ticker: "SAMPLE", fast: 10, slow: 30, qty: 100]}
        ])

      assert html =~ :erlang.float_to_binary(sma.final_equity, decimals: 2)
      assert html =~ "#{sma.trades} fills"
    end

    test "changing the form after a run marks the results as stale", %{view: view} do
      view |> form("#backtest") |> render_submit()
      render_async(view)

      html = view |> form("#backtest", bt: %{fast: "12"}) |> render_change()
      assert html =~ "The form has changed since"
    end
  end
end
