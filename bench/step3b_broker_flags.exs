# Step 3b: test two explanations from step 3, by changing one Broker process flag at a time.
#
#   mix run bench/step3b_broker_flags.exs
#
# H1 - D_b grows past the knee because the mailbox gets long. With the default
#      message_queue_data: :on_heap, queued messages live on the Broker's heap, so
#      each GC has more to scan. :off_heap keeps them out of it.
#      Predicts: off_heap -> D_b flat past the knee, X no longer sags.
#
# H2 - U_b stalls near 0.92 because when the Broker uses up its reductions it goes to
#      the back of a run queue behind runnable clients, while orders wait in its mailbox.
#      Predicts: priority :high -> U_b closer to 1, higher X at saturation.
#
# The flags are set from inside the Broker (via :sys.replace_state, whose function runs
# in the Broker process), so the Broker's code is unchanged. Every run is traced.
# Each variant runs twice, in alternating order, so drift shows up as noise, not effect.
#
# Writes bench/results/broker_flags.csv

alias ExBacktester.Bench
alias ExBacktester.Broker

Logger.configure(level: :warning)

ns = [400, 1000, 1200, 1500, 2000, 4000]
z_set_ms = 1

variants = [
  baseline: [message_queue_data: :on_heap, priority: :normal],
  off_heap: [message_queue_data: :off_heap, priority: :normal],
  high_prio: [message_queue_data: :on_heap, priority: :high],
  both: [message_queue_data: :off_heap, priority: :high]
]

set_flags = fn flags ->
  :sys.replace_state(Broker, fn state ->
    for {flag, value} <- flags, do: Process.flag(flag, value)
    state
  end)

  Process.info(Process.whereis(Broker), [:message_queue_data, :priority])
end

IO.puts("schedulers online: #{System.schedulers_online()} (OTP #{System.otp_release()})\n")

order = Keyword.keys(variants) ++ Enum.reverse(Keyword.keys(variants))

results =
  for {variant, rep} <- Enum.with_index(order), n <- ns do
    flags = Keyword.fetch!(variants, variant)
    actual = set_flags.(flags)
    true = Enum.all?(flags, fn {k, v} -> actual[k] == v end)

    r = Bench.run(n, z_ms: z_set_ms, measure_ms: 3000, trace_broker: true)
    d_b = r.u_broker / r.x_per_s * 1_000_000

    IO.puts(
      String.pad_trailing("#{variant}", 10) <>
        String.pad_leading("#{n}", 6) <>
        String.pad_leading("#{round(r.x_per_s)}", 9) <>
        String.pad_leading("#{Float.round(r.r_us, 1)}", 9) <>
        String.pad_leading("#{Float.round(r.u_broker, 3)}", 7) <>
        String.pad_leading("#{Float.round(d_b, 2)}", 7) <>
        String.pad_leading("#{Float.round(r.u_cpu, 3)}", 7)
    )

    %{variant: variant, rep: div(rep, length(variants)), n: n, x: r.x_per_s, r: r.r_us,
      u_b: r.u_broker, d_b: d_b, u_cpu: r.u_cpu}
  end

set_flags.(variants[:baseline])

IO.puts("\nmean of the two repetitions")
IO.puts(String.pad_trailing("variant", 10) <> String.pad_leading("N", 6) <>
  String.pad_leading("X/s", 9) <> String.pad_leading("R µs", 9) <> String.pad_leading("U_b", 7) <>
  String.pad_leading("D_b µs", 8) <> String.pad_leading("U_cpu", 7) <> String.pad_leading("X spread", 10))

for {variant, _} <- variants, n <- ns do
  rs = Enum.filter(results, &(&1.variant == variant and &1.n == n))
  avg = fn k -> Enum.sum(Enum.map(rs, & &1[k])) / length(rs) end
  xs = Enum.map(rs, & &1.x)

  IO.puts(
    String.pad_trailing("#{variant}", 10) <>
      String.pad_leading("#{n}", 6) <>
      String.pad_leading("#{round(avg.(:x))}", 9) <>
      String.pad_leading("#{Float.round(avg.(:r), 1)}", 9) <>
      String.pad_leading("#{Float.round(avg.(:u_b), 3)}", 7) <>
      String.pad_leading("#{Float.round(avg.(:d_b), 2)}", 8) <>
      String.pad_leading("#{Float.round(avg.(:u_cpu), 3)}", 7) <>
      String.pad_leading("±#{round((Enum.max(xs) - Enum.min(xs)) / 2)}", 10)
  )
end

File.mkdir_p!("bench/results")

File.write!(
  "bench/results/broker_flags.csv",
  Enum.join(
    ["variant,rep,n,x_per_s,r_us,u_broker,d_b_us,u_cpu"
     | Enum.map(results, &Enum.join([&1.variant, &1.rep, &1.n, &1.x, &1.r, &1.u_b, &1.d_b, &1.u_cpu], ","))],
    "\n"
  ) <> "\n"
)

IO.puts("\nwrote bench/results/broker_flags.csv")
