# Building a web UI for the backtester, step by step

A first web UI, built one concept at a time. Each step ends with something you can
run and see. Read a step, run it, poke at the code, then go to the next.

| Step | You see | New idea |
|------|---------|----------|
| 0 | `mix test` passes running a backtest twice | An engine a UI can call again and again |
| 1 | "Hello" page at <http://localhost:4001> | Request → endpoint → router → controller → HTML |
| 2 | A form that reacts as you type | LiveView: page state lives on the server |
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

Open <http://localhost:4001>. Stop the server with `Ctrl+C` twice.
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

1. In `page_controller.ex`, change the `<h1>` text, save, stop and restart the
   server, reload. (Step 2 brings automatic reloading of the page content.)
2. Visit <http://localhost:4001/nope>: a 404, because the router has no route for it.
   Watch the server's terminal: one log line per request.
3. Add a second route in `router.ex`, e.g. `get "/about", ExBacktesterWeb.PageController, :about`,
   and write `def about(conn, _params), do: html(conn, "<p>about</p>")`.

### What step 1 cannot do

This page is **static**: built once, sent, done. To change anything on screen the
browser must request a whole new page. For a backtester form (change a parameter,
see the result) that is clumsy. Step 2 fixes that with LiveView.
