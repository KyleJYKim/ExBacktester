defmodule ExBacktester.Data.Tiingo do
  @moduledoc """
  Fetches daily bars from Tiingo's end-of-day API (https://www.tiingo.com).

  Bars use Tiingo's **adjusted** prices (`adjOpen`, `adjHigh`, `adjLow`,
  `adjClose`, `adjVolume`): adjusted for splits and dividends. With raw prices,
  a 4:1 split looks like a -75% day, which would trigger every strategy and
  wreck the returns. Adjusted prices are rescaled back in time, so the most recent
  bar matches the real close and older bars may look unfamiliar.

  Needs an API token from a free Tiingo account, read from `TIINGO_API_KEY`.
  The token goes in the `Authorization` header, never in the URL.

  Fetching happens once, through `mix data.fetch`; backtests read the cached CSV,
  so they stay offline and give the same result on every run.
  """

  alias ExBacktester.Bar

  @base "https://api.tiingo.com/tiingo/daily"
  @default_from ~D[1970-01-01]

  @doc """
  Fetch adjusted daily bars for `ticker`, oldest first.

  Options: `:from`, `:to` (`Date`s, inclusive; default: all history),
  `:token` (default: the `TIINGO_API_KEY` environment variable).
  """
  @spec fetch(String.t(), keyword()) :: {:ok, [Bar.t()]} | {:error, String.t()}
  def fetch(ticker, opts \\ []) do
    with {:ok, token} <- token(opts),
         {:ok, body} <- get(url(ticker, opts), token) do
      parse(body, ticker)
    end
  end

  @doc "The request URL (no token in it)."
  def url(ticker, opts \\ []) do
    query =
      [startDate: Keyword.get(opts, :from) || @default_from, endDate: Keyword.get(opts, :to)]
      |> Enum.reject(fn {_k, v} -> is_nil(v) end)
      |> Enum.map(fn {k, v} -> {k, Date.to_iso8601(v)} end)
      |> URI.encode_query()

    "#{@base}/#{URI.encode(String.downcase(ticker), &URI.char_unreserved?/1)}/prices?#{query}"
  end

  @doc """
  Turn a Tiingo JSON response body into bars, oldest first.
  Tiingo answers errors with 200-or-4xx JSON objects like `{"detail": "..."}`,
  and an unknown range with an empty list; both become `{:error, reason}`.
  """
  @spec parse(binary(), String.t()) :: {:ok, [Bar.t()]} | {:error, String.t()}
  def parse(body, ticker) do
    case JSON.decode(body) do
      {:ok, []} ->
        {:error, "Tiingo returned no bars for #{ticker} in that date range"}

      {:ok, rows} when is_list(rows) ->
        {:ok, rows |> Enum.map(&to_bar(&1, ticker)) |> Enum.sort_by(& &1.date, Date)}

      {:ok, %{"detail" => detail}} ->
        {:error, "Tiingo: #{detail}"}

      {:ok, other} ->
        {:error, "unexpected Tiingo response: #{inspect(other, limit: 5)}"}

      {:error, _} ->
        {:error, "Tiingo response is not JSON: #{String.slice(body, 0, 200)}"}
    end
  end

  defp to_bar(row, ticker) do
    %Bar{
      ticker: ticker,
      # "2020-08-31T00:00:00.000Z" -> the trading day
      date: row |> Map.fetch!("date") |> String.slice(0, 10) |> Date.from_iso8601!(),
      open: num(row, "adjOpen"),
      high: num(row, "adjHigh"),
      low: num(row, "adjLow"),
      close: num(row, "adjClose"),
      volume: row |> num("adjVolume") |> round()
    }
  end

  defp num(row, key) do
    case Map.fetch!(row, key) do
      n when is_number(n) -> n * 1.0
      other -> raise ArgumentError, "#{key} is not a number in #{inspect(row)}: #{inspect(other)}"
    end
  end

  defp token(opts) do
    case Keyword.get(opts, :token) || System.get_env("TIINGO_API_KEY") do
      token when is_binary(token) and token != "" -> {:ok, token}
      _ -> {:error, "no Tiingo token: set TIINGO_API_KEY (free account at tiingo.com)"}
    end
  end

  defp get(url, token) do
    {:ok, _} = Application.ensure_all_started([:inets, :ssl])

    headers = [
      {~c"authorization", String.to_charlist("Token " <> token)},
      {~c"content-type", ~c"application/json"}
    ]

    http_opts = [
      timeout: 30_000,
      ssl: [
        verify: :verify_peer,
        cacerts: :public_key.cacerts_get(),
        customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
      ]
    ]

    case :httpc.request(:get, {String.to_charlist(url), headers}, http_opts, body_format: :binary) do
      {:ok, {{_, 200, _}, _headers, body}} ->
        {:ok, body}

      {:ok, {{_, status, _}, _headers, body}} ->
        # Tiingo explains 4xx errors in a JSON "detail" field.
        case parse(body, "") do
          {:error, reason} -> {:error, "HTTP #{status}: #{reason}"}
          {:ok, _} -> {:error, "HTTP #{status}"}
        end

      {:error, reason} ->
        {:error, "request failed: #{inspect(reason)}"}
    end
  end
end
