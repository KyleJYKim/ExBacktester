"""
Plot step 3: which station saturates, and how the Broker's demand moves with load.

    bench/.venv/bin/python bench/plot_utilization.py  # reads bench/results/utilization.csv
    -> bench/results/utilization.png

Left: utilization of the two candidate bottlenecks (Broker process, CPU).
Right: the Broker's demand per order under load, D_b(N) = U_b / X,
against the one-client hot calibration from step 2.
Two panels, never one chart with two y-axes.
"""

import csv
import sys
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt
from matplotlib.ticker import FixedLocator, NullLocator

RESULTS = Path(__file__).parent / "results"
csv_path = Path(sys.argv[1]) if len(sys.argv) > 1 else RESULTS / "utilization.csv"

rows = list(csv.DictReader(open(csv_path)))
meta = dict(
    line.strip().split("=", 1) for line in open(RESULTS / "utilization_meta.txt") if "=" in line
)
calib_path = RESULTS / "calibration.txt"
calib = (
    dict(line.strip().split("=", 1) for line in open(calib_path) if "=" in line)
    if calib_path.exists()
    else {}
)

n = [int(r["n"]) for r in rows]
col = lambda k: [float(r[k]) for r in rows]
x = col("x_per_s")
peak = max(range(len(n)), key=lambda i: x[i])

INK, INK2, GRID, SURFACE = "#0b0b0b", "#52514e", "#e1e0d9", "#fcfcfb"
BROKER, CPU = "#2a78d6", "#eb6834"  # categorical slots 1 and 2 (validated)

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

fig, (ax_u, ax_d) = plt.subplots(1, 2, figsize=(11, 4.4))
marker = dict(lw=2, marker="o", ms=5, markeredgecolor=SURFACE, markeredgewidth=1.5)

# Utilization
u_b, u_cpu = col("u_broker"), col("u_cpu")
ax_u.axhline(1.0, color=INK2, lw=1.2, ls=(0, (4, 3)))
ax_u.text(1, 1.015, "saturated (U = 1)", color=INK2, fontsize=9, va="bottom")
ax_u.plot(n, u_b, color=BROKER, label="Broker process (1 server)", **marker)
ax_u.plot(n, u_cpu, color=CPU, label=f"CPU ({meta.get('schedulers', '?')} schedulers, mean)", **marker)
ax_u.annotate(f"{u_b[-1]:.2f}", (n[-1], u_b[-1]), xytext=(6, 0), textcoords="offset points",
              va="center", color=INK, fontsize=9)
ax_u.annotate(f"{u_cpu[-1]:.2f}", (n[-1], u_cpu[-1]), xytext=(6, 0), textcoords="offset points",
              va="center", color=INK, fontsize=9)
ax_u.set_ylim(0, 1.1)
ax_u.set_title("Utilization U", loc="left", fontsize=11, color=INK)
ax_u.legend(frameon=False, loc="upper left", bbox_to_anchor=(0, 0.93))

# Broker demand under load
d_b = col("d_b_us")
ax_d.plot(n, d_b, color=BROKER, **marker)
if "d_b_us" in calib:
    hot = float(calib["d_b_us"])
    ax_d.axhline(hot, color=INK2, lw=1.2, ls=(0, (4, 3)))
    ax_d.text(1, hot * 1.06, f"one client, Z = 0 (step 2): {hot:.2f} µs", color=INK2, fontsize=9, va="bottom")
ax_d.annotate(
    f"min {min(d_b):.2f} µs",
    (n[d_b.index(min(d_b))], min(d_b)),
    xytext=(8, -14), textcoords="offset points", ha="left", color=INK, fontsize=9,
)
ax_d.set_yscale("log")
ax_d.set_ylim(1, max(d_b) * 1.3)
ax_d.yaxis.set_major_locator(FixedLocator([1, 1.5, 2, 3, 5, 10]))
ax_d.yaxis.set_minor_locator(NullLocator())
ax_d.yaxis.set_major_formatter(lambda v, _: f"{v:g}")
ax_d.set_title("Broker demand per order, D_b = U_b / X (µs)", loc="left", fontsize=11, color=INK)

for ax in (ax_u, ax_d):
    ax.axvline(n[peak], color=INK2, lw=0.8)
    ax.text(n[peak] * 0.92, 0.97, f"peak X at N = {n[peak]}", transform=ax.get_xaxis_transform(),
            color=INK2, va="top", ha="right", fontsize=9)
    ax.set_xscale("log")
    ax.set_xlabel("Clients N (log scale)")
    ax.grid(True, color=GRID, lw=0.5)
    ax.tick_params(length=0)
    for side in ("top", "right"):
        ax.spines[side].set_visible(False)

fig.suptitle(
    f"Which station saturates? Peak X = {x[peak]:,.0f} orders/s at N = {n[peak]}",
    x=0.01, ha="left", fontsize=11, color=INK,
)
fig.tight_layout()
out = csv_path.with_suffix(".png")
fig.savefig(out, dpi=130)
print(f"wrote {out}")
