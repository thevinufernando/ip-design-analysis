#!/usr/bin/env python3
"""
make_figures.py - regenerate the figures of REPORT.md (Wallace / Dadda tree
multipliers), compared with the other combinational multipliers.

  python multiplier/tree_multiplier/report/make_figures.py [--png <dir>]

Reads ../results/ and ../../{shift_and_add_core,array_multiplier}/results/.
Writes SVG files to figures/ (matplotlib + numpy):
  area_vs_width.svg     post-fit LEs vs operand width (four combinational designs)
  fmax_vs_width.svg     worst-case Fmax vs operand width
  measured_delay.svg    measured error-free window per size, four designs
  delay_vs_sta.svg      measured window vs Timing Analyzer corners (Wallace, Dadda)
  settling_curves.svg   64 x 64: share of transitions still settling, four designs
--png <dir> also writes PNG previews there (not committed).
"""
from __future__ import annotations

import csv
import json
import sys
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
from matplotlib.ticker import FuncFormatter, NullFormatter  # noqa: E402
import numpy as np  # noqa: E402

HERE = Path(__file__).resolve().parent
MUL = HERE.parent.parent
RES = {"sa": MUL / "shift_and_add_core" / "results", "arr": MUL / "array_multiplier" / "results",
       "tree": HERE.parent / "results"}
OUT = HERE / "figures"
DEVICE_LES = 22320
WIDTHS = [8, 16, 32, 64, 128]

# reference data-viz palette (categorical slots in fixed order) + neutrals
S1, S2, S3 = "#257de0", "#f47230", "#00b894"
INK, INK2, BAND, REF = "#191919", "#666666", "#d6d6d6", "#8a8a8a"
DESIGNS = [("sa", "shift-and-add array", REF, "--"), ("arr", "array (carry-save)", S1, "-"),
           ("wal", "Wallace tree", S2, "-"), ("dad", "Dadda tree", S3, "-")]

plt.rcParams.update({
    "font.family": "sans-serif", "font.size": 10, "axes.edgecolor": "#bdbdbd",
    "axes.labelcolor": INK, "xtick.color": INK2, "ytick.color": INK2,
    "axes.grid": True, "grid.color": "#e8e8e8", "grid.linewidth": 0.8,
    "axes.spines.top": False, "axes.spines.right": False, "svg.fonttype": "none",
    "figure.facecolor": "white", "axes.facecolor": "white",
})
PLAIN = FuncFormatter(lambda v, _: f"{v:,.0f}" if v >= 1 else f"{v:g}")


def plain_log(axis, ticks):
    axis.set_major_formatter(PLAIN)
    axis.set_minor_formatter(NullFormatter())
    axis.set_ticks(ticks)


def title(ax, text):
    ax.set_title(text, loc="left", fontsize=11, fontweight="bold")


def width_axis(ax):
    ax.set_xscale("log", base=2)
    ax.set_xticks(WIDTHS)
    ax.set_xticklabels([str(w) for w in WIDTHS])
    ax.set_xlim(6.5, 160)
    ax.set_xlabel("operand width W (W x W, unsigned)")


def load_sweeps() -> dict:
    """design -> {W: {le, ok, fmax}} for W x W unsigned."""
    d = {k: {} for k, *_ in DESIGNS}

    def put(key, w, r):
        ok = r["status"] == "ok"
        d[key][w] = {"le": int(r["le_total"] or r["map_le_estimate"]), "ok": ok,
                     "fmax": float(r["sta_slow_85c_fmax_mhz"]) if ok else None}

    for r in csv.DictReader(open(RES["sa"] / "quartus_sweep.csv")):
        if r["SIGNED"] == "0" and r["ARCH"] == "1":
            put("sa", int(r["WIDTH"]), r)
    for r in csv.DictReader(open(RES["arr"] / "quartus_sweep.csv")):
        if r["WA"] == r["WB"] and r["A_SIGNED"] == "0" and r["FINAL_ADDER"] == "0" and r["AUTO_SWAP"] == "1":
            put("arr", int(r["WA"]), r)
    for r in csv.DictReader(open(RES["tree"] / "quartus_sweep.csv")):
        if r["WA"] == r["WB"] and r["A_SIGNED"] == "0" and r["B_SIGNED"] == "0":
            put("wal" if r["TREE"] == "0" else "dad", int(r["WA"]), r)
    return d


# ------------------------------------------------------------------ fig 1
def fig_area(d):
    fig, ax = plt.subplots(figsize=(7.6, 4.2))
    for key, lab, col, ls in DESIGNS:
        pts = sorted(d[key].items())
        ax.plot([w for w, _ in pts], [m["le"] for _, m in pts], ls, color=col, lw=2, label=lab)
        for w, m in pts:
            ax.plot(w, m["le"], "o", ms=6, color=col, markeredgewidth=2,
                    markerfacecolor=col if (m["ok"] and ls == "-") else "white")
    ax.axhline(DEVICE_LES, color=INK, lw=1, ls="--")
    ax.text(7.3, DEVICE_LES * 1.12, "EP4CE22 capacity 22,320 LEs", fontsize=9, color=INK2)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [100, 300, 1000, 3000, 10000, 30000])
    width_axis(ax)
    ax.set_ylabel("logic elements (log scale)")
    title(ax, "Cost: logic elements vs operand width (128-bit: estimates, no fit)")
    ax.legend(frameon=False, fontsize=8.5, loc="lower right")
    fig.tight_layout()
    fig.savefig(OUT / "area_vs_width.svg")
    return fig


# ------------------------------------------------------------------ fig 2
def fig_fmax(d):
    fig, ax = plt.subplots(figsize=(7.6, 4.2))
    for key, lab, col, ls in DESIGNS:
        pts = sorted((w, m["fmax"]) for w, m in d[key].items() if m["fmax"])
        ax.plot([w for w, _ in pts], [f for _, f in pts], ls, color=col, lw=2, marker="o", ms=5,
                label=lab, markerfacecolor=col if ls == "-" else "white")
    ax.axhline(50, color=INK, lw=0.8, ls=":")
    ax.text(70, 53, "board clock 50 MHz", fontsize=8.5, color=INK2)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [10, 20, 50, 100, 200])
    ax.set_ylim(7, 220)
    width_axis(ax)
    ax.set_ylabel("Fmax, slow 85 °C (MHz, log)")
    title(ax, "Worst-case clock frequency vs operand width")
    ax.legend(frameon=False, fontsize=8.5, loc="lower left")
    fig.tight_layout()
    fig.savefig(OUT / "fmax_vs_width.svg")
    return fig


# ------------------------------------------------------------------ fig 3
SIZES = [("8x8_uu", "8 x 8"), ("16x16_uu", "16 x 16"), ("32x32_uu", "32 x 32 u"), ("32x32_ss", "32 x 32 s"),
         ("64x64_uu", "64 x 64"), ("32x8_uu", "32 x 8"), ("8x64_uu", "8 x 64"), ("128x16_uu", "128 x 16")]


def measured():
    m = {}
    for key, path, prefix in (("sa", RES["sa"], "probe_"), ("arr", RES["arr"], "probe_"),
                              ("wal", RES["tree"], "probe_wal_"), ("dad", RES["tree"], "probe_dad_")):
        rows = {r["name"]: float(r["window_core_ns"]) for r in csv.DictReader(open(path / "delay_results.csv"))}
        m[key] = {s: rows.get(prefix + s) for s, _ in SIZES}
    return m


def fig_measured():
    m = measured()
    n = len(SIZES)
    fig, ax = plt.subplots(figsize=(7.6, 4.8))
    for i, (s, lab) in enumerate(SIZES):
        y = n - 1 - i
        vals = [m[k][s] for k, *_ in DESIGNS if m[k][s] is not None]
        ax.plot([min(vals), max(vals)], [y, y], color=BAND, lw=3, zorder=1)
        for off, (k, name, col, ls) in zip((0.24, 0.08, -0.08, -0.24), DESIGNS):
            v = m[k][s]                      # small vertical offset per design so
            if v is None:                    # overlapping values stay visible
                continue
            ax.plot([v], [y + off], "o", color=col, ms=7, mec="white", mew=1.2, zorder=3,
                    markerfacecolor=col if ls == "-" else REF, label=name if i == 0 else None)
        best = min(m["wal"][s], m["dad"][s])
        ax.annotate(f"tree {m['sa'][s] / best:.1f}x faster than shift-and-add", (max(vals), y), xytext=(10, 0),
                    textcoords="offset points", va="center", fontsize=8, color=INK2)
    ax.set_yticks(range(n))
    ax.set_yticklabels([lab for _, lab in reversed(SIZES)])
    ax.set_xlim(0, 125)
    ax.set_ylim(-0.7, n - 0.3)
    ax.grid(axis="y", visible=False)
    ax.set_xlabel("measured minimum capture window (ns)")
    title(ax, "Measured on the FPGA: four combinational multipliers")
    ax.legend(frameon=False, fontsize=8.5, loc="upper center", ncol=4, bbox_to_anchor=(0.45, -0.12))
    fig.tight_layout()
    fig.savefig(OUT / "measured_delay.svg")
    return fig


# ------------------------------------------------------------------ fig 4
def fig_delay_sta():
    rows = {r["name"]: r for r in csv.DictReader(open(RES["tree"] / "delay_results.csv"))}
    n = len(SIZES)
    fig, axes = plt.subplots(1, 2, figsize=(9.4, 4.8), sharey=True)
    for ax, (prefix, name, col) in zip(axes, (("probe_wal_", "Wallace", S2), ("probe_dad_", "Dadda", S3))):
        for i, (s, lab) in enumerate(SIZES):
            y = n - 1 - i
            r = rows[prefix + s]
            f0, s0, s85 = (float(r[k]) for k in ("sta_fast_0c_window_ns", "sta_slow_0c_window_ns",
                                                  "sta_slow_85c_window_ns"))
            mv = float(r["window_core_ns"])
            ax.plot([f0, s85], [y, y], color=BAND, lw=9, solid_capstyle="round", zorder=1,
                    label="STA fast 0 °C … slow 85 °C" if i == 0 else None)
            ax.plot([s0], [y], "|", color=INK2, ms=13, mew=2, zorder=2, label="STA slow 0 °C" if i == 0 else None)
            ax.plot([mv], [y], "o", color=col, ms=8, mec="white", mew=1.5, zorder=3,
                    label="measured" if i == 0 else None)
            ax.annotate(f"{100 * mv / s85:.0f}%", (s85, y), xytext=(8, 0), textcoords="offset points",
                        va="center", fontsize=8, color=INK2)
        ax.set_xlim(0, 32)
        ax.set_ylim(-0.7, n - 0.3)
        ax.grid(axis="y", visible=False)
        ax.set_xlabel("min. error-free capture window (ns)")
        ax.set_title(name, loc="left", fontsize=10)
    axes[0].set_yticks(range(n))
    axes[0].set_yticklabels([lab for _, lab in reversed(SIZES)])
    fig.suptitle("Measured delay vs Timing Analyzer prediction (same placement; % = of slow 85 °C)",
                 x=0.01, ha="left", fontsize=11, fontweight="bold")
    handles = [plt.Line2D([], [], color=BAND, lw=9, solid_capstyle="round"),
               plt.Line2D([], [], color=INK2, marker="|", ms=13, mew=2, ls="none"),
               plt.Line2D([], [], color=S2, marker="o", ms=8, ls="none"),
               plt.Line2D([], [], color=S3, marker="o", ms=8, ls="none")]
    fig.legend(handles, ["STA fast 0 °C … slow 85 °C", "STA slow 0 °C", "measured, Wallace", "measured, Dadda"],
               frameon=False, fontsize=8.5, loc="lower center", ncol=4)
    fig.tight_layout(rect=(0, 0.06, 1, 1))
    fig.savefig(OUT / "delay_vs_sta.svg")
    return fig


# ------------------------------------------------------------------ fig 5
def curve(path):
    d = json.load(open(path))
    pts = {}
    for sec in ("coarse", "fine"):           # fine points override coarse ones
        for k, v in d[sec].items():
            pts[float(k)] = 100.0 * v["err"] / v["n"]
    xs = np.array(sorted(pts))
    return xs, np.array([pts[x] for x in xs]), d


def fig_settling():
    sets = [(RES["sa"] / "delay" / "probe_64x64_uu.json", "shift-and-add array", REF, "--"),
            (RES["arr"] / "delay" / "probe_64x64_uu.json", "array (carry-save)", S1, "-"),
            (RES["tree"] / "delay" / "probe_wal_64x64_uu.json", "Wallace tree", S2, "-"),
            (RES["tree"] / "delay" / "probe_dad_64x64_uu.json", "Dadda tree", S3, "-")]
    fig, ax = plt.subplots(figsize=(7.6, 4.2))
    for path, label, col, ls in sets:
        xs, ys, d = curve(path)
        keep = xs <= 80
        ax.plot(xs[keep], ys[keep], ls, color=col, lw=2, label=label)
        ax.plot([d["window_core_ns"]], [0], "o", color=col, ms=6, mec="white", mew=1.2, zorder=3)
    ax.axhline(50, color=INK2, lw=0.8, ls=":")
    ax.text(79, 52, "50 %", fontsize=8.5, color=INK2, ha="right")
    ax.set_xlim(0, 80)
    ax.set_ylim(-3, 103)
    ax.yaxis.set_major_formatter(FuncFormatter(lambda v, _: f"{v:.0f}%"))
    ax.set_xlabel("capture window after the input change (ns)")
    ax.set_ylabel("input transitions not yet settled")
    title(ax, "64 x 64: share of input transitions still settling")
    ax.legend(frameon=False, fontsize=8.5, loc="upper right", bbox_to_anchor=(1.0, 0.92))
    ax.text(0.99, 0.40, "dots = error-free window\n(slowest transition)", transform=ax.transAxes,
            ha="right", va="top", fontsize=8, color=INK2)
    fig.tight_layout()
    fig.savefig(OUT / "settling_curves.svg")
    return fig


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    sweeps = load_sweeps()
    figs = {"area": fig_area(sweeps), "fmax": fig_fmax(sweeps), "measured": fig_measured(),
            "sta": fig_delay_sta(), "settling": fig_settling()}
    if "--png" in sys.argv:
        prev = Path(sys.argv[sys.argv.index("--png") + 1])
        for name, f in figs.items():
            f.savefig(prev / f"tree_{name}.png", dpi=90)
    print("figures ->", OUT)
