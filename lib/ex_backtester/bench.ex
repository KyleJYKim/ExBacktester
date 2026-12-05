defmodule ExBacktester.Bench do
  @moduledoc """
  Performance experiments on the Broker, treated as a queueing station.

  This module measures; it does not change how backtests run. The backtest
  itself stays synchronous and deterministic. Here we deliberately load the
  Broker from many concurrent clients to study it as a single-server FCFS queue
  (its mailbox is the queue, its process is the server).

  Notation:

    * N - number of clients (multiprogramming level), fixed per run
    * Z - mean think time per cycle
    * R - mean response time of one Broker call
    * X - system throughput, completed orders per second
    * S - Broker service time per visit
    * V - visits to the Broker per cycle (here 1)
    * D - service demand, D = V * S
    * U - utilization of a resource, U_k = X * D_k (utilization law)

  Two resources can be the bottleneck, so `run/2` measures the utilization of each:

    * the Broker process, a single server. Its busy time comes from tracing when the
      VM schedules it in and out, so U_b is exact, not sampled.
    * the CPU, an m-server station (m = schedulers online). Its busy fraction comes from
      `:erlang.statistics(:scheduler_wall_time)`, which the VM accumulates continuously.

  Neither uses periodic sampling. A sampler that wakes on a timer is not independent
  of the system (it shares the clients' timer and schedulers), so by PASTA it does not
  see time averages; the old mailbox sampler gave W > R at N = 50..200.
  """

  alias ExBacktester.{Bar, Broker}

  @ticker "BENCH"

  # Step 1a: pure service time

  @doc """
  Pure service time S: run `Broker.handle_call/3` as a plain function on a local state, with no processes and no messages.
  This isolates the work the Broker does per order (the money arithmetic and map updates).

  Returns the mean in microseconds.
  """
  def service_time(iterations \\1_000_000) do
    {:ok, state} = Broker.init(:ok)
    from = {self(), make_ref()}
    {:reply, :ok, state} = Broker.handle_call({:open_account, :s, [record_trades: false]}, from, state)
    {:reply, :ok, state} = Broker.handle_call({:mark, bar(1.0)}, from, state)

    # Warm up so the JIT / caches are in a steady state before timing.
    _ = loop_service(state, from, 50_000)

    t0 = now()
    _ = loop_service(state, from, iterations)
    (now() - t0) / iterations / 1_000
  end

  defp loop_service(state, _from, 0), do: state

  defp loop_service(state, from, n) do
    side = if rem(n, 2) == 0, do: :buy, else: :sell
    {:reply, {:ok, _}, state} = Broker.handle_call({:order, :s, side, @ticker, 1}, from, state)
    loop_service(state, from, n - 1)
  end

  # Step 1b and later: closed-loop runs

  @doc """
  Run N concurrent closed-loop clients against the live Broker.

  Options:
    * `:z_ms`       - think time in ms (default 1)
    * `:warmup_ms`  - discarded warm-up period (default 500)
    * `:measure_ms` - measured period (default 3000)
    * `:trace_broker` - trace the Broker to measure U_b (default false). Tracing adds
      work to every schedule-in/out of the Broker, so compare X with it off.

  Returns a map with the measured X, R, Z, the CPU utilization `u_cpu` (mean over
  schedulers, 0..1) and, when traced, the Broker utilization `u_broker` (0..1) and
  the number of trace events `trace_events`.
  """
  def run(n, opts \\ []) do
    z_ms = Keyword.get(opts, :z_ms, 1)
    warmup_ms = Keyword.get(opts, :warmup_ms, 500)
    measure_ms = Keyword.get(opts, :measure_ms, 3_000)
    trace? = Keyword.get(opts, :trace_broker, false)

    accounts = for i <- 1..n, do: :"bench_#{n}_#{i}"
    Enum.each(accounts, &Broker.open_account(&1, record_trades: false))
    :ok = Broker.mark(bar(1.0))

    start = now()
    measure_from = start + ms(warmup_ms)
    deadline = measure_from + ms(measure_ms)

    monitor = Task.async(fn -> monitor(measure_from, deadline, trace?) end)

    stats =
      accounts |> Enum.map(fn acct ->
        Task.async(fn ->
          ExBacktester.Bench.Client.run(acct, @ticker, z_ms, measure_from, deadline)
        end)
      end)
      |> Task.await_many(:infinity)

    util = Task.await(monitor, :infinity)
    drop_accounts(accounts)

    completed = Enum.sum(Enum.map(stats, & &1.completed))
    sum_r = Enum.sum(Enum.map(stats, & &1.sum_r_ns))
    sum_z = Enum.sum(Enum.map(stats, & &1.sum_z_ns))

    %{
      n: n,
      z_set_ms: z_ms,
      completed: completed,
      x_per_s: completed / (measure_ms / 1_000),
      r_us: safe_div(sum_r, completed) / 1_000,
      z_us: safe_div(sum_z, completed) / 1_000,
      u_cpu: util.u_cpu,
      u_broker: util.u_broker,
      trace_events: util.trace_events
    }
  end

  # The Broker has no close_account: it never needs one in a backtest. Without this,
  # every run's accounts stay in its state, so later runs pay GC and map costs for
  # all earlier ones (about 15k accounts by the end of a sweep).
  defp drop_accounts(accounts) do
    pid = Process.whereis(Broker)
    :sys.replace_state(pid, fn state -> %{state | accounts: Map.drop(state.accounts, accounts)} end)
    :erlang.garbage_collect(pid)
  end

  # Utilization over the measured window [from, deadline].
  #
  # The scheduler_wall_time flag belongs to the process that sets it (it is turned
  # off when that process exits), so this process both sets it and reads it.
  defp monitor(from, deadline, trace?) do
    pid = Process.whereis(Broker)
    old_flag = :erlang.system_flag(:scheduler_wall_time, true)
    wait_until(from)

    sched0 = scheduler_wall_time()
    t0 = :erlang.monotonic_time()
    if trace?, do: :erlang.trace(pid, true, [:running, :monotonic_timestamp, {:tracer, self()}])

    Process.send_after(self(), :stop, max(div(deadline - now(), 1_000_000), 0))
    {busy, events} = if trace?, do: count_busy(pid, t0, nil, 0, 0), else: wait_stop()

    t1 = :erlang.monotonic_time()
    sched1 = scheduler_wall_time()
    :erlang.system_flag(:scheduler_wall_time, old_flag)

    {busy, events} = if trace?, do: stop_trace(pid, t0, t1, busy, events), else: {busy, events}

    %{
      u_cpu: cpu_utilization(sched0, sched1),
      u_broker: if(trace?, do: busy / (t1 - t0)),
      trace_events: events
    }
  end

  defp wait_stop do
    receive do
      :stop -> {nil, 0}
    end
  end

  # Busy time = sum of (out - in) over the Broker's scheduled-in intervals.
  # `in_at` is the open interval's start; nil while the Broker is scheduled out.
  # If the first event is :out, the Broker was already running at t0.
  defp count_busy(pid, t0, in_at, busy, events) do
    receive do
      {:trace_ts, ^pid, :in, _, ts} ->
        count_busy(pid, t0, ts, busy, events + 1)

      {:trace_ts, ^pid, :out, _, ts} ->
        count_busy(pid, t0, nil, busy + ts - (in_at || t0), events + 1)

      :stop ->
        {{in_at, busy}, events}
    end
  end

  # Turn tracing off, then drain the events still on their way: trace_delivered
  # replies only after every earlier trace message has reached this process.
  defp stop_trace(pid, t0, t1, {in_at, busy}, events) do
    :erlang.trace(pid, false, [:running])
    ref = :erlang.trace_delivered(pid)
    drain(pid, ref, {t0, t1}, in_at, busy, events)
  end

  defp drain(pid, ref, {t0, t1} = window, in_at, busy, events) do
    receive do
      {:trace_ts, ^pid, :in, _, ts} ->
        drain(pid, ref, window, ts, busy, events + 1)

      {:trace_ts, ^pid, :out, _, ts} ->
        drain(pid, ref, window, nil, busy + ts - (in_at || t0), events + 1)

      {:trace_delivered, ^pid, ^ref} ->
        # still scheduled in when tracing stopped: count up to t1
        {if(in_at, do: busy + t1 - in_at, else: busy), events}
    end
  end

  # Normal schedulers only; dirty schedulers do not run the Broker or the clients.
  defp scheduler_wall_time do
    normal = :erlang.system_info(:schedulers)

    for {id, active, total} <- :erlang.statistics(:scheduler_wall_time), id <= normal,
        into: %{},
        do: {id, {active, total}}
  end

  defp cpu_utilization(s0, s1) do
    {active, total} =
      Enum.reduce(s1, {0, 0}, fn {id, {a1, t1}}, {a, t} ->
        {a0, t0} = Map.fetch!(s0, id)
        {a + a1 - a0, t + t1 - t0}
      end)

    safe_div(active, total)
  end

  defp wait_until(t) do
    remaining = t - now()
    if remaining > 0, do: Process.sleep(div(remaining, 1_000_000) + 1)
  end

  # helpers

  defp bar(close) do
    %Bar{
      ticker: @ticker,
      date: ~D[2024-01-02],
      open: close,
      high: close,
      low: close,
      close: close,
      volume: 1
    }
  end

  defp now, do: System.monotonic_time(:nanosecond)
  defp ms(x), do: x * 1_000_000
  defp safe_div(_a, 0), do: 0.0
  defp safe_div(a, b), do: a / b
end
