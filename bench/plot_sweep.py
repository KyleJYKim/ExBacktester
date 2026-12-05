"""
Plot the step-2 sweep: measured X(N) and R(N) against the bounds and MVA.

    python3 bench/plot_sweep.py # reads bench/results/sweep.csv
    -> bench/results/sweep.png

Two panels (throughput, response time), never one chart with two y-axes.
"""

import csv
import sys
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt

RESULTS = Path(__file__).parent / "results"
csv_path = Path(sys.argv[1]) if len(sys.argv) > 1 else RESULTS / "sweep.csv"

rows = list(csv.DictReader(open(csv_path)))
calib = dict(
    line.strip().split("=", 1)
    for line in open(RESULTS / "calibration.txt")
    if "=" in line
)
d_b = float(calib["d_b_us"])
z = float(calib["z_us"])
knee = (d_b + z) / d_b

n = [int(r["n"]) for r in rows]
col = lambda k: [float(r[k]) for r in rows]

INK, INK2, GRID, SURFACE = "#0b0b0b", "#52514e", "#e1e0d9", "#fcfcfb"
MEASURED, MVA = "#2a78d6", "#eb6834" # categorical slots 1 and 2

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

fig, (ax_x, ax_r) = plt.subplots(1, 2, figsize=(11, 4.4))

panels = [
    (ax_x, "x_per_s", "x_bound", "x_mva", "Throughput X (orders/s)", False),
    (ax_r, "r_us", "r_bound", "r_mva", "Response time R (µs)", True),
]

for ax, measured, bound, mva, ylabel, logy in panels:
    ax.plot(n, col(bound), color=INK2, lw=1.2, ls=(0, (4, 3)), label="asymptotic bound")
    ax.plot(n, col(mva), color=MVA, lw=2, label="MVA model")
    ax.plot(
        n,
        col(measured),
        color=MEASURED,
        lw=2,
        marker="o",
        ms=5,
        markeredgecolor=SURFACE,
        markeredgewidth=1.5,
        label="measured",
    )
    ax.axvline(knee, color=INK2, lw=0.8)
    ax.text(knee * 1.08, 0.04, f"N* ≈ {knee:.0f}", transform=ax.get_xaxis_transform(), color=INK2, va="bottom", fontsize=9)
    ax.set_xscale("log")
    if logy:
        ax.set_yscale("log")
    ax.set_xlabel("Clients N (log scale)")
    ax.set_title(ylabel, loc="left", fontsize=11, color=INK)
    ax.grid(True, color=GRID, lw=0.5)
    ax.tick_params(length=0)
    for side in ("top", "right"):
        ax.spines[side].set_visible(False)
        
ax_x.legend(frameon=False, loc="upper left")
fig.suptitle(
    f"Broker as a single-server station (D_b = {d_b:.2f} µs, Z = {z:.0f} µs, "
    f"{calib.get('schedulers', '?')} schedulers)",
    x=0.01, ha="left", fontsize=11, color=INK,
)
fig.tight_layout()
out = csv_path.with_suffix(".png")
fig.savefig(out, dpi=130)
print(f"wrote {out}")
