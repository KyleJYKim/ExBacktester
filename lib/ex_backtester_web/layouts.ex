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
          window.addEventListener("DOMContentLoaded", () => {
            const csrf = document.querySelector("meta[name='csrf-token']").content;
            const liveSocket = new LiveView.LiveSocket("/live", Phoenix.Socket, {params: {_csrf_token: csrf}});
            liveSocket.connect();
            window.liveSocket = liveSocket; // try liveSocket.enableDebug() in the browser console
          });
        </script>
      </head>
      <body>
        {@inner_content}
      </body>
    </html>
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
    .flash { background: #e8f1fc; border: 1px solid #b9d4f5; border-radius: 6px; padding: 8px 12px; margin-bottom: 14px; }
    """
  end
end
