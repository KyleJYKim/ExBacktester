defmodule ExBacktesterWeb.Router do
  @moduledoc """
  The map from URL to code.

  A **pipeline** is a named list of plugs that a group of routes runs first.
  `:browser` prepares a request for an HTML page: it loads the session, wraps the
  page in the root layout (`Layouts.root/1`: the `<html>`, `<head>` and scripts),
  and checks a CSRF token so another website cannot submit our forms.

  See ui/GUIDE.md, steps 1 and 2.
  """

  use Phoenix.Router
  import Phoenix.LiveView.Router

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :put_root_layout, html: {ExBacktesterWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  scope "/", ExBacktesterWeb do
    pipe_through :browser

    # Step 2: the backtest form, a LiveView.
    live "/", BacktestLive

    # Step 1's static page, kept for comparison.
    get "/hello", PageController, :home

    # Step 1's example
    # get "/about", PageController, :about
  end
end
