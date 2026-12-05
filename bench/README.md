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

Plots: `bench/.venv/bin/python bench/plot_sweep.py` and `bench/plot_utilization.py`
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

## Open questions

* **Why does D_b rise past the knee?** Next suspect: the Broker holds one account
  per client, so its state grows with N (slower map updates, more live data per GC).
  Test: N clients sharing a fixed number of accounts. If D_b stays flat, state size
  is the cause.
* **Where does the last 4% of U_b go?**
* **Step 4:** split the Broker into shards and check that X scales with the number
  of shards until the CPU becomes the bottleneck (8 schedulers ≈ 8.3 µs of CPU per
  order, so about 960k orders/s).
