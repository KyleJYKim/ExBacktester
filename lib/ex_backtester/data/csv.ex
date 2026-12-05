defmodule ExBacktester.Data.CSV do
  @moduledoc """
  Loads daily OHLCV bars from a CSV file with the header:

      Date,Open,High,Low,Close,Volume

  `mix data.fetch TICKER` writes this format from Tiingo's adjusted prices
  (see `ExBacktester.Data.Tiingo`). Any hand-made file with the same header works too.
  """

  alias ExBacktester.Bar

  @header "Date,Open,High,Low,Close,Volume"

  @doc """
  Load bars, oldest first.

  Options `:from` and `:to` (`Date`s, inclusive, either may be nil) keep only the
  bars in that window. Raises if the header is wrong or the window has no bars.
  """
  @spec load!(Path.t(), String.t(), keyword()) :: [Bar.t()]
  def load!(path, ticker, opts \\ []) do
    [header | lines] =
      path
      |> File.stream!()
      |> Stream.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))

    unless header == @header do
      raise ArgumentError, "#{path}: expected header #{inspect(@header)}, got #{inspect(header)}"
    end

    bars =
      lines
      |> Enum.map(&parse_line!(&1, ticker))
      # oldest bar first — the feed replays them in chronological order
      |> Enum.sort_by(& &1.date, Date)
      |> window(opts[:from], opts[:to])

    if bars == [] do
      raise ArgumentError, "#{path}: no bars between #{opts[:from] || "start"} and #{opts[:to] || "end"}"
    end

    bars
  end

  @doc "Keep the bars with `from <= date <= to`; a nil bound is open."
  def window(bars, from, to) do
    Enum.filter(bars, fn bar ->
      (is_nil(from) or Date.compare(bar.date, from) != :lt) and
        (is_nil(to) or Date.compare(bar.date, to) != :gt)
    end)
  end

  @doc "Write bars in the format `load!/3` reads."
  @spec dump!(Path.t(), [Bar.t()]) :: :ok
  def dump!(path, bars) do
    rows =
      Enum.map(bars, fn b ->
        Enum.join([Date.to_iso8601(b.date), fmt(b.open), fmt(b.high), fmt(b.low), fmt(b.close), b.volume], ",")
      end)

    File.mkdir_p!(Path.dirname(path))
    File.write!(path, Enum.join([@header | rows], "\n") <> "\n")
  end

  # Adjusted prices have many decimals; 6 keeps them exact enough and diffable.
  defp fmt(x), do: :erlang.float_to_binary(x * 1.0, decimals: 6)

  defp parse_line!(line, ticker) do
    case String.split(line, ",") do
      [date, open, high, low, close, volume] ->
        %Bar{
          ticker: ticker,
          date: Date.from_iso8601!(date),
          open: parse_float!(open),
          high: parse_float!(high),
          low: parse_float!(low),
          close: parse_float!(close),
          volume: parse_volume!(volume)
        }

      other ->
        raise ArgumentError,
              "expected 6 comma-separated fields, got #{length(other)}: #{inspect(line)}"
    end
  end

  defp parse_float!(s) do
    case Float.parse(s) do
      {f, _rest} -> f
      :error -> raise ArgumentError, "not a number: #{inspect(s)}"
    end
  end

  # Some sources export volume as "1234567.0"
  defp parse_volume!(s), do: s |> parse_float!() |> trunc()
end
