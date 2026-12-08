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

  alias ExBacktesterWeb.BacktestForm, as: Form

  # ── 1. mount: the starting state ────────────────────────────

  @impl true
  def mount(_params, _session, socket) do
    tickers = Form.tickers()
    ticker = if "AAPL" in tickers, do: "AAPL", else: hd(tickers)

    socket =
      socket
      |> assign(tickers: tickers, events: 0, last_change: nil, message: nil)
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

  # Run pressed (`phx-submit`). Running the backtest comes in step 3.
  def handle_event("run", _params, socket) do
    message =
      if socket.assigns.plan,
        do: "Running backtests arrives in step 3. The plan on the right is what it will run.",
        else: "Fix the fields marked in red first."

    {:noreply, assign(socket, events: socket.assigns.events + 1, last_change: "Run button", message: message)}
  end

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
      <p class="lede">Step 2: the form checks itself as you type. Nothing reloads.</p>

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
          <button type="submit" disabled={is_nil(@plan)}>Run backtest</button>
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
    </main>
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

  defp describe({:sma, fast, slow}), do: "SMA crossover, #{fast} / #{slow} bars"
  defp describe({:meanrev, window, entry}), do: "Mean reversion, #{window} bars, entry at z = -#{entry}"
end
