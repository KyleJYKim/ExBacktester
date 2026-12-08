# Step 4: split the Broker into K shards. Does throughput scale until the CPU saturates?
#
#   mix run bench/step4_shards.exs                        # all schedulers
#   elixir --erl "+S 4" -S mix run bench/step4_shards.exs  # 4 schedulers
#
# Each run starts K fresh processes running the Broker's own code; client i
# trades on shard rem(i, K), so each shard holds N/K accounts and sees N/K clients.
# The backtest itself still uses one Broker: this measures whether splitting would pay.
#
# PREDICTION, from step 3 (8 schedulers), written before measuring:
#   one Broker saturates at about 540k orders/s (U_b ≈ 0.92, D_b ≈ 1.7 µs);
#   the CPU, an 8-server station at D_cpu ≈ 8.3 µs per order, at 8 / 8.3 µs ≈ 960k/s.
#   X_max(K) ≈ min(K × 540k, 960k): ≈ 960k from K = 2 on, no gain beyond.
#   Bottleneck: the Broker at K = 1, the CPU from K = 2.
#
# Writes bench/results/shards_s<schedulers>.csv (plot: bench/plot_shards.py).

alias ExBacktester.Bench

Logger.configure(level: :warning)

ks = [1, 2, 3, 4, 8]
ns = [500, 1000, 1500, 2000, 3000, 4000, 6000, 8000]
z_set_ms = 1
m = System.schedulers_online()

IO.puts("schedulers online: #{m} (OTP #{System.otp_release()})\n")

IO.puts(
  String.pad_leading("K", 3) <>
    String.pad_leading("N", 6) <>
    String.pad_leading("X/s", 9) <>
    String.pad_leading("R µs", 9) <>
    String.pad_leading("U_cpu", 7) <>
    String.pad_leading("D_cpu", 7) <>
    String.pad_leading("U_b mean", 9) <>
    String.pad_leading("U_b max", 8) <>
    String.pad_leading("D_b µs", 8) <>
    String.pad_leading("U_s min", 8)
)

rows =
  for k <- ks, n <- ns do
    r = Bench.run(n, z_ms: z_set_ms, measure_ms: 3000, shards: k, trace_broker: true)
    x_s = r.x_per_s / 1_000_000
    # CPU time per order across all schedulers; Broker time per order on its own shard (X/K orders/s each)
    d_cpu = r.u_cpu * m / x_s
    d_b = r.u_broker / (x_s / k)
    u_max = Enum.max(r.u_brokers)
    # A scheduler idle while others are busy means the VM is not using all its
    # cores (seen once mid-sweep: one scheduler at 1.0, three at 0). Flag it.
    u_sched_min = Enum.min(r.u_schedulers)

    IO.puts(
      String.pad_leading("#{k}", 3) <>
        String.pad_leading("#{n}", 6) <>
        String.pad_leading("#{round(r.x_per_s)}", 9) <>
        String.pad_leading("#{Float.round(r.r_us, 1)}", 9) <>
        String.pad_leading("#{Float.round(r.u_cpu, 3)}", 7) <>
        String.pad_leading("#{Float.round(d_cpu, 2)}", 7) <>
        String.pad_leading("#{Float.round(r.u_broker, 3)}", 9) <>
        String.pad_leading("#{Float.round(u_max, 3)}", 8) <>
        String.pad_leading("#{Float.round(d_b, 2)}", 8) <>
        String.pad_leading("#{Float.round(u_sched_min, 2)}", 8) <>
        if(u_sched_min < 0.5 * r.u_cpu, do: "  <- idle scheduler", else: "")
    )

    Enum.join([k, n, r.x_per_s, r.r_us, r.z_us, r.u_cpu, d_cpu, r.u_broker, u_max, d_b, u_sched_min], ",")
  end

File.mkdir_p!("bench/results")

out = "bench/results/shards_s#{m}.csv"

File.write!(
  out,
  Enum.join(["k,n,x_per_s,r_us,z_us,u_cpu,d_cpu_us,u_broker_mean,u_broker_max,d_b_us,u_sched_min" | rows], "\n") <> "\n"
)

IO.puts("\nwrote #{out}")
