# Building a web UI for the backtester, step by step

A first web UI, built one concept at a time. Each step ends with something you can
run and see. Read a step, run it, poke at the code, then go to the next.

| Step | You see | New idea |
|------|---------|----------|
| 0 | `mix test` passes running a backtest twice | An engine a UI can call again and again |
| 1 | "Hello" page at <http://localhost:4001/hello> | Request → endpoint → router → controller → HTML |
| 2 | A form that reacts as you type, at <http://localhost:4001> | LiveView: page state lives on the server |
| 3 | Press Run, get the metrics table and fills | Long work without freezing the page (`start_async`) |
| 4 | Equity and price charts with trades, hover to read values | SVG from Elixir; a JS hook for the crosshair |

---

## The big picture: what a web UI is

A browser only knows how to do one thing: send a **request** ("give me `/`") to a
server and display the **response**, which is text in a language called HTML
(headings, paragraphs, forms, buttons).

So "a UI for the backtester" means: an Elixir program that listens for browser
requests and answers each one with HTML built from the backtester's data. That
program is a web server, and **Phoenix** is the Elixir framework for writing one.

```
 browser                          your Elixir app (one BEAM VM)
 ───────                          ─────────────────────────────
 GET /          ──── HTTP ───►    Bandit (HTTP server)
                                    └► Endpoint (plugs)
                                         └► Router: "/" → PageController.home
                                              └► builds HTML, may call Runner, Broker...
 shows the page ◄─── HTML ────    response
```

The web part runs *inside the same VM* as the Broker, DataFeed and strategies. It
is just more processes in the same supervision tree. That is the nice thing about
Phoenix here: no separate backend, no API to design, the page code calls
`Runner.backtest/4` directly.

---

## Step 0: an engine you can call twice

Before any UI: `mix backtest` runs one backtest and the VM exits. A web page will
ask for a backtest, then another, then another, in one long-running VM. Three
things leaked from one run into the next:

1. **Strategy processes stayed alive** under their registered names
   (`:sma_10_30`), so starting them again failed with `already_started`.
2. **The Broker kept old accounts**: `open_account` uses `Map.put_new`, so run 2
   would start with run 1's cash and shares.
3. **The Recorder recorded nothing on run 2**: `DataFeed.load` forgets all
   subscribers, but `Recorder.reset` still believed it was subscribed.

The fix, in `lib/ex_backtester/runner.ex`, is `Runner.backtest/4`:

- resets the Broker and Recorder at the start, stops its strategies at the end
  (in an `after`, so even when something crashes);
- **returns data instead of printing**: bars, an equity curve per strategy, every
  fill. The terminal table (`Runner.run/4`) and the web page are now two
  different *views* of the same result. This split of "compute" from "display" is
  the most important idea in UI work.
- takes a **lock** (`:global.trans`), so if two browser tabs press Run at once,
  the second waits instead of both driving the one Broker at the same time.

`test/runner_test.exs` proves it: the same backtest twice gives identical results.

---

## Step 1: a "Hello" page

### Run it

```sh
mix deps.get        # once: downloads Phoenix
mix phx.server      # starts the app *with* the web server
```

Open <http://localhost:4001/hello> (step 1's page; since step 2, `/` is the
LiveView form). Stop the server with `Ctrl+C` twice.
(Port 4001 because another app on this machine already uses Phoenix's usual 4000.
Another port: `PORT=4002 mix phx.server`.)

Reload the page: the time changes. Every reload is a new request, and the
Elixir code runs again to build fresh HTML.

### The files, in the order a request goes through them

| File | Role | Analogy |
|------|------|---------|
| `config/config.exs` | Settings: port, secret keys | The building's address and locks |
| `lib/ex_backtester_web/endpoint.ex` | Every request enters here and passes a list of **plugs** | The front door and reception |
| `lib/ex_backtester_web/router.ex` | Maps a URL to a function | The directory board in the lobby |
| `lib/ex_backtester_web/page_controller.ex` | Builds the HTML answer | The office that answers you |
| `lib/ex_backtester/application.ex` | Starts the Endpoint with everything else | |

**`conn`** is the one data structure to know: it holds the request (path, params,
headers) and, as it moves through the plugs, the response being built. A
**plug** is any function `conn -> conn`. The endpoint is just a pipeline of them.

**Why does `mix test` not open a port?** The Endpoint process starts with the app
every time, but it only listens on a port under `mix phx.server`. So tests,
`mix backtest` and the bench are unaffected.

### Try this

1. In `page_controller.ex`, change the `<h1>` text, save, and reload
   <http://localhost:4001/hello> (not `/`: since step 2 that is the LiveView, whose
   heading lives in `backtest_live.ex`).
   The change shows without restarting the server: in dev, `Phoenix.CodeReloader`
   (a plug in the endpoint) recompiles changed files on the next request.
2. Visit <http://localhost:4001/nope>: a 404, because the router has no route for it.
   Watch the server's terminal: one log line per request.
3. Add a second route in `router.ex`, e.g. `get "/about", ExBacktesterWeb.PageController, :about`,
   and write `def about(conn, _params), do: html(conn, "<p>about</p>")`.

### What step 1 cannot do

This page is **static**: built once, sent, done. To change anything on screen the
browser must request a whole new page. For a backtester form (change a parameter,
see the result) that is clumsy. Step 2 fixes that with LiveView.

---

## Step 2: a form that reacts as you type (LiveView)

### Run it

```sh
mix phx.server
```

Open <http://localhost:4001>. Then:

- Set **Fast window** to `40`. Before you leave the field, "must be larger than
  fast (40)" appears under Slow, the Run button greys out, and the right-hand
  card says "1 field(s) to fix". Set it back to `10`: all of it undoes itself.
- Set **To** to a date a few weeks after **From**: a note says the SMA will not
  trade (its 30-bar window never fills). That is a warning, not an error, so Run
  stays enabled.
- Untick both strategies: "pick at least one strategy".
- Watch **Server state** count every event, and name the field you changed.

The page never reloaded, and there is no JavaScript of ours deciding what to
show. All of it is Elixir, running on the server.

### The idea: the page is a view of server state

In step 1 every change meant a new request and a whole new page. A LiveView
instead keeps a **process on the server for each open tab**, holding the page's
state, and a **websocket**: a connection the browser keeps open, so messages
can flow both ways at any time.

```
 browser tab                                   BacktestLive process (one per tab)
 ───────────                                   ──────────────────────────────────
 you type "40" in Fast ── event "change" ───►  handle_event("change", params, socket)
                          (over websocket)        state: fast = 40 → errors, plan = nil
                                                  render(state) → HTML
 the page patches  ◄──── only what changed ───    LiveView diffs old vs new HTML
 the error + button
```

You never write "find the error span and show it". You change the state, and
`render/1` describes what the page looks like *for any state*. LiveView works out
the difference and sends just that. This is the same idea as React or SwiftUI,
except the state and the code live on the server.

It fits this project: a LiveView is a GenServer-like process, so it can call
`Runner.backtest/4` directly (step 3), with no JSON API in between.

### The three functions (`lib/ex_backtester_web/backtest_live.ex`)

| Function | When it runs | Here it... |
|----------|--------------|------------|
| `mount/3` | the page opens | picks AAPL, loads its bar dates, sets the default form values |
| `handle_event/3` | the browser reports an event | `"change"`: re-checks the form; `"run"`: shows a message |
| `render/1` | after mount and after every event | turns `@params`, `@errors`, `@plan` into HTML |

The state lives in `socket.assigns`, set with `assign/2`. In the template,
`@plan` means `assigns.plan`.

**What connects HTML to events.** Two attributes on the `<form>`:
`phx-change="change"` sends an event whenever any field changes, and
`phx-submit="run"` sends one when Run is pressed. The browser sends the whole
form each time, as strings: `%{"fast" => "40", "slow" => "30", ...}`.

**`Connected: false`, then `true`.** A LiveView page loads in two stages. First a
normal HTTP request renders the page once (so it shows up fast and works for
`curl` and search engines): at that moment there is no websocket yet, so
`connected?(socket)` is `false`. Then the JavaScript opens the websocket, a
fresh LiveView process runs `mount/3` again, and from then on it is `true`.
View the page source (`Cmd+Option+U`) to see the `false` from the first stage.

### The other new files

| File | Role |
|------|------|
| `backtest_form.ex` | The form's **rules**, in plain Elixir: string → typed value, one error message per bad field, and the "plan" Run would execute. No web code, so `test/backtest_form_test.exs` tests it like any module. |
| `layouts.ex` | The root layout: `<html>`, `<head>`, the CSS, and the 5-line `<script>` that opens the websocket. |
| `endpoint.ex` | Gained the session cookie, the `/live` websocket, and `/assets/*.js` (Phoenix ships its JavaScript pre-built, so there is no npm or JS build step). |
| `router.ex` | Gained the `:browser` **pipeline** (session, layout, CSRF protection) and `live "/", BacktestLive`. |

**Why keep the rules out of the LiveView?** The LiveView should only *wire
events to functions*. Anything that decides something (is `fast < slow`? how many
bars are in the range?) goes in a plain module where it is easy to test and to
reuse; `mix backtest` could use the same rules. Same idea as step 0's split of
`Runner.backtest/4` (compute) from the table and the page (display).

**Never trust the browser.** A user can send anything, not just what the form
offers; even the ticker `<select>` can be edited in the browser's dev tools.
That's why `BacktestForm` checks the ticker against the files that exist: the
ticker becomes a file path, and `"../../etc/passwd"` must not.

### Function components

`<.field name="fast" label="Fast window (bars)" ... />` in the template calls the
private function `field/1` further down. It is a reusable piece of HTML: a
label, an input, and an error message when there is one. `attr` lines declare
what it accepts. Phoenix checks these at compile time, so a typo in an attribute
name gives a warning.

### Tests

`test/backtest_live_test.exs` uses `Phoenix.LiveViewTest`, which plays the
browser without a browser: it opens `/`, sends a form change, and checks the HTML
that comes back. It runs in milliseconds as part of `mix test`.

### Try this

1. **Edit live.** With the server running, change the lede text in `render/1`,
   save, and reload the browser.
2. **See the traffic.** Open the browser's dev tools (`Cmd+Option+I`) →
   Network → filter "Socket" (called "WS" in older Chrome) → click the `websocket` row → Messages. Type in a
   field: one message up (`"event"` with the form), one message down (a small
   diff, not the page).
3. **Add a rule.** In `backtest_form.ex`, make `qty` above 1,000 a *note*
   ("large orders may be rejected for lack of cash"), not an error. Then add a
   test for it in `test/backtest_form_test.exs`.
4. **Debounce.** Typing `120` in a field sends three events (`1`, `12`, `120`).
   Add `phx-debounce="300"` to the `<input>` in `field/1` and watch the event
   counter: now one event after you pause typing.

### What step 2 cannot do

Run doesn't run anything yet. Step 3 calls `Runner.backtest/4`, which takes a
moment on years of data. The question then is how to keep the page responsive
while it works.

---

## Step 3: Run, without freezing the page

### Run it

Changed `config/config.exs`? **Restart the server** (`Ctrl+C` twice, then
`mix phx.server`). The code reloader picks up `.ex` files, but config is read
only at startup; it shows a "you must restart your server" error page instead.

Open <http://localhost:4001>, press **Run backtest**. The button reads
"Running…" for a moment, then a results card appears: one row per strategy,
the buy-and-hold baseline under a line, and a "Fills" list per strategy (click to
open). Change a field afterwards: a note says the results are for the old
settings.

### The problem: a LiveView does one thing at a time

A LiveView is one process, and a process handles one message at a time. If
`handle_event("run", ...)` called `Runner.backtest/4` itself, the process would be
busy until the backtest finished: no "Running…" (render only happens after
`handle_event` returns), and every keystroke in the form would queue up,
unanswered. For 150 ms you would not notice; for a 10-second parameter sweep the
page would look dead.

### The fix: `start_async`

```
 browser            BacktestLive process                 Task process
 ───────            ────────────────────                 ────────────
 Run ──"run"──►     handle_event("run")
                      assign(running: true)
                      start_async(:backtest, fn) ────►  Runner.backtest(...)
 "Running…" ◄──     render (returns at once)                  │ works
 typing works ──►   handle_event("change") ...                 │
                                                               ▼
 results    ◄──     handle_async(:backtest, {:ok, result}) ◄── done
                      assign(running: false, result: result)
```

`start_async(socket, :backtest, fn)` runs `fn` in a new process (a Task) and
returns immediately. When the function returns, LiveView calls
`handle_async(:backtest, {:ok, value}, socket)`; if it crashed,
`handle_async(:backtest, {:exit, reason}, socket)`. Either way the page process
itself never crashed, so the page just shows the error.

The pattern is always the same three parts:

1. **Before**: set a "working" flag in the state (`running: true`); the template
   shows "Running…" and disables the button.
2. **Work** in `start_async`.
3. **After**: `handle_async` stores the result and clears the flag.

### Details worth knowing

**Copy what the task needs into variables first.** The function passed to
`start_async` runs in another process, and every variable it mentions is copied
into that process. `handle_event` therefore pulls `path`, `specs`, `opts` out of
the socket *before* the `fn`. Writing `socket.assigns.plan` inside the `fn`
would copy the whole socket, including the 11,000 bar dates.

**The server decides, not the button.** The Run button is disabled while
running, but a second `handle_event("run")` clause still refuses a run while one
is in flight. Anything the browser does can be faked, so the rule lives on the
server, and the disabled button is just a convenience.

**Closing the tab mid-run.** The task is linked to the page's process: close the
tab and both are killed. A killed process does not run its `after` blocks, so the
run's strategies stayed registered and the *next* run crashed with
`:already_started`. `Runner` now clears leftovers at the start of every run, and
`test/runner_test.exs` kills a run halfway to prove it.

**Two tabs pressing Run at once** both call `Runner.backtest/4`, which takes a
lock: the second waits its turn (its button says "Running…" a little longer).

**No atoms from user input.** `mix backtest` names strategies `:sma_10_30`, built
from the numbers. Atoms are never garbage-collected, so a web form must not make a
new one per value typed. The UI names them `:sma` and `:meanrev`
(`BacktestForm.specs/1`), and the Runner's baseline is now `:buy_hold` with a
`shares` field.

### Files changed

| File | Change |
|------|--------|
| `backtest_live.ex` | `handle_event("run")` starts the task; `handle_async/3` takes the result; `results/1` component draws the table and fills |
| `backtest_form.ex` | `specs/1`, `run_opts/1`: a plan → `Runner.backtest/4` arguments |
| `runner.ex` | clears strategies left by a killed run; `:buy_hold` name |
| strategies | fills log at `debug`, so a run from the page does not flood the server terminal |
| `config/config.exs` | dev log level `:info` (requests yes, fills no) |

### Tests

`render_submit` returns the page right after `handle_event`, so the test sees
"Running…"; `render_async(view)` waits for the task and returns the page after
`handle_async`. One test checks the page shows the same final equity as calling
`Runner.backtest/4` directly: the UI must not change the numbers.

### Try this

1. **See the wait.** In the `start_async` function, add `Process.sleep(3000)`
   before `:timer.tc`. Press Run, then type in the form while it runs: the form
   still reacts. Then remove the sleep.
2. **See a crash handled.** Instead, add `raise "boom"` inside the function.
   Press Run: the page shows "The backtest failed: boom" and stays usable.
3. **Two tabs.** With the sleep from 1, open two tabs and press Run in both:
   the second finishes about 3 s after the first (the lock).
4. **Cancel.** Add a Cancel button shown while running, with
   `phx-click="cancel"`, and a `handle_event("cancel", ...)` that calls
   `cancel_async(socket, :backtest)` and sets `running: false`. (The Runner's
   cleanup from step 3 is what makes cancelling safe.)

### What step 3 cannot do

A table says *how much*; it cannot say *when*. Did the SMA lose in 2022 or
steadily? Step 4 draws the equity curves and the price with each buy and sell
marked, as SVG built in Elixir.

---

## Step 4: charts

### Run it

No config changed this time, so a running server picks it up on reload. Press
**Run backtest**. Above the table are two charts:

- **Account value per strategy**: one line per strategy plus buy and hold, with
  a hairline at the $100K starting cash. The value at the end of each line is
  labelled.
- **Close, with each fill**: the price, with every buy (▲, under the line) and
  sell (▼, over it) in the color of the strategy that made it.

Move the mouse over a chart: a vertical line follows it, and a box lists every
series' value on that day, plus any fills near it on the price chart. Or press
`Tab` until a chart is outlined, then use the arrow keys (`Shift` for bigger
steps, `Esc` to hide).

Clear both dates to run the whole AAPL file (1980 to now). The price chart
switches to a **log scale**, and says so in its title.

### What a chart is, in code

An SVG chart is just shapes at coordinates: `<line>`, `<path>`, `<polygon>`,
`<text>`. Drawing one is three questions:

1. **Where does a value go?** A *scale* maps data to pixels: `scale({100_000, 115_000}, {270, 14})`
   puts $100K at y = 270 and $115K at y = 14. Note the range runs *backwards*:
   SVG's y axis points down, so bigger values need smaller y.
2. **What do the axes say?** *Ticks* are round values (`$100K`, `$105K`, ...;
   years or months for dates) at their scaled positions, with faint gridlines.
3. **How do I draw 11,586 points?** You don't. A 900-unit-wide plot cannot show
   more than ~900 distinct x positions, so each line is *decimated* to ~600
   points: the bars are cut into buckets and each bucket keeps its high and low,
   so crashes and spikes stay visible.

All of that is arithmetic, so it lives in a plain module with tests
(`chart.ex`), like the form rules in step 2. `charts.ex` turns the numbers into
SVG tags, and `BacktestLive` builds the charts **once** in `handle_async`, not in
`render/1`, which runs on every keystroke.

### Why the x axis is the bar number, not the date

Markets are closed on weekends and holidays. Placing bars by date would leave
gaps every weekend; placing them by index (bar 0, 1, 2, ...) draws trading
days side by side, which is what every trading chart does. The date ticks then
sit at the first bar of each year (or month).

### Why a log scale for long histories

AAPL went from $0.10 to $346. On a linear axis, $0.10 → $1 (a 10× gain) is
invisible next to $100 → $346, and 25 years of fills pile onto the zero line. On
a log axis, equal distances are equal *ratios*: $1 → $10 is as tall as
$10 → $100. The price chart switches to log when the max is over 20× the min.

The equity chart stays linear. Look at it for the full history: all three
lines are flat for 25 years. That's not a drawing bug. Each order is a fixed
100 shares, and 100 shares at $0.50 is $50, so early trades barely move a
$100K account. The chart shows a weakness of the *strategy setup* (fixed share
count instead of a share of equity) that the table alone hides.

### The design rules followed

From the `dataviz` skill's checklist:

- **Color follows the entity.** SMA is always blue, mean reversion always orange,
  buy and hold always aqua, even when only one strategy runs. The palette was run
  through a color-blindness validator.
- **Shape, not only color.** ▲/▼ carry buy/sell, so the chart works for
  color-blind readers and in black-and-white print.
- **Text in ink colors**, never the series color (orange text on white is hard to
  read). The colored line or dot *beside* a label carries the identity.
- **Legend plus selective direct labels.** The end of each line is labelled; if
  two labels would overlap, the lower one is dropped (not nudged away from its
  line), and the legend and tooltip still name it.
- **Recessive chrome.** 1px light gridlines, no chart borders, 2px lines.
- **The table stays.** Everything the tooltip shows is also in the table or the
  fills list, so the chart never hides information behind a mouse.

### When you need JavaScript: hooks

Steps 2 and 3 needed no JavaScript of ours, because every interaction was "user does
something → server updates state → page follows". A crosshair is different. It
moves 60 times a second with the mouse. Sending each movement to the server and
waiting for the new line position would lag and waste the network. This is
purely visual and needs no server state, so it belongs in the browser.

LiveView's answer is a **hook**: a JavaScript object attached to an element by
`phx-hook="Crosshair"`. Its `mounted()` runs when the element appears and
`updated()` when the server re-renders it (a new run). It's in
`layouts.ex`, the `js/0` function:

- The server puts the data the hook needs on the element, as JSON in
  `data-hover`: x positions of ~600 bars, their dates, every series' value
  there, and the fills near each.
- On `pointermove`, the hook finds the nearest bar (binary search), moves the
  `<line class="xhair">`, and fills the tooltip.
- Text goes in with `textContent`, never `innerHTML`: a label can never turn into
  HTML that runs.

Rule of thumb: **state and decisions on the server (LiveView); purely visual,
high-frequency effects in the browser (hooks).**

### Files

| File | Role |
|------|------|
| `chart.ex` | Pure math: `scale/2`, `nice_ticks/3`, `log_ticks/3`, `date_ticks/2`, `decimate/2`, `path/1`, `money/1` |
| `charts.ex` | `build/1` (result → geometry, once) and the `time_chart/1` component (geometry → SVG) |
| `layouts.ex` | The `Crosshair` hook (`js/0`) and chart CSS |
| `backtest_live.ex` | Builds charts in `handle_async`, renders `<.time_chart>` twice |
| `test/chart_test.exs` | The math, and charts built from a real sample backtest: every point and marker inside the plot, hover data aligned |

### Try this

1. **Find a fill.** On the 2020–2023 AAPL run, hover over a ▲ on the price chart: the
   tooltip names the strategy, shares and price. Then open the same strategy's
   Fills list below the table and find that row.
2. **Watch the hook.** Open dev tools → Console, then
   `document.querySelector("#price-chart").dataset.hover.length`: the size of the
   data the server handed the hook (about 16 KB for 4 years; the equity chart, with three series, about 24 KB).
3. **Toggle log scale.** In `charts.ex`, change `hi / lo > 20` to `hi / lo > 1`
   and run 2020–2023: same data, log axis. Compare how a 2020 drop looks.
4. **Size by equity (a strategy change the chart motivated).** The flat 25 years
   come from a fixed 100 shares per order. How would `SmaCrossover` buy, say,
   10% of its equity instead? (It would need to ask the Broker for its cash.) Try
   it and compare the full-history equity chart.

### Where to go from here

The UI now covers the whole loop: choose → run → read the numbers → see when it
happened. Natural next steps, each a self-contained exercise in what you've
learned:

- **Fetch from the page:** a ticker box that runs `Tiingo.fetch/2` with
  `start_async`, like Run (step 3).
- **Parameter sweep:** run SMA for fast = 5..20 and show a heatmap of returns
  (a slow job: `start_async`, with progress sent over PubSub).
- **Live replay:** have the DataFeed broadcast each bar over PubSub and draw the
  equity curve growing bar by bar.
