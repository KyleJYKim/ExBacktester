# Broker benchmark: the Broker as a queueing station

The backtest itself is synchronous: one DataFeed, a few strategies, one Broker.
These experiments ask a different question: if many clients traded through the
Broker at once, how much could it take, and what limits it?

The setup is a **closed interactive system** (course notes, ch. 3):

* N clients (`ExBacktester.Bench.Client`), each looping: think for Z (`Process.sleep`),
  call `Broker.order/4`, wait for the reply. The time from call to reply is R.
* The Broker's mailbox is the queue, its process the single server.
* X is completed orders per second.

The model (`ExBacktester.Bench.Model`) gives the asymptotic bounds, the knee
N\* = (D + Z) / D_b, and exact MVA. `test/model_test.exs` checks it against the
notes' Examples 3.7 and 3.8.

All runs below: 8 schedulers, OTP 28, Z set to 1 ms (measured ≈ 2 ms), 3 s measured
after 0.5 s warm-up. Results are in `bench/results/`.

| Step | Script | Plot / data |
|---|---|---|
| 1. Service demand | `step1_service_demand.exs` | printed only |
| 2. Sweep N against the model | `step2_sweep.exs` | `results/sweep.png`, `sweep.csv` |
| 3. Utilization: which station saturates | `step3_utilization.exs` | `results/utilization.png`, `utilization.csv` |
| 3b. Broker process flags | `step3b_broker_flags.exs` | `results/broker_flags.csv` |
| 4. Split the Broker into K shards | `step4_shards.exs` | `results/shards.png`, `shards_s8.csv`, `shards_s4.csv` |

Plots: `bench/.venv/bin/python bench/plot_sweep.py` (also `plot_utilization.py`, `plot_shards.py`)
(the venv only needs matplotlib).

## Step 2: how good is a prediction from one client?

Calibrating with one client and Z = 0 gave D_b = 1.32 µs, so the model predicted
X_max = 1 / D_b ≈ 759k orders/s and a knee at N\* ≈ 1,538.

![sweep](results/sweep.png)

* **Below the knee the model is right.** Up to N = 1,000, X follows the light-load
  bound N / (D + Z) within 1.5%. The interactive response time law N = X (R + Z)
  holds within 0.3% at every N, so the client-side measurements can be trusted.
* **The ceiling is wrong.** X peaks around 530k/s, about 70% of 1 / D_b, then sags
  as N grows. A one-client calibration has warm caches and no contention; under
  load an order costs more.
* **R is about 10× the model at low N.** Each client sleeps, so every order has to
  wake an idle Broker. The model has no term for that.

### Why the mailbox column was dropped

Step 2 originally sampled the Broker's mailbox length every 1 ms and derived the
waiting time W = Q / X (Little's law). At N = 50–200 that gave W > R, which is
impossible: waiting is part of the response time. Little's law holds exactly, so
the sampled Q was not the time-average queue length. The sampler woke on the same
1 ms timer as the clients and ran on the same schedulers, so it was not an
independent observer, and PASTA does not apply. Step 3 measures without sampling.

## Step 3: which station saturates?

Two resources could be the bottleneck. The utilization law U_k = X · D_k says the
one approaching U = 1 at the knee is it.

* **Broker process** (1 server): its exact busy time, from tracing when the VM
  schedules it in and out (`Bench.run(n, trace_broker: true)`).
* **CPU** (8 servers): `:erlang.statistics(:scheduler_wall_time)`, which the VM
  accumulates continuously.

Tracing costs little: the Broker stays scheduled in across bursts of orders, so
there are far fewer events than orders, and X with tracing on is within 1–2% of X
with it off.

![utilization](results/utilization.png)

| N | X/s | U_b (Broker) | U_cpu | D_b = U_b / X |
|---:|---:|---:|---:|---:|
| 1 | 500 | 0.005 | 0.001 | 10.76 µs |
| 400 | 196k | 0.39 | 0.21 | 1.94 µs |
| 1,200 (peak) | 535k | 0.91 | 0.55 | 1.69 µs |
| 4,000 | 469k | 0.93 | 0.51 | 2.01 µs |

* **The Broker is the bottleneck.** It levels off at U_b ≈ 0.92 while the CPU is
  about half busy. Splitting the Broker into several processes should help; adding
  cores alone would not.
* **The demand is not constant**, which MVA assumes:
  * at N = 1 it is about 10.8 µs: each order schedules the Broker in twice, once
    for the call and once more about 2 µs later, most likely for the client's
    demonitor signal;
  * it falls to 1.69 µs at the peak, as busy periods spread those fixed costs;
  * past the peak it rises about 19%, to 2.0 µs. With U_b flat, that rise is what
    the drop in X is made of. (D_b is computed as U_b / X, so this decomposes the
    drop; it is not independent evidence for a cause.)
* **The one-client calibration is optimistic.** No load got below 1.69 µs, against
  1.32 µs calibrated.
* **The Broker never reaches U = 1.** About 8% of its capacity goes unused even
  with orders waiting.

Bench runs used to leave their accounts in the Broker (about 15k by the end of a
sweep). They are now removed after each run; that changed nothing measurable.

## Step 3b: testing two explanations

Each flag is set inside the Broker process (through `:sys.replace_state/2`), so the
Broker's code is unchanged. Each variant ran twice, in alternating order; ± is half
the gap between the two runs.

| Variant | X at N=1500 | X at N=2000 | X at N=4000 | U_b (sat.) | D_b, N=1500 → 4000 |
|---|---:|---:|---:|---:|---:|
| baseline | 542k ±2k | 506k ±1k | 473k ±6k | 0.91–0.93 | 1.69 → 1.97 µs |
| `message_queue_data: :off_heap` | 563k ±4k | 537k ±2k | 489k ±1k | 0.94–0.95 | 1.67 → 1.95 µs |
| `priority: :high` | 544k ±2k | 504k ±11k | 485k ±5k | 0.94–0.95 | 1.73 → 1.96 µs |
| both | 576k ±5k | 541k ±8k | 505k ±5k | 0.96 | 1.67 → 1.91 µs |

* **"A long mailbox makes each order cost more": rejected.** With the mailbox off
  the heap, D_b still rises past the knee almost exactly as before. Off-heap does
  raise U_b and gives 4–6% more throughput, just above the noise.
* **"The Broker loses time waiting behind clients after preemption": partly.** High
  priority raises U_b to about 0.94, but throughput barely moves.
* **Both together** are best: U_b 0.96 and 6–8% more throughput past the knee,
  peaking at 576k orders/s. U_b still does not reach 1, and D_b still rises.

## Step 4: split the Broker into shards

Each run starts K fresh processes running the Broker's own code
(`Bench.run(n, shards: k)`); client i trades on shard rem(i, K), so each shard
holds N/K accounts. The backtest itself still uses one Broker.

**Prediction, written before measuring** (from step 3, 8 schedulers): one Broker
saturates at about 540k orders/s; the CPU, 8 servers at D_cpu ≈ 8.3 µs of CPU per
order, at about 960k/s. So X_max(K) ≈ min(K × 540k, 960k): the CPU becomes the
bottleneck at K = 2, and more shards add nothing.

![shards](results/shards.png)

Peak throughput (max over N = 500..8,000):

| K | 8 schedulers | 4 schedulers | prediction |
|---:|---:|---:|---:|
| 1 | 507k | 669k | 540k |
| 2 | 802k | 916k | 960k |
| 3 | 893k | 993k | 960k |
| 4 | 996k | 1,010k | 960k |
| 8 | 1,088k | 1,063k | 960k |

* **Splitting works, up to the CPU.** Throughput roughly doubles from K = 1 to the
  ceiling near 1M orders/s, where every scheduler is busy (U_cpu = 1.0). The
  ceiling was predicted within about 10%.
* **The scaling was slower than predicted with 8 schedulers.** At K = 2 the
  shards were still the bottleneck (U_b ≈ 0.88, U_cpu ≈ 0.82), because each
  shard's demand rose from 1.8 µs at K = 1 to 2.2 µs at K = 2 and 2.7 µs at K = 4.
* **Why: the 8 "servers" are not equal.** This Mac is an Apple M1 with 4
  performance and 4 efficiency cores. With 4 schedulers instead of 8:
  * one Broker gets 669k orders/s instead of 507k (+32%); its demand drops from
    1.8 to 1.3 µs;
  * each shard's demand stays near 1.2–1.35 µs at the peak for every K, so shards
    no longer slow each other down;
  * the CPU needs about 4 µs per order instead of about 8, and 4 schedulers reach
    the same ceiling at K = 3 that 8 reach only at K = 8. The efficiency cores add
    at most about 5–8%.

  macOS does not let a program pin threads to cores, so this is consistent with
  the efficiency-core explanation but does not prove it; fewer schedulers also
  means less moving of work between them.
* **With equal cores the simple model holds.** With 4 schedulers,
  X_max(1) = U_b / D_b = 0.88 / 1.32 µs ≈ 667k (measured 669k), and the CPU limit
  4 / D_cpu ≈ 4 / 3.96 µs ≈ 1.01M (measured 1.01–1.06M).
* **Past the peak, throughput still falls for every K.** Both the CPU time per
  order (about 3.9 → 5.4 µs with 4 schedulers) and each shard's demand rise with N.

One 4-scheduler sweep went bad partway through: from one run on, exactly one
scheduler was busy (U_cpu = 0.25) and throughput collapsed. The same sequence in a
fresh VM did not reproduce it, and the Mac was on AC power with no thermal
throttling. The cause is unknown. The script now records each run's least-busy
scheduler and flags any run with an idle one; the sweep in `shards_s4.csv` is a
clean rerun.

## Open questions

* **Why does D_b rise past the knee?** Step 4 makes state size unlikely. At K = 8,
  N = 8,000 each shard holds 1,000 accounts, the same as one Broker at N = 1,000,
  yet its demand is 2.1 µs instead of 1.4 µs (4 schedulers; 3.3 vs 1.8 µs with 8).
  The demand follows the total number of clients, not the shard's own state, so the
  cause looks system-wide: more processes competing for caches and schedulers.
* **Where does the last 4–10% of U_b go?**
* **Why did one sweep end up running on a single scheduler?**
