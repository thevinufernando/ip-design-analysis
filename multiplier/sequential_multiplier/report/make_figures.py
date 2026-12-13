#!/usr/bin/env python3
"""
make_figures.py - regenerate the figures of REPORT.md (sequential multipliers).

  python multiplier/sequential_multiplier/report/make_figures.py

Reads ../results/quartus_sweep.csv (this project) and, for comparison,
../../shift_and_add_core/results/quartus_sweep.csv (combinational array).
Writes SVG files to figures/.  Needs matplotlib + numpy.
"""
from __future__ import annotations

import csv
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
from matplotlib.ticker import FuncFormatter, NullFormatter  # noqa: E402

PLAIN = FuncFormatter(lambda v, _: f"{v:,.0f}" if v >= 1 else f"{v:g}")


def plain_log(axis, ticks):
    """log axis with readable plain-number ticks"""
    axis.set_major_formatter(PLAIN)
    axis.set_minor_formatter(NullFormatter())
    axis.set_ticks(ticks)

HERE = Path(__file__).resolve().parent
RES = HERE.parent / "results"
COMB = HERE.parent.parent / "shift_and_add_core" / "results" / "quartus_sweep.csv"
OUT = HERE / "figures"
DEVICE_LES = 22320

# reference data-viz palette (categorical slots 1-5, fixed order) + neutral
C = {"v1": "#257de0", "v2": "#f47230", "r2": "#00b894", "r4": "#f2a600", "r8": "#ee7fac",
     "comb": "#666666"}
NAMES = {"v1": "v1 textbook", "v2": "v2 single adder (= radix k=1)", "r2": "radix k=2",
         "r4": "radix k=4", "r8": "radix k=8", "comb": "combinational array"}
SHORT = {"v1": "v1", "v2": "v2", "r2": "k=2", "r4": "k=4", "r8": "k=8", "comb": "comb."}
WIDTHS = [8, 16, 32, 64, 128]

plt.rcParams.update({
    "font.family": "sans-serif", "font.size": 10, "axes.edgecolor": "#bdbdbd",
    "axes.labelcolor": "#191919", "xtick.color": "#666666", "ytick.color": "#666666",
    "axes.grid": True, "grid.color": "#e8e8e8", "grid.linewidth": 0.8,
    "axes.spines.top": False, "axes.spines.right": False, "svg.fonttype": "none",
    "figure.facecolor": "white", "axes.facecolor": "white",
})


def load() -> dict:
    """design key -> {W: metrics} for the W x W unsigned configurations."""
    d: dict = {k: {} for k in C}
    for r in csv.DictReader(open(RES / "quartus_sweep.csv")):
        if r["A_SIGNED"] != "0" or r["B_SIGNED"] != "0" or r["WA"] != r["WB"] or r["AUTO_SWAP"] != "1":
            continue
        v, k, w = int(r["VARIANT"]), int(r["BITS_PER_CYCLE"]), int(r["WA"])
        key = {1: "v1", 2: "v2"}.get(v) if v != 3 else {2: "r2", 4: "r4", 8: "r8"}.get(k)
        if key is None:
            continue
        kk = k if v == 3 else 1
        cyc = w // kk + 1
        f = float(r["sta_slow_85c_fmax_mhz"])
        d[key][w] = {"le": int(r["le_total"]), "fmax": f, "cyc": cyc, "lat": cyc * 1000 / f,
                     "mops": f / cyc}
    for r in csv.DictReader(open(COMB)):
        if r["SIGNED"] == "0" and r["ARCH"] == "1":
            w = int(r["WIDTH"])
            if r["status"] == "ok":
                f = float(r["sta_slow_85c_fmax_mhz"])
                d["comb"][w] = {"le": int(r["le_total"]), "fmax": f, "cyc": 1, "lat": 1000 / f, "mops": f}
            else:
                d["comb"][w] = {"le": int(r["map_le_estimate"]), "fmax": None, "cyc": 1, "lat": None,
                                "mops": None, "nofit": True}
    return d


def end_label(ax, key, x, y, dy=0):
    ax.annotate(SHORT[key], (x, y), xytext=(6, dy), textcoords="offset points", va="center",
                fontsize=9, color="#191919")


def finish_xaxis(ax):
    ax.set_xscale("log", base=2)
    ax.set_xticks(WIDTHS)
    ax.set_xticklabels([str(w) for w in WIDTHS])
    ax.set_xlim(7, 175)
    ax.set_xlabel("operand width W (W x W)")


# ---------------------------------------------------------------- figure 1
def fig_area(d):
    fig, ax = plt.subplots(figsize=(7.6, 4.2))
    offs = {"comb": 0, "r8": 0, "r4": 0, "v1": 6, "r2": -6, "v2": 0}
    for key in ("comb", "r8", "r4", "v1", "r2", "v2"):
        pts = sorted(d[key].items())
        xs = [w for w, m in pts]
        ys = [m["le"] for w, m in pts]
        ls = "--" if key == "comb" else "-"
        ax.plot(xs, ys, ls, color=C[key], lw=2, marker="o", ms=5, label=NAMES[key],
                markerfacecolor=C[key] if key != "comb" else "white")
        end_label(ax, key, xs[-1], ys[-1], offs[key])
    ax.axhline(DEVICE_LES, color="#191919", lw=1, ls=":")
    ax.text(7.3, DEVICE_LES * 1.15, "EP4CE22 capacity 22,320 LEs", fontsize=9, color="#666666")
    ax.annotate("does not fit", (128, d["comb"][128]["le"]), xytext=(-70, -4),
                textcoords="offset points", fontsize=9, color="#666666")
    ax.set_yscale("log")
    plain_log(ax.yaxis, [30, 100, 300, 1000, 3000, 10000, 30000])
    ax.set_ylabel("logic elements (log scale)")
    finish_xaxis(ax)
    ax.set_title("Cost: logic elements vs operand width", loc="left", fontsize=11, fontweight="bold")
    ax.legend(frameon=False, fontsize=8.5, loc="upper left", bbox_to_anchor=(0.0, 0.92))
    fig.tight_layout()
    fig.savefig(OUT / "area_vs_width.svg")
    return fig


# ---------------------------------------------------------------- figure 2
def fig_fmax(d):
    fig, ax = plt.subplots(figsize=(7.6, 4.2))
    offs = {"v2": 4, "v1": -6, "r2": 6, "r4": 0, "r8": 0, "comb": 0}
    for key in ("v2", "r2", "v1", "r4", "r8", "comb"):
        pts = sorted((w, m) for w, m in d[key].items() if m["fmax"])
        xs = [w for w, m in pts]
        ys = [m["fmax"] for w, m in pts]
        ax.plot(xs, ys, "--" if key == "comb" else "-", color=C[key], lw=2, marker="o", ms=5,
                label=NAMES[key], markerfacecolor=C[key] if key != "comb" else "white")
    ax.axhline(50, color="#191919", lw=1, ls=":")
    ax.text(150, 40, "board\nclock\n50 MHz", fontsize=8.5, color="#666666", ha="center", va="top")
    ax.legend(frameon=False, fontsize=8.5, loc="upper right")
    ax.set_ylabel("Fmax, slow 85 °C corner (MHz)")
    ax.set_ylim(0, 360)
    finish_xaxis(ax)
    ax.set_title("Worst-case clock frequency vs operand width", loc="left", fontsize=11, fontweight="bold")
    fig.tight_layout()
    fig.savefig(OUT / "fmax_vs_width.svg")
    return fig


# ---------------------------------------------------------------- figure 3
def fig_tradeoff(d):
    fig, axes = plt.subplots(1, 2, figsize=(9.2, 4.2))
    for ax, w in zip(axes, (32, 128)):
        pts = []
        for key in ("v1", "v2", "r2", "r4", "r8", "comb"):
            m = d[key].get(w)
            if not m or m.get("nofit"):
                continue
            pts.append((m["le"], m["lat"], key))
            ax.scatter(m["le"], m["lat"], s=60, color=C[key], zorder=3,
                       edgecolor="white", linewidth=1.5)
            ax.annotate(SHORT[key], (m["le"], m["lat"]), xytext=(7, 4), textcoords="offset points",
                        fontsize=9)
        # Pareto front: no other design is both smaller and faster
        front = sorted(p for p in pts if not any(q[0] <= p[0] and q[1] < p[1] or
                                                 q[0] < p[0] and q[1] <= p[1] for q in pts))
        ax.plot([p[0] for p in front], [p[1] for p in front], color="#bdbdbd", lw=1, zorder=1)
        ax.set_xscale("log")
        ax.set_yscale("log")
        plain_log(ax.xaxis, [100, 200, 500, 1000, 2000] if w == 32 else [400, 700, 1000, 2000])
        plain_log(ax.yaxis, [50, 100, 200] if w == 32 else [400, 700, 1000, 2000])
        ax.set_xlabel("logic elements (log)")
        ax.set_title(f"{w} x {w}" + ("" if w == 32 else "  (combinational: does not fit)"),
                     loc="left", fontsize=10)
    axes[0].set_ylabel("time per product at Fmax (ns, log)")
    fig.suptitle("Area vs latency (grey line = Pareto front: nothing is both smaller and faster)",
                 x=0.01, ha="left", fontsize=11, fontweight="bold")
    fig.tight_layout()
    fig.savefig(OUT / "area_latency_tradeoff.svg")
    return fig


# ---------------------------------------------------------------- figure 4
def fig_efficiency(d):
    fig, ax = plt.subplots(figsize=(7.6, 4.2))
    offs = {"v2": 6, "r2": -4, "r4": 0, "r8": 0, "v1": 0, "comb": 0}
    for key in ("v2", "r2", "r4", "r8", "v1", "comb"):
        pts = sorted((w, m) for w, m in d[key].items() if m.get("mops"))
        xs = [w for w, m in pts]
        ys = [m["mops"] / (m["le"] / 1000) for w, m in pts]
        ax.plot(xs, ys, "--" if key == "comb" else "-", color=C[key], lw=2, marker="o", ms=5,
                label=NAMES[key], markerfacecolor=C[key] if key != "comb" else "white")
    ax.set_yscale("log")
    plain_log(ax.yaxis, [1, 3, 10, 30, 100, 300, 1000])
    ax.set_ylabel("throughput per area (Mops/s per 1,000 LEs, log)")
    finish_xaxis(ax)
    ax.set_title("Efficiency: products per second per logic element", loc="left", fontsize=11,
                 fontweight="bold")
    ax.legend(frameon=False, fontsize=8.5, loc="lower left")
    fig.tight_layout()
    fig.savefig(OUT / "efficiency_vs_width.svg")
    return fig


if __name__ == "__main__":
    import sys
    OUT.mkdir(exist_ok=True)
    data = load()
    figs = [fig_area(data), fig_fmax(data), fig_tradeoff(data), fig_efficiency(data)]
    if "--png" in sys.argv:   # preview copies (not committed)
        prev = Path(sys.argv[sys.argv.index("--png") + 1])
        for f, n in zip(figs, ("area", "fmax", "tradeoff", "efficiency")):
            f.savefig(prev / f"{n}.png", dpi=90)
    print("figures ->", OUT)
