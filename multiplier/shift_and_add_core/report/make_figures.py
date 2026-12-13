#!/usr/bin/env python3
"""
make_figures.py - regenerate the figures of REPORT.md (combinational
shift-and-add multipliers) from ../results/.

  python multiplier/shift_and_add_core/report/make_figures.py [--png <dir>]

Writes SVG files to figures/ (matplotlib + numpy):
  area_vs_width.svg    post-fit LEs vs operand width (W x W) with the 2W^2 model
  delay_vs_sta.svg     measured capture window vs Timing Analyzer corners
  settling_curves.svg  share of input transitions still settling vs capture window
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
OUT = HERE / "figures"
DEVICE_LES = 22320
WIDTHS = [8, 16, 32, 64, 128]

# reference data-viz palette (categorical slots in fixed order) + neutrals
S1, S2, S3, S4 = "#257de0", "#f47230", "#00b894", "#f2a600"
INK, INK2, BAND = "#191919", "#666666", "#d6d6d6"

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


# ------------------------------------------------------------------ fig 1
def fig_area():
    rows = [r for r in csv.DictReader(open(RES / "quartus_sweep.csv"))
            if r["SIGNED"] == "0" and r["ARCH"] == "1"]
    pts = sorted((int(r["WIDTH"]), int(r["le_total"] or r["map_le_estimate"]), r["status"] == "ok")
                 for r in rows)
    fig, ax = plt.subplots(figsize=(7.6, 4.2))
    wm = np.geomspace(7, 150, 50)
    ax.plot(wm, 2 * wm ** 2, ":", color=INK2, lw=1.2, label="model 2·W²")
    ax.plot([w for w, _, _ in pts], [le for _, le, _ in pts], "-", color=S1, lw=2,
            label="measured (post-fit; 128-bit: synthesis estimate)")
    for w, le, ok in pts:
        ax.plot(w, le, "o", ms=7, color=S1, markerfacecolor=S1 if ok else "white", markeredgewidth=2)
        txt = f"{le:,}" if ok else f"{le:,}\n(no fit)"
        ax.annotate(txt, (w, le), xytext=(-8, 8), textcoords="offset points", ha="right", fontsize=9)
    ax.axhline(DEVICE_LES, color=INK, lw=1, ls="--")
    ax.text(7.3, DEVICE_LES * 1.12, "EP4CE22 capacity 22,320 LEs", fontsize=9, color=INK2)
    ax.set_xscale("log", base=2)
    ax.set_xticks(WIDTHS)
    ax.set_xticklabels([str(w) for w in WIDTHS])
    ax.set_xlim(6.5, 160)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [100, 300, 1000, 3000, 10000, 30000])
    ax.set_xlabel("operand width W (W x W, unsigned, RSHIFT)")
    ax.set_ylabel("logic elements (log scale)")
    title(ax, "Cost: post-fit logic elements vs operand width")
    ax.legend(frameon=False, fontsize=8.5, loc="lower right")
    fig.tight_layout()
    fig.savefig(OUT / "area_vs_width.svg")
    return fig


# ------------------------------------------------------------------ fig 2
LABELS = {
    "probe_8x8_uu": "8 x 8", "probe_16x16_uu": "16 x 16", "probe_32x32_uu": "32 x 32 u",
    "probe_32x32_ss": "32 x 32 s", "probe_64x64_uu": "64 x 64", "probe_32x8_uu": "32 x 8",
    "probe_8x64_uu": "8 x 64 swap", "probe_8x64_uu_noswap": "8 x 64 no swap", "probe_128x16_uu": "128 x 16",
}


def fig_delay():
    rows = list(csv.DictReader(open(RES / "delay_results.csv")))
    n = len(rows)
    fig, ax = plt.subplots(figsize=(7.6, 5.0))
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
    ax.set_xlim(0, 150)
    ax.set_ylim(-0.7, n - 0.3)
    ax.grid(axis="y", visible=False)
    ax.set_xlabel("minimum capture window for error-free results (ns)")
    title(ax, "Measured delay vs Timing Analyzer prediction (same placement)")
    ax.legend(frameon=False, fontsize=8.5, loc="upper center", ncol=3,
              bbox_to_anchor=(0.45, -0.13), handlelength=1.5)
    fig.tight_layout()
    fig.savefig(OUT / "delay_vs_sta.svg")
    return fig


# ------------------------------------------------------------------ fig 3
def curve(name):
    d = json.load(open(RES / "delay" / f"{name}.json"))
    pts = {}
    for sec in ("coarse", "fine"):           # fine points override coarse ones
        for k, v in d[sec].items():
            pts[float(k)] = 100.0 * v["err"] / v["n"]
    xs = np.array(sorted(pts))
    return xs, np.array([pts[x] for x in xs]), d


def fig_settling():
    series = [("probe_8x64_uu", "8 x 64, swap", S1),
              ("probe_16x16_uu", "16 x 16", S2),
              ("probe_64x64_uu", "64 x 64", S3),
              ("probe_8x64_uu_noswap", "8 x 64, no swap", S4)]
    fig, ax = plt.subplots(figsize=(7.6, 4.2))
    for name, label, col in series:
        xs, ys, d = curve(name)
        keep = xs <= 80
        ax.plot(xs[keep], ys[keep], color=col, lw=2, label=label)
        # mark the error-free window (100 % settled)
        ax.plot([d["window_core_ns"]], [0], "o", color=col, ms=6, mec="white", mew=1.2, zorder=3)
    ax.axhline(50, color=INK2, lw=0.8, ls=":")
    ax.text(0.8, 52, "50 %", fontsize=8.5, color=INK2, ha="left")
    ax.set_xlim(0, 80)
    ax.set_ylim(-3, 103)
    ax.yaxis.set_major_formatter(FuncFormatter(lambda v, _: f"{v:.0f}%"))
    ax.set_xlabel("capture window after the input change (ns)")
    ax.set_ylabel("input transitions not yet settled")
    title(ax, "Data-dependent delay: share of transitions still settling")
    ax.legend(frameon=False, fontsize=9, loc="upper right", bbox_to_anchor=(1.0, 0.97),
              title="multiplier", title_fontsize=8.5)
    ax.text(0.99, 0.45, "dots = error-free window\n(slowest transition)\n\n"
            "plateau ≈ 90 %: some\nconsecutive vectors give\nthe same product",
            transform=ax.transAxes, ha="right", va="top", fontsize=8, color=INK2)
    fig.tight_layout()
    fig.savefig(OUT / "settling_curves.svg")
    return fig


if __name__ == "__main__":
    OUT.mkdir(exist_ok=True)
    figs = {"area": fig_area(), "delay": fig_delay(), "settling": fig_settling()}
    if "--png" in sys.argv:
        prev = Path(sys.argv[sys.argv.index("--png") + 1])
        for n, f in figs.items():
            f.savefig(prev / f"comb_{n}.png", dpi=90)
    print("figures ->", OUT)
