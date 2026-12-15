defmodule ExBacktesterWeb.BacktestLive do
  @moduledoc """
  Step 2: the backtest form as a LiveView.

  A LiveView is a process on the server, one per open browser tab. It holds the
  page's state in `socket.assigns` and has three jobs:

    * `mount/3`        — set the starting state when the page opens;
    * `handle_event/3` — change the state when the browser reports something
                         (here: any form field changed, or Run was pressed);
    * `render/1`       — turn the state into HTML.

  After every event LiveView calls `render/1` again, works out which parts of
  the HTML changed, and sends only those over the websocket. You never write
  code to "update the page": you change the state, and the page follows.

  See ui/GUIDE.md, step 2.
  """

  use Phoenix.LiveView

  alias ExBacktester.Runner
  alias ExBacktesterWeb.BacktestForm, as: Form
  alias ExBacktesterWeb.Charts
  import ExBacktesterWeb.Charts, only: [time_chart: 1]

  # ── 1. mount: the starting state ────────────────────────────

  @impl true
  def mount(_params, _session, socket) do
    tickers = Form.tickers()
    ticker = if "AAPL" in tickers, do: "AAPL", else: hd(tickers)

    socket =
      socket
      |> assign(tickers: tickers, events: 0, last_change: nil, message: nil)
      # Step 3: the run. `running` while a backtest is in flight; `result` holds
      # the last one, together with the plan it ran (`result.plan`).
      |> assign(running: false, result: nil, run_error: nil, charts: nil)
      |> load_ticker(ticker)
      |> update_form(Form.defaults(ticker))

    {:ok, socket}
  end

  # ── 2. handle_event: the browser reports something ─────────

  # Any field changed (`phx-change` on the form). The browser sends the whole
  # form, plus `_target`: the name of the field that changed.
  @impl true
  def handle_event("change", %{"bt" => params} = all, socket) do
    socket =
      socket
      |> assign(events: socket.assigns.events + 1, last_change: Enum.join(all["_target"] || [], "."))
      |> assign(message: nil)
      |> maybe_load_ticker(params["ticker"])
      |> update_form(params)

    {:noreply, socket}
  end

  # Run pressed (`phx-submit`), with a valid plan and nothing running: start the
  # backtest in a separate process and return at once. This LiveView stays free
  # to handle events and re-render ("Running…") while the backtest works.
  def handle_event("run", _params, %{assigns: %{plan: plan, running: false}} = socket) when plan != nil do
    # Copy what the task needs into local variables first. The function below runs
    # in another process, and anything it mentions is copied there: writing
    # `socket.assigns.plan` inside it would copy the whole socket.
    path = Form.path(plan.ticker)
    specs = Form.specs(plan)
    opts = Form.run_opts(plan)

    socket =
      socket
      |> assign(events: socket.assigns.events + 1, last_change: "Run button")
      |> assign(running: true, run_error: nil, message: nil)
      |> start_async(:backtest, fn ->
        {micros, data} = :timer.tc(fn -> Runner.backtest(path, plan.ticker, specs, opts) end)
        %{plan: plan, data: data, ms: div(micros, 1000)}
      end)

    {:noreply, socket}
  end

  # Run pressed while the form is invalid or a run is in flight. The button is
  # disabled then, but the server never relies on the browser for that.
  def handle_event("run", _params, socket) do
    message =
      if socket.assigns.running, do: "A backtest is already running.", else: "Fix the fields marked in red first."

    {:noreply, assign(socket, events: socket.assigns.events + 1, last_change: "Run button", message: message)}
  end

  # ── 2b. handle_async: the background work reports back ─────
  #
  # `start_async` ran the function in a Task. When it finishes, LiveView calls
  # this with `{:ok, value}`, or `{:exit, reason}` if it crashed. A crash there
  # ends only the task: this process, and so the page, carries on.

  @impl true
  def handle_async(:backtest, {:ok, result}, socket) do
    # Chart geometry is computed once here, not in render/1: render runs on every
    # keystroke in the form, and the charts only change when a new result arrives.
    {:noreply, assign(socket, running: false, result: result, charts: Charts.build(result))}
  end

  def handle_async(:backtest, {:exit, reason}, socket) do
    {:noreply, assign(socket, running: false, run_error: run_error(reason))}
  end

  defp run_error({%{__exception__: true} = e, _stacktrace}), do: Exception.message(e)
  defp run_error(reason), do: inspect(reason)

  # ── state helpers ───────────────────────────────────────────

  # Load a ticker's bar dates once, not on every keystroke.
  defp maybe_load_ticker(socket, ticker) do
    if ticker != socket.assigns.ticker and ticker in socket.assigns.tickers,
      do: load_ticker(socket, ticker),
      else: socket
  end

  defp load_ticker(socket, ticker) do
    assign(socket, ticker: ticker, dates: Form.dates(ticker))
  end

  defp update_form(socket, params) do
    {plan, errors} = Form.validate(params, socket.assigns.tickers, socket.assigns.dates)
    assign(socket, params: params, errors: errors, plan: plan)
  end

  # ── 3. render: state → HTML ─────────────────────────────────
  #
  # `~H` is HEEx: HTML with Elixir inside. `{@x}` inserts `socket.assigns.x`;
  # `:if={...}` shows a tag only when true; `:for={...}` repeats it.

  @impl true
  def render(assigns) do
    ~H"""
    <main>
      <h1>ExBacktester</h1>
      <p class="lede">Pick data and strategies, then Run. The form checks itself as you type.</p>

      <div :if={@message} class="flash">{@message}</div>

      <div class="grid">
        <form id="backtest" class="card" phx-change="change" phx-submit="run">
          <fieldset>
            <legend>Data</legend>
            <div class="row">
              <div class="field">
                <label for="bt_ticker">Ticker</label>
                <select id="bt_ticker" name="bt[ticker]">
                  <option :for={t <- @tickers} value={t} selected={t == @params["ticker"]}>{t}</option>
                </select>
              </div>
              <.field name="from" label="From" type="date" params={@params} errors={@errors}
                min={first(@dates)} max={last(@dates)} />
              <.field name="to" label="To" type="date" params={@params} errors={@errors}
                min={first(@dates)} max={last(@dates)} />
            </div>
            <p class="muted">
              {@ticker} file: {first(@dates)} to {last(@dates)}, {length(@dates)} bars.
              Leave a date blank for the file's first or last bar.
            </p>
          </fieldset>

          <fieldset>
            <legend><.toggle name="sma" label="SMA crossover" params={@params} /></legend>
            <div class="row">
              <.field name="fast" label="Fast window (bars)" type="number" params={@params} errors={@errors} />
              <.field name="slow" label="Slow window (bars)" type="number" params={@params} errors={@errors} />
            </div>
          </fieldset>

          <fieldset>
            <legend><.toggle name="meanrev" label="Mean reversion" params={@params} /></legend>
            <div class="row">
              <.field name="window" label="Lookback (bars)" type="number" params={@params} errors={@errors} />
              <.field name="entry" label="Entry z-score" type="number" step="0.1" params={@params} errors={@errors} />
            </div>
          </fieldset>

          <div class="row">
            <.field name="qty" label="Shares per order" type="number" params={@params} errors={@errors} />
          </div>

          <p :if={@errors["strategies"]} class="error">{@errors["strategies"]}</p>
          <button type="submit" disabled={is_nil(@plan) or @running}>
            {if @running, do: "Running…", else: "Run backtest"}
          </button>
        </form>

        <section style="display: grid; gap: 20px">
          <div class="card">
            <h2>What Run will do</h2>
            <%= if @plan do %>
              <dl>
                <dt>Data</dt>
                <dd>{@plan.ticker}, {@plan.from} to {@plan.to}</dd>
                <dt>Bars</dt>
                <dd>{@plan.bars}</dd>
                <dt>Strategies</dt>
                <dd><div :for={s <- @plan.strategies}>{describe(s)}</div></dd>
                <dt>Each order</dt>
                <dd>{@plan.qty} shares</dd>
                <dt>Baseline</dt>
                <dd>buy and hold {@plan.qty} shares</dd>
              </dl>
              <p :for={n <- @plan.notes} class="note">{n}</p>
            <% else %>
              <p class="error">{map_size(@errors)} field(s) to fix.</p>
            <% end %>
          </div>

          <div class="card">
            <h2>Server state (for learning)</h2>
            <dl>
              <dt>Connected</dt>
              <dd>{connected?(@socket)}</dd>
              <dt>Events</dt>
              <dd>{@events}</dd>
              <dt>Last change</dt>
              <dd>{@last_change || "none yet"}</dd>
            </dl>
            <p class="muted">The form's values, as this LiveView process holds them:</p>
            <pre>{inspect(Map.drop(@params, ["ticker"]), pretty: true)}</pre>
          </div>
        </section>
      </div>

      <.results :if={@result || @run_error} result={@result} charts={@charts} run_error={@run_error}
        stale={@result && @result.plan != @plan} />
    </main>
    """
  end

  # ── the results card (step 3) ───────────────────────────────

  attr :result, :map, required: true
  attr :charts, :map, required: true
  attr :run_error, :string, required: true
  attr :stale, :boolean, required: true

  defp results(assigns) do
    ~H"""
    <section class="card" style="margin-top: 20px">
      <p :if={@run_error} class="error">The backtest failed: {@run_error}</p>

      <%= if @result do %>
        <h2>
          Results: {@result.plan.ticker}, {@result.plan.from} to {@result.plan.to},
          {@result.plan.bars} bars
          <span class="muted">(ran in {@result.ms} ms)</span>
        </h2>
        <p :if={@stale} class="note">
          These results are for the settings of the last run. The form has changed since; press Run to update.
        </p>

        <.time_chart chart={@charts.equity} />
        <.time_chart chart={@charts.price} />

        <table>
          <thead>
            <tr>
              <th>Strategy</th>
              <th class="num">Trades</th>
              <th class="num">Final equity</th>
              <th class="num">Return</th>
              <th class="num">vs buy &amp; hold</th>
              <th class="num">Sharpe</th>
              <th class="num">Max drawdown</th>
            </tr>
          </thead>
          <tbody>
            <tr :for={r <- @result.data.results}>
              <td>{label(r, @result.plan)}</td>
              <td class="num">{r.trades}</td>
              <td class="num">{money(r.final_equity)}</td>
              <td class="num">{pct(r.total_return)}</td>
              <td class="num">{versus(r, @result.data.benchmark)}</td>
              <td class="num">{num(r.sharpe)}</td>
              <td class="num">{pct(r.max_drawdown)}</td>
            </tr>
          </tbody>
          <%!-- List.wrap: nil -> [] (no row), a result -> [result] (one row) --%>
          <tbody :for={b <- List.wrap(@result.data.benchmark)} class="baseline">
            <tr>
              <td>{label(b, @result.plan)}</td>
              <td class="num">{b.trades}</td>
              <td class="num">{money(b.final_equity)}</td>
              <td class="num">{pct(b.total_return)}</td>
              <td class="num muted">baseline</td>
              <td class="num">{num(b.sharpe)}</td>
              <td class="num">{pct(b.max_drawdown)}</td>
            </tr>
          </tbody>
        </table>
        <p class="muted">
          Each strategy starts with {money(ExBacktester.Broker.starting_cash())} and pays a
          {pct(ExBacktester.Broker.fee_rate())} fee on every fill. "vs buy &amp; hold" is the
          difference in return, in percentage points.
        </p>

        <h2 style="margin-top: 18px">Fills</h2>
        <details :for={r <- @result.data.results}>
          <summary>{label(r, @result.plan)}: {r.trades} fills</summary>
          <table class="fills">
            <thead>
              <tr><th>Date</th><th>Side</th><th class="num">Shares</th><th class="num">Price</th><th class="num">Fee</th></tr>
            </thead>
            <tbody>
              <tr :for={f <- r.fills}>
                <td>{f.date}</td>
                <td class={"side-#{f.side}"}>{f.side}</td>
                <td class="num">{f.qty}</td>
                <td class="num">{money(f.price)}</td>
                <td class="num">{money(f.fee)}</td>
              </tr>
            </tbody>
          </table>
        </details>
      <% end %>
    </section>
    """
  end

  # ── function components: reusable pieces of HTML ────────────
  #
  # `<.field name="fast" .../>` in the template calls `field/1` below.
  # `attr` declares what it accepts; `:global` passes extra HTML attributes
  # (min, max, step) through to the <input>.

  attr :name, :string, required: true
  attr :label, :string, required: true
  attr :type, :string, default: "text"
  attr :params, :map, required: true
  attr :errors, :map, required: true
  attr :rest, :global, include: ~w(min max step)

  defp field(assigns) do
    ~H"""
    <div class="field">
      <label for={"bt_#{@name}"}>{@label}</label>
      <input id={"bt_#{@name}"} name={"bt[#{@name}]"} type={@type} value={@params[@name]}
        phx-debounce="300"
        aria-invalid={to_string(Map.has_key?(@errors, @name))} {@rest} />
      <span :if={@errors[@name]} class="error">{@errors[@name]}</span>
    </div>
    """
  end

  attr :name, :string, required: true
  attr :label, :string, required: true
  attr :params, :map, required: true

  # An unchecked checkbox sends nothing at all, so a hidden "false" goes first;
  # when the box is checked, its "true" comes later and wins.
  defp toggle(assigns) do
    ~H"""
    <label class="check">
      <input type="hidden" name={"bt[#{@name}]"} value="false" />
      <input type="checkbox" name={"bt[#{@name}]"} value="true" checked={@params[@name] == "true"} />
      {@label}
    </label>
    """
  end

  # ── small formatting helpers ────────────────────────────────

  defp first([]), do: nil
  defp first(dates), do: hd(dates)
  defp last([]), do: nil
  defp last(dates), do: List.last(dates)

  defp label(%{name: :buy_hold, shares: shares}, _plan), do: "Buy and hold (#{shares} shares)"

  defp label(%{name: name}, plan) do
    plan.strategies |> Enum.find(&(elem(&1, 0) == name)) |> describe()
  end

  defp versus(_r, nil), do: ""

  defp versus(r, benchmark) do
    points = (r.total_return - benchmark.total_return) * 100
    sign = if points >= 0, do: "+", else: "−"
    "#{sign}#{:erlang.float_to_binary(abs(points), decimals: 2)} pts"
  end

  defp money(x), do: :erlang.float_to_binary(x * 1.0, decimals: 2)
  defp num(x), do: :erlang.float_to_binary(x * 1.0, decimals: 2)
  defp pct(x), do: :erlang.float_to_binary(x * 100.0, decimals: 2) <> "%"

  defp describe({:sma, fast, slow}), do: "SMA crossover, #{fast} / #{slow} bars"
  defp describe({:meanrev, window, entry}), do: "Mean reversion, #{window} bars, entry at z = -#{entry}"
end
