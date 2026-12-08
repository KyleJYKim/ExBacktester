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

  test "Run says what comes next", %{view: view} do
    assert view |> form("#backtest") |> render_submit() =~ "arrives in step 3"
  end
end
