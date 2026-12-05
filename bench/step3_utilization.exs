# Step 3: find the bottleneck with the utilization law, U_k = X * D_k.
#
#   mix run bench/step3_utilization.exs
#
# Two candidate stations:
#   * Broker process, 1 server:  U_b from tracing its schedule-in/out (exact busy time).
#   * CPU, m servers (m = schedulers online):  U_cpu from scheduler_wall_time.
# The station whose U approaches 1 at the knee is the bottleneck. Rearranged,
# D_k(N) = U_k / X gives each station's demand per order *under that load*,
# so we can see whether the demand is constant (as MVA assumes) or grows with N.
#
# Each N runs twice: once untraced (X, R, U_cpu undisturbed) and once traced (U_b).
# Comparing the two X values shows what tracing costs.
#
# Writes bench/results/utilization.csv (plot: bench/plot_utilization.py).

alias ExBacktester.Bench

Logger.configure(level: :warning)

ns = [1, 2, 5, 10, 20, 50, 100, 200, 400, 700, 1000, 1200, 1500, 2000, 3000, 4000]
z_set_ms = 1
m = System.schedulers_online()

IO.puts("schedulers online: #{m} (OTP #{System.otp_release()})\n")

header = "n,x_per_s,r_us,z_us,u_cpu,d_cpu_us,x_traced_per_s,u_broker,d_b_us,trace_events"

IO.puts(
  String.pad_leading("N", 5) <>
    String.pad_leading("X/s", 9) <>
    String.pad_leading("R µs", 10) <>
    String.pad_leading("U_cpu", 8) <>
    String.pad_leading("D_cpu µs", 10) <>
    String.pad_leading("X_tr/s", 9) <>
    String.pad_leading("U_b", 7) <>
    String.pad_leading("D_b µs", 9) <>
    String.pad_leading("events", 9)
)

per_us = fn u, servers, x_per_s -> if x_per_s > 0, do: u * servers / x_per_s * 1_000_000, else: 0.0 end

rows =
  for n <- ns do
    plain = Bench.run(n, z_ms: z_set_ms, measure_ms: 3000)
    traced = Bench.run(n, z_ms: z_set_ms, measure_ms: 3000, trace_broker: true)

    # D_cpu is CPU time per order summed over all schedulers: Broker + clients + VM.
    d_cpu = per_us.(plain.u_cpu, m, plain.x_per_s)
    d_b = per_us.(traced.u_broker, 1, traced.x_per_s)

    IO.puts(
      String.pad_leading("#{n}", 5) <>
        String.pad_leading("#{round(plain.x_per_s)}", 9) <>
        String.pad_leading("#{Float.round(plain.r_us, 1)}", 10) <>
        String.pad_leading("#{Float.round(plain.u_cpu, 3)}", 8) <>
        String.pad_leading("#{Float.round(d_cpu, 2)}", 10) <>
        String.pad_leading("#{round(traced.x_per_s)}", 9) <>
        String.pad_leading("#{Float.round(traced.u_broker, 3)}", 7) <>
        String.pad_leading("#{Float.round(d_b, 2)}", 9) <>
        String.pad_leading("#{traced.trace_events}", 9)
    )

    Enum.join(
      [
        n,
        plain.x_per_s,
        plain.r_us,
        plain.z_us,
        plain.u_cpu,
        d_cpu,
        traced.x_per_s,
        traced.u_broker,
        d_b,
        traced.trace_events
      ],
      ","
    )
  end

File.mkdir_p!("bench/results")
File.write!("bench/results/utilization.csv", Enum.join([header | rows], "\n") <> "\n")
File.write!("bench/results/utilization_meta.txt", "schedulers=#{m}\nz_set_ms=#{z_set_ms}\n")

IO.puts("\nwrote bench/results/utilization.csv")
