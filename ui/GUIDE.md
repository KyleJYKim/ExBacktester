# Building a web UI for the backtester, step by step

A first web UI, built one concept at a time. Each step ends with something you can
run and see. Read a step, run it, poke at the code, then go to the next.

| Step | You see | New idea |
|------|---------|----------|
| 0 | `mix test` passes running a backtest twice | An engine a UI can call again and again |
| 1 | "Hello" page at <http://localhost:4001/hello> | Request → endpoint → router → controller → HTML |
| 2 | A form that reacts as you type, at <http://localhost:4001> | LiveView: page state lives on the server |
| 3 | Press Run, get the metrics table | Long work without freezing the page |
| 4 | Equity and price charts with trades | Charts drawn as SVG from Elixir |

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

1. In `page_controller.ex`, change the `<h1>` text, save, and reload the browser.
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
   Network → filter "WS" → click the `websocket` row → Messages. Type in a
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
