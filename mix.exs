defmodule ExBacktester.MixProject do
  use Mix.Project

  def project do
    [
      app: :ex_backtester,
      version: "0.1.0",
      elixir: "~> 1.14",
      start_permanent: Mix.env() == :prod,
      # Lets the dev server's code reloader and a `mix compile` in another terminal share one build.
      listeners: [Phoenix.CodeReloader],
      deps: deps()
    ]
  end

  # Run "mix help compile.app" to learn about applications.
  def application do
    [
      extra_applications: [:logger, :inets, :ssl, :public_key],
      mod: {ExBacktester.Application, []}
    ]
  end

  # Run "mix help deps" to learn about dependencies.
  defp deps do
    [
      # Web UI (see ui/GUIDE.md): Phoenix routes requests, LiveView keeps a page's
      # state on the server, Bandit is the HTTP server underneath.
      {:phoenix, "~> 1.8"},
      {:phoenix_live_view, "~> 1.1"},
      {:phoenix_html, "~> 4.2"},
      {:bandit, "~> 1.6"},
      # Lets tests read the HTML a LiveView renders (Phoenix.LiveViewTest).
      {:lazy_html, ">= 0.1.0", only: :test}
    ]
  end
end
