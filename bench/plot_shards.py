"""
Plot step 4: does splitting the Broker into K shards raise throughput?

    bench/.venv/bin/python bench/plot_shards.py
    -> bench/results/shards.png

Left: peak throughput (max over N) against K, with 8 and with 4 schedulers,
and the prediction written in step4_shards.exs before measuring.
Right: throughput against clients N for each K, 4 schedulers.
Reads bench/results/shards_s8.csv and shards_s4.csv.
"""

from collections import defaultdict
import csv
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.ticker import FuncFormatter

RESULTS = Path(__file__).parent / "results"


def load(schedulers):
    by_k = defaultdict(list)
    for r in csv.DictReader(open(RESULTS / f"shards_s{schedulers}.csv")):
        by_k[int(r["k"])].append((int(r["n"]), float(r["x_per_s"])))
    return {k: sorted(v) for k, v in sorted(by_k.items())}


s8, s4 = load(8), load(4)
ks = list(s8)

INK, INK2, GRID, SURFACE = "#0b0b0b", "#52514e", "#e1e0d9", "#fcfcfb"
S4, S8 = "#257de0", "#f47230"  # categorical slots 1 and 2: 4 and 8 schedulers
# 4-scheduler K series: one hue, light -> dark as K grows (steps 250..700)
K_RAMP = ["#84b9f3", "#519ced", "#2370cd", "#1757ac", "#0e3d7e"]

plt.rcParams.update(
    {
        "font.size": 10,
        "text.color": INK,
        "axes.labelcolor": INK2,
        "xtick.color": INK2,
        "ytick.color": INK2,
        "axes.edgecolor": GRID,
        "figure.facecolor": SURFACE,
        "axes.facecolor": SURFACE,
    }
)

fig, (ax_k, ax_n) = plt.subplots(1, 2, figsize=(11, 4.6))
thousands = FuncFormatter(lambda v, _: f"{v / 1000:,.0f}k")
marker = dict(lw=2, marker="o", ms=5, markeredgecolor=SURFACE, markeredgewidth=1.5)

# Left: peak X vs K
pred = [min(k * 540_000, 960_000) for k in ks]
ax_k.plot(ks, pred, color=INK2, lw=1.2, ls=(0, (4, 3)), label="prediction: min(K × 540k, 960k)")
for data, color, label, dy in ((s8, S8, "8 schedulers (4 performance + 4 efficiency cores)", 7),
                               (s4, S4, "4 schedulers", -7)):
    peaks = [max(x for _, x in data[k]) for k in ks]
    ax_k.plot(ks, peaks, color=color, label=label, **marker)
    ax_k.annotate(f"{peaks[-1] / 1000:,.0f}k", (ks[-1], peaks[-1]), xytext=(6, dy),
                  textcoords="offset points", va="center", fontsize=9, color=INK)
    ax_k.annotate(f"{peaks[0] / 1000:,.0f}k", (ks[0], peaks[0]), xytext=(-6, 0),
                  textcoords="offset points", va="center", ha="right", fontsize=9, color=INK)
ax_k.set_xticks(ks)
ax_k.set_xlim(0.3, ks[-1] + 1.2)
ax_k.set_ylim(0, 1_250_000)
ax_k.set_xlabel("Broker shards K")
ax_k.set_title("Peak throughput (orders/s, max over N)", loc="left", fontsize=11, color=INK)
ax_k.legend(frameon=False, loc="lower right", fontsize=9)

# Right: X vs N per K, 4 schedulers
for (k, pts), color in zip(s4.items(), K_RAMP):
    n, x = zip(*pts)
    ax_n.plot(n, x, color=color, label=f"K = {k}", **marker)
    if k in (ks[0], ks[-1]):  # the extremes; the legend names the rest
        ax_n.annotate(f"K = {k}", (n[-1], x[-1]), xytext=(6, 0), textcoords="offset points",
                      va="center", fontsize=9, color=INK)
ax_n.set_xscale("log")
ax_n.set_xlim(right=max(n) * 1.6)
ax_n.set_ylim(0, 1_250_000)
ax_n.set_xlabel("Clients N (log scale)")
ax_n.set_title("Throughput vs clients, 4 schedulers (orders/s)", loc="left", fontsize=11, color=INK)
ax_n.legend(frameon=False, loc="upper left", fontsize=9)

for ax in (ax_k, ax_n):
    ax.yaxis.set_major_formatter(thousands)
    ax.grid(True, color=GRID, lw=0.5)
    ax.tick_params(length=0)
    for side in ("top", "right"):
        ax.spines[side].set_visible(False)

fig.suptitle("Splitting the Broker: throughput scales until the CPU saturates near 1M orders/s",
             x=0.01, ha="left", fontsize=11, color=INK)
fig.tight_layout()
out = RESULTS / "shards.png"
fig.savefig(out, dpi=130)
print(f"wrote {out}")
