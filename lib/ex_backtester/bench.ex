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
  Run N concurrent closed-loop clients against the Broker.

  Options:
    * `:z_ms`       - think time in ms (default 1)
    * `:warmup_ms`  - discarded warm-up period (default 500)
    * `:measure_ms` - measured period (default 3000)
    * `:shards`     - if given, start K fresh Broker processes for this run and send
      client i to shard rem(i, K), so each holds N/K accounts. Default: the
      backtest's own Broker.
    * `:trace_broker` - trace the Broker process(es) to measure their busy time
      (default false). Tracing adds work to every schedule-in/out, so compare X with it off.

  Returns a map with the measured X, R, Z, the CPU utilization `u_cpu` (mean over
  schedulers, 0..1) and `u_schedulers` (each scheduler's), and, when traced, `u_brokers` (each Broker process's
  utilization, 0..1), their mean `u_broker`, and `trace_events`.
  """
  def run(n, opts \\ []) do
    z_ms = Keyword.get(opts, :z_ms, 1)
    warmup_ms = Keyword.get(opts, :warmup_ms, 500)
    measure_ms = Keyword.get(opts, :measure_ms, 3_000)
    trace? = Keyword.get(opts, :trace_broker, false)
    shards = Keyword.get(opts, :shards)

    servers = start_brokers(shards)

    clients =
      for i <- 1..n do
        server = Enum.at(servers, rem(i, length(servers)))
        acct = :"bench_#{n}_#{i}"
        :ok = Broker.open_account(server, acct, record_trades: false)
        {server, acct}
      end

    Enum.each(servers, &(:ok = Broker.mark(&1, bar(1.0))))

    start = now()
    measure_from = start + ms(warmup_ms)
    deadline = measure_from + ms(measure_ms)

    pids = Enum.map(servers, &GenServer.whereis/1)
    monitor = Task.async(fn -> monitor(pids, measure_from, deadline, trace?) end)

    stats =
      clients
      |> Enum.map(fn {server, acct} ->
        Task.async(fn ->
          ExBacktester.Bench.Client.run(server, acct, @ticker, z_ms, measure_from, deadline)
        end)
      end)
      |> Task.await_many(:infinity)

    util = Task.await(monitor, :infinity)
    if shards, do: Enum.each(servers, &GenServer.stop/1), else: drop_accounts(Enum.map(clients, &elem(&1, 1)))

    completed = Enum.sum(Enum.map(stats, & &1.completed))
    sum_r = Enum.sum(Enum.map(stats, & &1.sum_r_ns))
    sum_z = Enum.sum(Enum.map(stats, & &1.sum_z_ns))

    %{
      n: n,
      shards: length(servers),
      z_set_ms: z_ms,
      completed: completed,
      x_per_s: completed / (measure_ms / 1_000),
      r_us: safe_div(sum_r, completed) / 1_000,
      z_us: safe_div(sum_z, completed) / 1_000,
      u_cpu: util.u_cpu,
      u_schedulers: util.u_schedulers,
      u_brokers: util.u_brokers,
      u_broker: util.u_brokers && Enum.sum(util.u_brokers) / length(util.u_brokers),
      trace_events: util.trace_events
    }
  end

  # Fresh, unsupervised Broker processes running the Broker's own code.
  # Not linked: a crash in one should fail its clients' calls, not this process.
  defp start_brokers(nil), do: [Broker]

  defp start_brokers(k) when is_integer(k) and k > 0 do
    for _ <- 1..k do
      {:ok, pid} = GenServer.start(Broker, :ok)
      pid
    end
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
  defp monitor(pids, from, deadline, trace?) do
    old_flag = :erlang.system_flag(:scheduler_wall_time, true)
    wait_until(from)

    sched0 = scheduler_wall_time()
    t0 = :erlang.monotonic_time()

    if trace? do
      Enum.each(pids, &:erlang.trace(&1, true, [:running, :monotonic_timestamp, {:tracer, self()}]))
    end

    Process.send_after(self(), :stop, max(div(deadline - now(), 1_000_000), 0))
    # per pid: {start of the open scheduled-in interval or nil, busy time so far}
    busy0 = Map.new(pids, &{&1, {nil, 0}})
    {busy, events} = count_busy(busy0, t0, 0)

    t1 = :erlang.monotonic_time()
    sched1 = scheduler_wall_time()
    :erlang.system_flag(:scheduler_wall_time, old_flag)

    {busy, events} = if trace?, do: stop_trace(busy, t0, t1, events), else: {busy, events}

    %{
      u_cpu: cpu_utilization(sched0, sched1),
      u_schedulers: per_scheduler(sched0, sched1),
      u_brokers: if(trace?, do: Enum.map(pids, fn pid -> elem(busy[pid], 1) / (t1 - t0) end)),
      trace_events: events
    }
  end

  # Busy time of each process = sum of (out - in) over its scheduled-in intervals.
  # If a process's first event is :out, it was already running at t0.
  defp count_busy(busy, t0, events) do
    receive do
      {:trace_ts, pid, kind, _, ts} when kind in [:in, :out] and is_map_key(busy, pid) ->
        count_busy(record(busy, pid, kind, ts, t0), t0, events + 1)

      :stop ->
        {busy, events}
    end
  end

  defp record(busy, pid, :in, ts, _t0), do: Map.update!(busy, pid, fn {_, b} -> {ts, b} end)

  defp record(busy, pid, :out, ts, t0),
    do: Map.update!(busy, pid, fn {in_at, b} -> {nil, b + ts - (in_at || t0)} end)

  # Turn tracing off, then drain the events still on their way: trace_delivered
  # replies only after every earlier trace message of that process has arrived.
  defp stop_trace(busy, t0, t1, events) do
    refs =
      for pid <- Map.keys(busy), into: %{} do
        :erlang.trace(pid, false, [:running])
        {:erlang.trace_delivered(pid), pid}
      end

    drain(busy, refs, t0, t1, events)
  end

  defp drain(busy, refs, _t0, t1, events) when map_size(refs) == 0 do
    # still scheduled in when tracing stopped: count up to t1
    closed = Map.new(busy, fn {pid, {in_at, b}} -> {pid, {nil, if(in_at, do: b + t1 - in_at, else: b)}} end)
    {closed, events}
  end

  defp drain(busy, refs, t0, t1, events) do
    receive do
      {:trace_ts, pid, kind, _, ts} when kind in [:in, :out] and is_map_key(busy, pid) ->
        drain(record(busy, pid, kind, ts, t0), refs, t0, t1, events + 1)

      {:trace_delivered, _pid, ref} when is_map_key(refs, ref) ->
        drain(busy, Map.delete(refs, ref), t0, t1, events)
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

  # Busy fraction of each normal scheduler, by id.
  defp per_scheduler(s0, s1) do
    for {id, {a1, t1}} <- Enum.sort(s1) do
      {a0, t0} = Map.fetch!(s0, id)
      safe_div(a1 - a0, t1 - t0)
    end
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
