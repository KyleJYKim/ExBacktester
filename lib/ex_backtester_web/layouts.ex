defmodule ExBacktesterWeb.Layouts do
  @moduledoc """
  The root layout: the HTML around every page (`<head>`, styles, scripts).
  A page's own content goes where `{@inner_content}` is.

  The `<script>` at the bottom is the only JavaScript we write. It opens the
  LiveView websocket to `/live`; from then on the LiveView library in the
  browser sends events up and patches the page with what comes back.

  See ui/GUIDE.md, step 2.
  """

  use Phoenix.Component

  def root(assigns) do
    ~H"""
    <!DOCTYPE html>
    <html lang="en">
      <head>
        <meta charset="utf-8" />
        <meta name="viewport" content="width=device-width, initial-scale=1" />
        <meta name="csrf-token" content={Phoenix.Controller.get_csrf_token()} />
        <title>ExBacktester</title>
        <style>
          <%= Phoenix.HTML.raw(css()) %>
        </style>
        <script defer src="/assets/phoenix.min.js"></script>
        <script defer src="/assets/phoenix_live_view.min.js"></script>
        <script>
          <%= Phoenix.HTML.raw(js()) %>
        </script>
      </head>
      <body>
        {@inner_content}
      </body>
    </html>
    """
  end

  # The page's only JavaScript: connect the LiveView socket, and the Crosshair
  # hook (step 4), which reads values under the pointer from the chart's data-hover.
  # Text goes in with textContent, never innerHTML, so a label can never become HTML.
  defp js do
    """
    const Hooks = {};

    Hooks.Crosshair = {
      mounted() { this.bind(); },
      updated() { this.bind(); },   // a new run re-renders the chart: read the new data

      bind() {
        const el = this.el, d = JSON.parse(el.dataset.hover);
        const svg = el.querySelector("svg"), line = el.querySelector(".xhair"), tip = el.querySelector(".tip");
        let current = null;

        // Nearest sampled bar to an x position in viewBox units (binary search).
        const nearest = (x) => {
          let lo = 0, hi = d.xs.length - 1;
          while (hi - lo > 1) { const mid = (lo + hi) >> 1; if (d.xs[mid] < x) lo = mid; else hi = mid; }
          return (x - d.xs[lo] < d.xs[hi] - x) ? lo : hi;
        };

        const row = (value, label, color) => {
          const r = document.createElement("div"); r.className = "tip-row";
          if (color) { const k = document.createElement("span"); k.className = "key-line"; k.style.borderColor = color; r.append(k); }
          const v = document.createElement("strong"); v.textContent = value;
          const l = document.createElement("span"); l.textContent = " " + label;
          r.append(v, l); return r;
        };

        const money = (x) => "$" + x.toLocaleString("en-US", {minimumFractionDigits: 2, maximumFractionDigits: 2});

        const show = (i) => {
          current = i;
          const x = d.xs[i];
          line.setAttribute("x1", x); line.setAttribute("x2", x); line.setAttribute("visibility", "visible");
          tip.replaceChildren();
          const head = document.createElement("div"); head.className = "tip-date"; head.textContent = d.dates[i];
          tip.append(head);
          d.series.forEach(s => tip.append(row(money(s.values[i]), s.label, s.color)));
          (d.events[i] || []).forEach(t => { const e = document.createElement("div"); e.className = "tip-event"; e.textContent = t; tip.append(e); });
          tip.hidden = false;
          // Place the tooltip beside the crosshair, flipping left near the right edge.
          const scale = svg.getBoundingClientRect().width / d.w, px = x * scale;
          const flip = px + tip.offsetWidth + 16 > el.clientWidth;
          tip.style.left = (flip ? px - tip.offsetWidth - 12 : px + 12) + "px";
        };

        const hide = () => { current = null; line.setAttribute("visibility", "hidden"); tip.hidden = true; };

        el.onpointermove = (e) => {
          const r = svg.getBoundingClientRect();
          show(nearest((e.clientX - r.left) * d.w / r.width));
        };
        el.onpointerleave = hide;
        el.onblur = hide;
        // Keyboard: focus the chart (Tab), then arrows step through the bars.
        el.onkeydown = (e) => {
          const step = e.shiftKey ? 20 : 1;
          if (e.key === "ArrowRight") show(Math.min(d.xs.length - 1, (current ?? -1) + step));
          else if (e.key === "ArrowLeft") show(Math.max(0, (current ?? d.xs.length) - step));
          else if (e.key === "Escape") hide();
          else return;
          e.preventDefault();
        };
      }
    };

    window.addEventListener("DOMContentLoaded", () => {
      const csrf = document.querySelector("meta[name='csrf-token']").content;
      const liveSocket = new LiveView.LiveSocket("/live", Phoenix.Socket, {hooks: Hooks, params: {_csrf_token: csrf}});
      liveSocket.connect();
      window.liveSocket = liveSocket; // try liveSocket.enableDebug() in the browser console
    });
    """
  end

  defp css do
    """
    :root { --ink: #1d2433; --muted: #5d6779; --line: #dde1e8; --bg: #f6f7f9; --card: #fff;
            --accent: #257de0; --bad: #c62f3b; --note: #8a5a00; }
    * { box-sizing: border-box; }
    body { margin: 0; font: 15px/1.45 system-ui, -apple-system, sans-serif; color: var(--ink); background: var(--bg); }
    main { max-width: 1040px; margin: 0 auto; padding: 24px; }
    h1 { font-size: 22px; margin: 0 0 4px; }
    h2 { font-size: 15px; margin: 0 0 12px; }
    .lede { color: var(--muted); margin: 0 0 20px; }
    .grid { display: grid; grid-template-columns: minmax(0, 3fr) minmax(0, 2fr); gap: 20px; align-items: start; }
    @media (max-width: 760px) { .grid { grid-template-columns: 1fr; } }
    .card { background: var(--card); border: 1px solid var(--line); border-radius: 10px; padding: 18px; }
    fieldset { border: 1px solid var(--line); border-radius: 8px; padding: 12px 14px 4px; margin: 0 0 14px; }
    legend { font-weight: 600; padding: 0 6px; }
    .row { display: flex; gap: 12px; flex-wrap: wrap; }
    .field { display: flex; flex-direction: column; gap: 4px; margin-bottom: 10px; min-width: 120px; flex: 1; }
    .field label { font-size: 13px; color: var(--muted); }
    input, select { font: inherit; padding: 6px 8px; border: 1px solid var(--line); border-radius: 6px; background: #fff; }
    input:focus, select:focus { outline: 2px solid var(--accent); outline-offset: 1px; }
    input[aria-invalid="true"] { border-color: var(--bad); }
    .check { display: flex; gap: 8px; align-items: center; font-weight: 600; }
    .error { color: var(--bad); font-size: 13px; }
    .note { color: var(--note); font-size: 13px; }
    .muted { color: var(--muted); font-size: 13px; }
    button { font: inherit; font-weight: 600; padding: 8px 16px; border-radius: 6px; border: 0; background: var(--accent); color: #fff; cursor: pointer; }
    button:disabled { background: #a9b3c2; cursor: not-allowed; }
    dl { display: grid; grid-template-columns: max-content 1fr; gap: 4px 12px; margin: 0; }
    dt { color: var(--muted); }
    dd { margin: 0; }
    pre { background: var(--bg); border: 1px solid var(--line); border-radius: 6px; padding: 10px; font-size: 12px; overflow-x: auto; margin: 0; }
    table { border-collapse: collapse; width: 100%; font-size: 14px; }
    th { text-align: left; font-size: 12px; color: var(--muted); font-weight: 600; border-bottom: 1px solid var(--line); padding: 6px 8px; }
    td { padding: 6px 8px; border-bottom: 1px solid var(--line); }
    .num { text-align: right; font-variant-numeric: tabular-nums; }
    tbody.baseline td { border-top: 2px solid var(--line); color: var(--muted); }
    details { margin: 6px 0; }
    summary { cursor: pointer; font-weight: 600; padding: 4px 0; }
    table.fills { margin: 6px 0 12px; max-width: 560px; }
    .side-buy { color: #1f7a3d; } .side-sell { color: var(--bad); }
    /* charts (step 4): recessive hairline grid, text in ink colors, never the series color */
    .chart { margin: 16px 0 8px; }
    figcaption { font-weight: 600; font-size: 14px; margin-bottom: 6px; }
    .legend { list-style: none; display: flex; flex-wrap: wrap; gap: 4px 16px; padding: 0; margin: 0 0 6px; font-size: 13px; color: #666; }
    .legend li { display: flex; align-items: center; gap: 6px; }
    .key-line { display: inline-block; width: 14px; border-top: 2px solid; border-radius: 1px; }
    .plot { position: relative; }
    .plot:focus-visible { outline: 2px solid var(--accent); outline-offset: 4px; border-radius: 4px; }
    .plot svg { display: block; width: 100%; height: auto; overflow: visible; }
    .grid line { stroke: #e7e7e7; stroke-width: 1; }
    .axis { stroke: #c2c2c2; stroke-width: 1; }
    .ref { stroke: #c2c2c2; stroke-width: 1; }
    .tick { fill: #666; font-size: 12px; font-variant-numeric: tabular-nums; }
    .end-label { fill: #191919; font-size: 12px; font-variant-numeric: tabular-nums; }
    .xhair { stroke: #8c8c8c; stroke-width: 1; pointer-events: none; }
    .tip { position: absolute; top: 4px; pointer-events: none; background: #fff; border: 1px solid rgba(11,11,11,0.12);
           border-radius: 6px; box-shadow: 0 2px 8px rgba(0,0,0,0.08); padding: 6px 10px; font-size: 12px; white-space: nowrap; z-index: 1; }
    .tip-date { color: #666; margin-bottom: 2px; }
    .tip-row { display: flex; align-items: center; gap: 6px; font-variant-numeric: tabular-nums; }
    .tip-row strong { color: #191919; } .tip-row span:last-child { color: #666; }
    .tip-event { color: #191919; margin-top: 3px; }
    .flash { background: #e8f1fc; border: 1px solid #b9d4f5; border-radius: 6px; padding: 8px 12px; margin-bottom: 14px; }
    """
  end
end
