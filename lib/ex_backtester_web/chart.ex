defmodule ExBacktesterWeb.Chart do
  @moduledoc """
  The arithmetic behind the charts, with no HTML in it: how a value becomes a
  pixel, where the tick marks go, and how 11,000 bars become a path a browser
  draws quickly. `ExBacktesterWeb.Charts` turns these numbers into SVG.

  ## Coordinates

  SVG's y axis points **down**: y = 0 is the top edge. So a scale maps the
  smallest value to the *bottom* of the plot (a large y) and the largest to the
  top. The x position comes from the bar's **index**, not its date: markets are
  closed on weekends, and indexing by bar keeps those gaps out of the chart.

  See ui/GUIDE.md, step 4.
  """

  @doc """
  A linear scale: a function taking a value in `{d0, d1}` to a position in
  `{r0, r1}`. An empty domain (d0 == d1) maps everything to the middle.
  """
  def scale({d0, d1}, {r0, r1}) when d0 == d1, do: fn _ -> (r0 + r1) / 2 end
  def scale({d0, d1}, {r0, r1}), do: fn v -> r0 + (v - d0) * (r1 - r0) / (d1 - d0) end

  @doc """
  About `count` round tick values covering `[lo, hi]`: steps of 1, 2 or 5 times
  a power of ten. Returns `{ticks, nice_lo, nice_hi}`; the nice bounds are the
  outer ticks, so the axis starts and ends on a labelled value.
  """
  def nice_ticks(lo, hi, count \\ 5)
  def nice_ticks(lo, hi, count) when lo == hi, do: nice_ticks(lo - 1, hi + 1, count)

  def nice_ticks(lo, hi, count) do
    raw = (hi - lo) / count
    magnitude = :math.pow(10, :math.floor(:math.log10(raw)))
    step = Enum.find([1, 2, 5, 10], &(&1 * magnitude >= raw)) * magnitude

    first = :math.floor(lo / step) * step
    last = :math.ceil(hi / step) * step
    n = round((last - first) / step)
    ticks = for i <- 0..n, do: first + i * step

    {ticks, first, last}
  end

  @doc """
  Ticks for a **log** axis covering `[lo, hi]` (both > 0): 1, 2 and 5 times a
  power of ten, or only the powers of ten when that would be more than `max`
  ticks. Returns `{ticks, nice_lo, nice_hi}` like `nice_ticks/3`.

  On a log axis equal distances are equal *ratios*: $1 → $2 is as tall as
  $100 → $200. That's the honest view of a price that grew 3,000-fold, where a
  linear axis squashes the first decades flat against zero.
  """
  def log_ticks(lo, hi, max \\ 8) when lo > 0 and hi >= lo do
    lo_e = floor(:math.log10(lo))
    hi_e = ceil(:math.log10(hi))
    candidates = for e <- lo_e..hi_e, m <- [1, 2, 5], do: m * :math.pow(10, e)

    lower = candidates |> Enum.filter(&(&1 <= lo * 1.000001)) |> Enum.max()
    upper = candidates |> Enum.filter(&(&1 >= hi / 1.000001)) |> Enum.min()
    ticks = Enum.filter(candidates, &(&1 >= lower and &1 <= upper))

    if length(ticks) > max do
      # Too many: keep only powers of ten, and widen the bounds to powers of ten
      # too, so the axis still starts and ends on a labelled tick.
      powers = for e <- lo_e..hi_e, do: :math.pow(10, e)
      {powers, hd(powers), List.last(powers)}
    else
      {ticks, lower, upper}
    end
  end

  @doc """
  Ticks along a date axis: `[{index, label}]` at the first bar of a year (or of a
  month, for spans under about two years), thinned to at most `max` ticks.
  """
  def date_ticks(dates, max \\ 8) do
    indexed = Enum.with_index(dates)
    span_days = Date.diff(List.last(dates), hd(dates))

    {key, label} =
      if span_days > 730,
        do: {fn d -> d.year end, fn d -> Integer.to_string(d.year) end},
        else: {fn d -> {d.year, d.month} end, fn d -> Calendar.strftime(d, "%b %Y") end}

    starts =
      indexed
      |> Enum.chunk_by(fn {d, _i} -> key.(d) end)
      # A period counts only if the data begins at its start, so the first tick
      # is not a partial year labelled as if it were whole.
      |> Enum.drop_while(fn [{d, _} | _] -> d == hd(dates) and not period_start?(d, span_days) end)
      |> Enum.map(fn [{d, i} | _] -> {i, label.(d)} end)

    every = max(1, ceil(length(starts) / max))
    starts |> Enum.take_every(every)
  end

  defp period_start?(d, span_days) when span_days > 730, do: d.month == 1 and d.day <= 7
  defp period_start?(d, _span_days), do: d.day <= 7

  @doc """
  Reduce a series to at most about `target` points for drawing, keeping its shape:
  the values are cut into buckets, and each bucket keeps its lowest and highest
  point (in time order), so spikes and crashes survive. Returns `[{index, value}]`
  and always keeps the first and last point.
  """
  def decimate(values, target \\ 600) do
    n = length(values)
    indexed = Enum.with_index(values, fn v, i -> {i, v} end)

    if n <= target do
      indexed
    else
      size = ceil(n / div(target, 2))

      middle =
        indexed
        |> Enum.chunk_every(size)
        |> Enum.flat_map(fn bucket ->
          lo = Enum.min_by(bucket, &elem(&1, 1))
          hi = Enum.max_by(bucket, &elem(&1, 1))
          Enum.sort_by(Enum.uniq([lo, hi]), &elem(&1, 0))
        end)

      Enum.uniq([hd(indexed) | middle] ++ [List.last(indexed)])
    end
  end

  @doc "Evenly spaced indices into `n` bars (at most `target`), always including the last."
  def sample_indices(n, target \\ 600) do
    step = max(1, ceil(n / target))
    Enum.uniq(Enum.to_list(0..(n - 1)//step) ++ [n - 1])
  end

  @doc "An SVG path (`M x,y L x,y ...`) through points already in pixels."
  def path([]), do: ""

  def path([{x0, y0} | rest]) do
    IO.iodata_to_binary([
      "M", coord(x0, y0)
      | Enum.map(rest, fn {x, y} -> ["L", coord(x, y)] end)
    ])
  end

  defp coord(x, y), do: [r(x), ",", r(y)]

  @doc "A number rounded to one decimal, as a string: pixel precision is enough."
  def r(x), do: :erlang.float_to_binary(x * 1.0, decimals: 1)

  @doc """
  Money for axis ticks and labels, compact from 10,000 up:
  `$0.25`, `$120`, `$9,500`, `$106.4K`, `$1.2M`.
  """
  def money(x) when abs(x) >= 1_000_000, do: "$" <> trim(x / 1_000_000, 1) <> "M"
  def money(x) when abs(x) >= 10_000, do: "$" <> trim(x / 1_000, 1) <> "K"
  def money(x) when abs(x) >= 1_000, do: "$" <> thousands(round(x))
  def money(x) when abs(x) >= 10, do: "$" <> trim(x, 0)
  def money(x) when x == 0, do: "$0"
  def money(x), do: "$" <> :erlang.float_to_binary(x * 1.0, decimals: 2)

  defp trim(x, decimals) do
    s = :erlang.float_to_binary(x * 1.0, decimals: decimals)
    if String.contains?(s, "."), do: s |> String.trim_trailing("0") |> String.trim_trailing("."), else: s
  end

  defp thousands(n) do
    n |> Integer.to_string() |> String.reverse() |> String.replace(~r/(\d{3})(?=\d)/, "\\1,") |> String.reverse()
  end
end
