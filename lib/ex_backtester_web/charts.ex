defmodule ExBacktesterWeb.Charts do
  @moduledoc """
  The two result charts, drawn as SVG by Elixir.

    * **Equity**: each strategy's account value per bar, the buy-and-hold
      baseline, and a hairline at the starting cash.
    * **Price**: the close per bar, with every fill marked ▲ buy / ▼ sell in the
      color of the strategy that made it.

  `build/1` does all the arithmetic once, when a result arrives, and stores
  plain numbers and strings; `time_chart/1` only places them in SVG tags.
  The hover crosshair is the one piece that runs in the browser: see the
  `Crosshair` hook in `ExBacktesterWeb.Layouts`.

  Colors follow the entity, never its position: SMA is always slot 1 (blue),
  mean reversion slot 2 (orange), buy and hold slot 3 (aqua), whichever are on
  screen. The price is context, not a series to compare, so it is gray ink.

  See ui/GUIDE.md, step 4.
  """

  use Phoenix.Component

  alias ExBacktesterWeb.Chart

  # The SVG's own coordinate system (its viewBox). The browser scales the whole
  # drawing to the page width, so these are units, not screen pixels.
  @w 960
  @h 300
  @margin %{left: 64, right: 150, top: 14, bottom: 30}

  @colors %{sma: "#257de0", meanrev: "#f47230", buy_hold: "#00b894", price: "#666666"}

  def colors, do: @colors

  # ── build: result → chart geometry ──────────────────────────

  @doc "Both charts for a run result (`%{plan, data}` from `BacktestLive`)."
  def build(%{plan: plan, data: data}) do
    dates = Enum.map(data.bars, & &1.date)
    %{equity: equity(plan, data, dates), price: price(plan, data, dates)}
  end

  defp equity(plan, data, dates) do
    strategies =
      Enum.map(data.results, fn r ->
        %{label: short(r.name, plan), color: @colors[r.name], values: r.equity}
      end)

    baseline =
      for b <- List.wrap(data.benchmark),
          do: %{label: "Buy & hold", color: @colors.buy_hold, values: b.equity}

    series = strategies ++ baseline

    geometry("equity-chart", dates, series, [], %{value: ExBacktester.Broker.starting_cash(), label: "Starting cash"})
    |> Map.put(:legend, Enum.map(series, &%{kind: :line, label: &1.label, color: &1.color}))
    |> Map.put(:title, "Account value per strategy")
  end

  defp price(plan, data, dates) do
    index = dates |> Enum.with_index() |> Map.new()

    markers =
      for r <- data.results, f <- r.fills do
        %{
          index: Map.fetch!(index, f.date),
          value: f.price,
          side: f.side,
          color: @colors[r.name],
          text: "#{short(r.name, plan)} #{f.side} #{f.qty} @ #{Chart.money(f.price)} on #{f.date}"
        }
      end

    closes = Enum.map(data.bars, & &1.close)

    legend =
      [%{kind: :line, label: "Close", color: @colors.price}] ++
        Enum.map(data.results, &%{kind: :marker, label: short(&1.name, plan) <> " fills", color: @colors[&1.name]})

    # Log scale when the price spans more than 20x: see Chart.log_ticks/3.
    {lo, hi} = Enum.min_max(closes)
    log? = lo > 0 and hi / lo > 20
    scale_note = if log?, do: ", log scale", else: ""

    geometry("price-chart", dates, [%{label: "Close", color: @colors.price, values: closes}], markers, nil, log?)
    |> Map.put(:legend, legend)
    |> Map.put(:title, "#{plan.ticker} close, with each fill (▲ buy, ▼ sell)#{scale_note}")
  end

  defp short(:sma, plan), do: plan.strategies |> List.keyfind(:sma, 0) |> then(fn {_, f, s} -> "SMA #{f}/#{s}" end)
  defp short(:meanrev, plan), do: plan.strategies |> List.keyfind(:meanrev, 0) |> then(fn {_, w, _} -> "Mean rev #{w}" end)

  # Everything both charts share: scales, axes, paths, end labels, markers, hover data.
  defp geometry(id, dates, series, markers, ref, log? \\ false) do
    n = length(dates)
    %{left: ml, right: mr, top: mt, bottom: mb} = @margin

    all_values = Enum.flat_map(series, & &1.values) ++ if(ref, do: [ref.value], else: [])
    {min_v, max_v} = Enum.min_max(all_values)
    x = Chart.scale({0, max(n - 1, 1)}, {ml, @w - mr})

    {y_ticks, y} =
      if log? do
        {ticks, lo, hi} = Chart.log_ticks(min_v, max_v)
        linear = Chart.scale({:math.log10(lo), :math.log10(hi)}, {@h - mb, mt})
        {ticks, fn v -> linear.(:math.log10(v)) end}
      else
        {ticks, lo, hi} = Chart.nice_ticks(min_v, max_v, 5)
        {ticks, Chart.scale({lo, hi}, {@h - mb, mt})}
      end

    lines =
      Enum.map(series, fn s ->
        last = List.last(s.values)

        %{
          color: s.color,
          d: s.values |> Chart.decimate() |> Enum.map(fn {i, v} -> {x.(i), y.(v)} end) |> Chart.path(),
          end_x: x.(n - 1),
          end_y: y.(last),
          end_text: "#{s.label} #{Chart.money(last)}"
        }
      end)

    %{
      id: id,
      w: @w,
      h: @h,
      plot: %{x0: ml, x1: @w - mr, y0: mt, y1: @h - mb},
      y_ticks: Enum.map(y_ticks, &%{y: y.(&1), label: Chart.money(&1)}),
      x_ticks: Enum.map(Chart.date_ticks(dates), fn {i, label} -> %{x: x.(i), label: label} end),
      ref: ref && %{y: y.(ref.value), label: ref.label},
      lines: place_end_labels(lines),
      markers: Enum.map(markers, &marker(&1, x, y, {mt, @h - mb})),
      hover: hover_json(dates, series, markers, x)
    }
  end

  # Labels at the right end of each line. When two would overlap, the lower one
  # is dropped rather than nudged away from its line: the legend and the hover
  # tooltip still name it.
  defp place_end_labels(lines) do
    {placed, _} =
      lines
      |> Enum.sort_by(& &1.end_y)
      |> Enum.map_reduce(nil, fn line, last_y ->
        show? = is_nil(last_y) or line.end_y - last_y >= 15
        {Map.put(line, :show_label?, show?), if(show?, do: line.end_y, else: last_y)}
      end)

    placed
  end

  # A triangle beside the price: ▲ under the line for a buy, ▼ over it for a sell.
  # Near the plot's bottom (top) edge it moves to the other side of the line so it
  # stays inside the plot; the shape, not the side, says buy or sell.
  defp marker(m, x, y, {top, bottom}) do
    {px, py} = {x.(m.index), y.(m.value)}
    below? = if m.side == :buy, do: py + 15 <= bottom, else: py - 15 < top
    {near, far} = if below?, do: {py + 6, py + 15}, else: {py - 6, py - 15}

    points =
      case m.side do
        # ▲: apex at the top
        :buy -> [{px, min(near, far)}, {px - 5.5, max(near, far)}, {px + 5.5, max(near, far)}]
        # ▼: apex at the bottom
        :sell -> [{px, max(near, far)}, {px - 5.5, min(near, far)}, {px + 5.5, min(near, far)}]
      end

    %{points: Enum.map_join(points, " ", fn {a, b} -> "#{Chart.r(a)},#{Chart.r(b)}" end), color: m.color, text: m.text}
  end

  # What the browser's Crosshair hook needs: x positions of ~600 evenly spaced
  # bars, their dates, each series' value there, and the fills nearest each.
  defp hover_json(dates, series, markers, x) do
    n = length(dates)
    sample = Chart.sample_indices(n)
    step = max(1, ceil(n / 600))
    dates_t = List.to_tuple(dates)
    last_k = length(sample) - 1

    events =
      markers
      |> Enum.group_by(&min(round(&1.index / step), last_k), & &1.text)
      |> Map.new(fn {k, texts} -> {Integer.to_string(k), texts} end)

    JSON.encode!(%{
      w: @w,
      xs: Enum.map(sample, &Float.round(x.(&1) * 1.0, 1)),
      dates: Enum.map(sample, &Date.to_iso8601(elem(dates_t, &1))),
      series:
        Enum.map(series, fn s ->
          values_t = List.to_tuple(s.values)
          %{label: s.label, color: s.color, values: Enum.map(sample, &Float.round(elem(values_t, &1) * 1.0, 2))}
        end),
      events: events
    })
  end

  # ── time_chart: geometry → SVG ──────────────────────────────

  attr :chart, :map, required: true

  def time_chart(assigns) do
    ~H"""
    <figure class="chart">
      <figcaption>{@chart.title}</figcaption>
      <ul class="legend">
        <li :for={item <- @chart.legend}>
          <span :if={item.kind == :line} class="key-line" style={"border-color: #{item.color}"}></span>
          <svg :if={item.kind == :marker} width="22" height="12" aria-hidden="true">
            <polygon points="5,1 0.5,11 9.5,11" fill={item.color} />
            <polygon points="17,11 12.5,1 21.5,1" fill={item.color} />
          </svg>
          {item.label}
        </li>
      </ul>

      <%!-- phx-hook: the browser-side JavaScript in Layouts runs on this element.
            It needs a unique id, and reads the hover data from data-hover. --%>
      <div id={@chart.id} class="plot" phx-hook="Crosshair" data-hover={@chart.hover}
        tabindex="0" aria-label={"#{@chart.title}. Hover or use the arrow keys to read values."}>
        <svg viewBox={"0 0 #{@chart.w} #{@chart.h}"} role="img" aria-label={@chart.title}>
          <g class="grid">
            <line :for={t <- @chart.y_ticks} x1={@chart.plot.x0} x2={@chart.plot.x1} y1={t.y} y2={t.y} />
          </g>
          <line class="axis" x1={@chart.plot.x0} x2={@chart.plot.x1} y1={@chart.plot.y1} y2={@chart.plot.y1} />
          <text :for={t <- @chart.y_ticks} class="tick" x={@chart.plot.x0 - 8} y={t.y} dy="0.32em" text-anchor="end">
            {t.label}
          </text>
          <text :for={t <- @chart.x_ticks} class="tick" x={t.x} y={@chart.plot.y1 + 18} text-anchor="middle">
            {t.label}
          </text>

          <g :if={@chart.ref}>
            <line class="ref" x1={@chart.plot.x0} x2={@chart.plot.x1} y1={@chart.ref.y} y2={@chart.ref.y} />
            <%!-- At the right end, under the line: every curve starts on this line at the left. --%>
            <text class="tick" x={@chart.plot.x1 - 4} y={@chart.ref.y + 15} text-anchor="end">{@chart.ref.label}</text>
          </g>

          <path :for={l <- @chart.lines} d={l.d} fill="none" stroke={l.color} stroke-width="2"
            stroke-linejoin="round" stroke-linecap="round" />

          <polygon :for={m <- @chart.markers} points={m.points} fill={m.color} stroke="#fff" stroke-width="1.5">
            <title>{m.text}</title>
          </polygon>

          <g :for={l <- @chart.lines}>
            <circle cx={l.end_x} cy={l.end_y} r="4" fill={l.color} stroke="#fff" stroke-width="2" />
            <text :if={l.show_label?} class="end-label" x={l.end_x + 10} y={l.end_y} dy="0.32em">{l.end_text}</text>
          </g>

          <line class="xhair" y1={@chart.plot.y0} y2={@chart.plot.y1} x1="0" x2="0" visibility="hidden" />
        </svg>
        <div class="tip" hidden></div>
      </div>
    </figure>
    """
  end
end
