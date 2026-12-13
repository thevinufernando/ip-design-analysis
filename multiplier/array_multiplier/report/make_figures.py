#!/usr/bin/env python3
"""
make_figures.py - regenerate the figures of REPORT.md (array multiplier).

  python multiplier/array_multiplier/report/make_figures.py [--png <dir>]

Reads ../results/ (this project) and, for comparison,
../../shift_and_add_core/results/ (combinational shift-and-add array).
Writes SVG files to figures/ (matplotlib + numpy):
  area_vs_width.svg          post-fit LEs vs operand width
  fmax_vs_width.svg          worst-case Fmax vs operand width
  delay_vs_sta.svg           measured window vs Timing Analyzer corners
  measured_vs_shift_add.svg  measured window, array vs shift-and-add, per config
  settling_curves.svg        share of transitions still settling vs capture window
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
import numpy as np  # noqa: E402
from matplotlib.ticker import FuncFormatter, NullFormatter  # noqa: E402

HERE = Path(__file__).resolve().parent
RES = HERE.parent / "results"
SA = HERE.parent.parent / "shift_and_add_core" / "results"
OUT = HERE / "figures"
DEVICE_LES = 22320
WIDTHS = [8, 16, 32, 64, 128]

# reference data-viz palette (categorical slots, fixed order) + neutrals
S1, S2, S3, S4 = "#257de0", "#f47230", "#00b894", "#f2a600"
INK, INK2, BAND, REF = "#191919", "#666666", "#d6d6d6", "#8a8a8a"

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


def load_sweeps():
    arr = {0: {}, 1: {}}
    for r in csv.DictReader(open(RES / "quartus_sweep.csv")):
        if r["WA"] == r["WB"] and r["A_SIGNED"] == "0" and r["B_SIGNED"] == "0" and r["AUTO_SWAP"] == "1":
            ok = r["status"] == "ok"
            arr[int(r["FINAL_ADDER"])][int(r["WA"])] = {
                "le": int(r["le_total"] or r["map_le_estimate"]), "ok": ok,
                "fmax": float(r["sta_slow_85c_fmax_mhz"]) if ok else None}
    sa = {}
    for r in csv.DictReader(open(SA / "quartus_sweep.csv")):
        if r["SIGNED"] == "0" and r["ARCH"] == "1":
            ok = r["status"] == "ok"
            sa[int(r["WIDTH"])] = {"le": int(r["le_total"] or r["map_le_estimate"]), "ok": ok,
                                   "fmax": float(r["sta_slow_85c_fmax_mhz"]) if ok else None}
    return arr, sa


def series(ax, data, color, label, ls="-", hollow_ref=False):
    pts = sorted(data.items())
    ax.plot([w for w, _ in pts], [m["le"] for _, m in pts], ls, color=color, lw=2, label=label)
    for w, m in pts:
        face = "white" if (not m["ok"] or hollow_ref) else color
        ax.plot(w, m["le"], "o", ms=6, color=color, markerfacecolor=face, markeredgewidth=2)


# ------------------------------------------------------------------ fig 1
def fig_area(arr, sa):
    fig, ax = plt.subplots(figsize=(7.6, 4.2))
    wm = np.geomspace(7, 150, 50)
    ax.plot(wm, 3 * wm ** 2, ":", color=S1, lw=1, alpha=0.7, label="model 3·W² (array)")
    ax.plot(wm, 2 * wm ** 2, ":", color=REF, lw=1, label="model 2·W² (shift-and-add)")
    series(ax, sa, REF, "shift-and-add array", ls="--", hollow_ref=True)
    series(ax, arr[0], S1, "array multiplier (carry-save)")
    for w in (32, 64):
        ax.annotate(f"{arr[0][w]['le']:,}", (w, arr[0][w]["le"]), xytext=(-8, 8),
                    textcoords="offset points", ha="right", fontsize=9)
    ax.annotate(f"{arr[0][128]['le']:,}\n(no fit)", (128, arr[0][128]["le"]), xytext=(-10, 2),
                textcoords="offset points", ha="right", fontsize=9)
    ax.axhline(DEVICE_LES, color=INK, lw=1, ls="--")
    ax.text(7.3, DEVICE_LES * 1.12, "EP4CE22 capacity 22,320 LEs", fontsize=9, color=INK2)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [100, 300, 1000, 3000, 10000, 30000])
    width_axis(ax)
    ax.set_ylabel("logic elements (log scale)")
    title(ax, "Cost: logic elements vs operand width (hollow = no fit)")
    ax.legend(frameon=False, fontsize=8.5, loc="lower right")
    fig.tight_layout()
    fig.savefig(OUT / "area_vs_width.svg")
    return fig


# ------------------------------------------------------------------ fig 2
def fig_fmax(arr, sa):
    fig, ax = plt.subplots(figsize=(7.6, 4.2))
    for data, col, lab, ls in ((arr[0], S1, "array, carry-chain final adder", "-"),
                               (arr[1], S2, "array, LUT ripple final adder", "-"),
                               (sa, REF, "shift-and-add array", "--")):
        pts = sorted((w, m["fmax"]) for w, m in data.items() if m["fmax"])
        ax.plot([w for w, _ in pts], [f for _, f in pts], ls, color=col, lw=2, marker="o", ms=5,
                label=lab, markerfacecolor=col if ls == "-" else "white")
    ax.set_yscale("log")
    plain_log(ax.yaxis, [10, 20, 50, 100, 200])
    ax.set_ylim(7, 200)
    width_axis(ax)
    ax.set_ylabel("Fmax, slow 85 °C (MHz, log)")
    title(ax, "Worst-case clock frequency vs operand width")
    ax.legend(frameon=False, fontsize=8.5, loc="upper right")
    fig.tight_layout()
    fig.savefig(OUT / "fmax_vs_width.svg")
    return fig


# ------------------------------------------------------------------ fig 3
LABELS = {
    "probe_8x8_uu": "8 x 8", "probe_16x16_uu": "16 x 16", "probe_32x32_uu": "32 x 32 u",
    "probe_32x32_ss": "32 x 32 s", "probe_32x32_uu_ripple": "32 x 32 ripple CPA",
    "probe_64x64_uu": "64 x 64", "probe_32x8_uu": "32 x 8", "probe_8x64_uu": "8 x 64 swap",
    "probe_8x64_uu_noswap": "8 x 64 no swap", "probe_128x16_uu": "128 x 16",
}


def fig_delay():
    rows = list(csv.DictReader(open(RES / "delay_results.csv")))
    n = len(rows)
    fig, ax = plt.subplots(figsize=(7.6, 5.2))
    for i, r in enumerate(rows):
        y = n - 1 - i
        f0, s0, s85 = (float(r[k]) for k in ("sta_fast_0c_window_ns", "sta_slow_0c_window_ns",
                                              "sta_slow_85c_window_ns"))
        m = float(r["window_core_ns"])
        ax.plot([f0, s85], [y, y], color=BAND, lw=9, solid_capstyle="round", zorder=1,
                label="STA fast 0 °C … slow 85 °C" if i == 0 else None)
        ax.plot([s0], [y], "|", color=INK2, ms=13, mew=2, zorder=2,
                label="STA slow 0 °C" if i == 0 else None)
        ax.plot([m], [y], "o", color=S1, ms=8, mec="white", mew=1.5, zorder=3,
                label="measured on the FPGA (room temperature)" if i == 0 else None)
        ax.annotate(f"{m:.1f} ns ({100 * m / s85:.0f}% of slow 85 °C)", (s85, y), xytext=(10, 0),
                    textcoords="offset points", va="center", fontsize=8.5, color=INK2)
    ax.set_yticks(range(n))
    ax.set_yticklabels([LABELS.get(r["name"], r["name"]) for r in reversed(rows)])
    ax.set_xlim(0, 110)
    ax.set_ylim(-0.7, n - 0.3)
    ax.grid(axis="y", visible=False)
    ax.set_xlabel("minimum capture window for error-free results (ns)")
    title(ax, "Measured delay vs Timing Analyzer prediction (same placement)")
    ax.legend(frameon=False, fontsize=8.5, loc="upper center", ncol=3,
              bbox_to_anchor=(0.45, -0.12), handlelength=1.5)
    fig.tight_layout()
    fig.savefig(OUT / "delay_vs_sta.svg")
    return fig


# ------------------------------------------------------------------ fig 4
def fig_vs_shift_add():
    arr = {r["name"]: float(r["window_core_ns"]) for r in csv.DictReader(open(RES / "delay_results.csv"))}
    sa = {r["name"]: float(r["window_core_ns"]) for r in csv.DictReader(open(SA / "delay_results.csv"))}
    names = [n for n in arr if n in sa]
    n = len(names)
    fig, ax = plt.subplots(figsize=(7.6, 4.6))
    for i, name in enumerate(names):
        y = n - 1 - i
        a, s = arr[name], sa[name]
        ax.plot([a, s], [y, y], color=BAND, lw=3, zorder=1)
        ax.plot([s], [y], "o", color=REF, ms=8, mec="white", mew=1.5, zorder=2,
                label="shift-and-add array" if i == 0 else None)
        ax.plot([a], [y], "o", color=S1, ms=8, mec="white", mew=1.5, zorder=3,
                label="array multiplier (carry-save)" if i == 0 else None)
        ax.annotate(f"{s / a:.2f}x faster", (max(a, s), y), xytext=(10, 0), textcoords="offset points",
                    va="center", fontsize=8.5, color=INK2)
    ax.set_yticks(range(n))
    ax.set_yticklabels([LABELS.get(nm, nm) for nm in reversed(names)])
    ax.set_xlim(0, 90)
    ax.set_ylim(-0.7, n - 0.3)
    ax.grid(axis="y", visible=False)
    ax.set_xlabel("measured minimum capture window (ns)")
    title(ax, "Measured on the FPGA: array vs shift-and-add (same sizes)")
    ax.legend(frameon=False, fontsize=8.5, loc="upper center", ncol=2, bbox_to_anchor=(0.45, -0.13))
    fig.tight_layout()
    fig.savefig(OUT / "measured_vs_shift_add.svg")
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
    sets = [(RES / "delay" / "probe_32x32_uu.json", "array 32 x 32, carry-chain CPA", S1, "-"),
            (RES / "delay" / "probe_32x32_uu_ripple.json", "array 32 x 32, LUT ripple CPA", S2, "-"),
            (RES / "delay" / "probe_64x64_uu.json", "array 64 x 64", S3, "-"),
            (SA / "delay" / "probe_64x64_uu.json", "shift-and-add 64 x 64", REF, "--")]
    fig, ax = plt.subplots(figsize=(7.6, 4.2))
    for path, label, col, ls in sets:
        xs, ys, d = curve(path)
        keep = xs <= 80
        ax.plot(xs[keep], ys[keep], ls, color=col, lw=2, label=label)
        ax.plot([d["window_core_ns"]], [0], "o", color=col, ms=6, mec="white", mew=1.2, zorder=3)
    ax.axhline(50, color=INK2, lw=0.8, ls=":")
    ax.text(0.8, 52, "50 %", fontsize=8.5, color=INK2, ha="left")
    ax.set_xlim(0, 80)
    ax.set_ylim(-3, 103)
    ax.yaxis.set_major_formatter(FuncFormatter(lambda v, _: f"{v:.0f}%"))
    ax.set_xlabel("capture window after the input change (ns)")
    ax.set_ylabel("input transitions not yet settled")
    title(ax, "Data-dependent delay: share of transitions still settling")
    ax.legend(frameon=False, fontsize=8.5, loc="upper right", bbox_to_anchor=(1.0, 0.97))
    ax.text(0.99, 0.45, "dots = error-free window\n(slowest transition)",
            transform=ax.transAxes, ha="right", va="top", fontsize=8, color=INK2)
    fig.tight_layout()
    fig.savefig(OUT / "settling_curves.svg")
    return fig


if __name__ == "__main__":
    OUT.mkdir(parents=True, exist_ok=True)
    arr_d, sa_d = load_sweeps()
    figs = {"area": fig_area(arr_d, sa_d), "fmax": fig_fmax(arr_d, sa_d), "delay": fig_delay(),
            "vs_sa": fig_vs_shift_add(), "settling": fig_settling()}
    if "--png" in sys.argv:
        prev = Path(sys.argv[sys.argv.index("--png") + 1])
        for n, f in figs.items():
            f.savefig(prev / f"arr_{n}.png", dpi=90)
    print("figures ->", OUT)
