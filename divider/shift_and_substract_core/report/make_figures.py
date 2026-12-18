#!/usr/bin/env python3
"""
make_figures.py - regenerate the figures of REPORT.md (combinational
shift-and-subtract divider).

  python divider/shift_and_substract_core/report/make_figures.py [--png <dir>]

Reads ../results/ (and the combinational shift-and-add multiplier's sweep
as a reference). Writes SVG files to figures/ (matplotlib + numpy):
  area_vs_width.svg     LEs: W/W both architectures + multiplier; LEs vs WN per WD
  fmax_vs_width.svg     worst-case Fmax vs dividend width, one line per divisor width
  delay_vs_sta.svg      measured delay vs Timing Analyzer corners (same placement)
  settling_curves.svg   share of input transitions still settling vs capture time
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
MUL = HERE.parents[2] / "multiplier" / "shift_and_add_core" / "results"
OUT = HERE / "figures"
WIDTHS = [8, 16, 32, 64, 128]

# reference data-viz palette (categorical slots in fixed order) + neutrals
S1, S2, S3, S4, S5 = "#257de0", "#f47230", "#00b894", "#f2a600", "#ee7fac"
INK, INK2, BAND, REF = "#191919", "#666666", "#d6d6d6", "#8a8a8a"
WD_COLORS = {8: S1, 16: S2, 32: S3, 64: S4, 128: S5}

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


def width_axis(ax, label):
    ax.set_xscale("log", base=2)
    ax.set_xticks(WIDTHS)
    ax.set_xticklabels([str(w) for w in WIDTHS])
    ax.set_xlim(6.5, 150)
    ax.set_xlabel(label)


def cfg(s):
    return dict(kv.split("=", 1) for kv in s.split(";"))


def load_sweep():
    """(WN, WD, SIGNED, ARCH) -> row"""
    d = {}
    for r in csv.DictReader(open(RES / "quartus_sweep.csv", encoding="utf-8")):
        c = cfg(r["config"])
        d[(int(c["WN"]), int(c["WD"]), int(c["SIGNED"]), int(c["ARCH"]))] = r
    return d


def load_mult():
    """W -> row of the W x W shift-and-add multiplier (unsigned, ARCH 1)"""
    d = {}
    for r in csv.DictReader(open(MUL / "quartus_sweep.csv", encoding="utf-8")):
        c = cfg(r["config"])
        if c.get("SIGNED") == "0" and c.get("ARCH") == "1" and r["status"] == "ok":
            d[int(c["WIDTH"])] = r
    return d


def line(ax, xs, ys, color, label, ls="-", lw=2.0):
    ax.plot(xs, ys, ls, color=color, lw=lw, marker="o", ms=6, mec="white", mew=2,
            label=label, zorder=3)


# ------------------------------------------------------------------ fig 1
def fig_area(sw, mul):
    fig, (a, b) = plt.subplots(1, 2, figsize=(10.2, 4.4), sharey=True)
    title(a, "W / W: both architectures")
    ws = [8, 16, 32, 64]
    line(a, ws, [int(sw[(w, w, 0, 1)]["le_total"]) for w in ws], S1, "divider, trimmed (ARCH 1)")
    line(a, ws, [int(sw[(w, w, 0, 0)]["le_total"]) for w in ws], S2, "divider, textbook (ARCH 0)")
    line(a, ws, [int(mul[w]["le_total"]) for w in ws], REF, "shift-and-add multiplier W x W", ls="--")
    width_axis(a, "operand width W (W / W)")
    a.set_yscale("log")
    plain_log(a.yaxis, [30, 100, 300, 1000, 3000, 10000])
    a.set_ylim(50, 20000)
    a.set_ylabel("logic elements")
    a.legend(frameon=False, fontsize=8.5, loc="upper left")

    title(b, "Trimmed: LEs vs dividend width")
    for wd in (8, 16, 32, 64, 128):
        pts = [(wn, int(sw[(wn, wd, 0, 1)]["le_total"])) for wn in WIDTHS if (wn, wd, 0, 1) in sw]
        xs, ys = zip(*pts)
        line(b, xs, ys, WD_COLORS[wd], f"divisor {wd} bit")
    width_axis(b, "dividend width WN")
    b.legend(frameon=False, fontsize=8.5, loc="upper left")
    fig.tight_layout()
    return fig


# ------------------------------------------------------------------ fig 2
def fig_fmax(sw, mul):
    fig, ax = plt.subplots(figsize=(7.6, 4.6))
    title(ax, "Worst-case Fmax (slow 85 °C): set by the number of stages (WN)")
    for wd in (8, 16, 32, 64, 128):
        pts = [(wn, float(sw[(wn, wd, 0, 1)]["fmax_slow_85c_mhz"])) for wn in WIDTHS
               if (wn, wd, 0, 1) in sw]
        xs, ys = zip(*pts)
        line(ax, xs, ys, WD_COLORS[wd], f"divider, divisor {wd} bit")
    ws = [8, 16, 32, 64]
    line(ax, ws, [float(mul[w]["fmax_slow_85c_mhz"]) for w in ws], REF,
         "shift-and-add multiplier W x W", ls="--")
    width_axis(ax, "dividend width WN (multiplier: W)")
    ax.set_yscale("log")
    plain_log(ax.yaxis, [1, 2, 5, 10, 20, 50, 100])
    ax.set_ylim(1, 100)
    ax.set_ylabel("Fmax (MHz)")
    ax.legend(frameon=False, fontsize=8.5, loc="upper right")
    fig.tight_layout()
    return fig


# ------------------------------------------------------------------ fig 3
LABELS = {"probe_8x8_uu": "8 / 8", "probe_8x32_uu": "8 / 32", "probe_16x16_uu": "16 / 16",
          "probe_16x64_uu": "16 / 64", "probe_32x8_uu": "32 / 8", "probe_32x32_uu": "32 / 32",
          "probe_32x32_ss": "32 / 32 signed", "probe_32x32_uu_arch0": "32 / 32 textbook"}


def fig_delay():
    rows = list(csv.DictReader(open(RES / "delay_results.csv", encoding="utf-8")))
    order = ["probe_8x8_uu", "probe_8x32_uu", "probe_16x16_uu", "probe_16x64_uu",
             "probe_32x8_uu", "probe_32x32_uu", "probe_32x32_ss", "probe_32x32_uu_arch0"]
    rows = sorted(rows, key=lambda r: order.index(r["name"]))
    n = len(rows)
    fig, ax = plt.subplots(figsize=(7.8, 5.0))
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
    ax.set_yticklabels([LABELS[r["name"]] for r in reversed(rows)])
    ax.set_xlim(0, 210)
    ax.set_ylim(-0.7, n - 0.3)
    ax.grid(axis="y", visible=False)
    ax.set_xlabel("minimum capture window for error-free results (ns)")
    title(ax, "Measured delay vs Timing Analyzer prediction (same placement)")
    ax.legend(frameon=False, fontsize=8.5, loc="upper center", ncol=3,
              bbox_to_anchor=(0.45, -0.13), handlelength=1.5)
    fig.tight_layout()
    return fig


# ------------------------------------------------------------------ fig 4
def curve(name):
    d = json.load(open(RES / "delay" / f"{name}.json", encoding="utf-8"))
    pts = {}
    for sec in ("coarse", "fine"):           # fine points override coarse ones
        for k, v in d[sec].items():
            pts[float(k)] = 100.0 * v["err"] / v["n"]
    xs = np.array(sorted(pts))
    return xs, np.array([pts[x] for x in xs]), d


def fig_settling():
    series = [("probe_8x32_uu", "8 / 32", S1), ("probe_16x16_uu", "16 / 16", S2),
              ("probe_32x32_uu", "32 / 32", S3), ("probe_32x32_uu_arch0", "32 / 32 textbook", S4)]
    fig, ax = plt.subplots(figsize=(7.6, 4.2))
    for name, label, col in series:
        xs, ys, d = curve(name)
        keep = xs <= 110
        ax.plot(xs[keep], ys[keep], color=col, lw=2, label=label)
        ax.plot([d["window_core_ns"]], [0], "o", color=col, ms=6, mec="white", mew=1.2, zorder=3)
    ax.axhline(50, color=INK2, lw=0.8, ls=":")
    ax.text(0.8, 52, "50 %", fontsize=8.5, color=INK2, ha="left")
    ax.set_xlim(0, 110)
    ax.set_ylim(-3, 103)
    ax.yaxis.set_major_formatter(FuncFormatter(lambda v, _: f"{v:.0f}%"))
    ax.set_xlabel("capture window after the input change (ns)")
    ax.set_ylabel("input transitions not yet settled")
    title(ax, "Data-dependent delay: share of transitions still settling")
    ax.legend(frameon=False, fontsize=9, loc="upper right", bbox_to_anchor=(1.0, 0.97),
              title="dividend / divisor", title_fontsize=8.5)
    ax.text(0.99, 0.45, "dots = error-free window\n(slowest transition)",
            transform=ax.transAxes, ha="right", va="top", fontsize=8, color=INK2)
    fig.tight_layout()
    return fig


def main():
    png = None
    if "--png" in sys.argv:
        png = Path(sys.argv[sys.argv.index("--png") + 1])
        png.mkdir(parents=True, exist_ok=True)
    OUT.mkdir(exist_ok=True)
    sw, mul = load_sweep(), load_mult()
    figs = {"area_vs_width": fig_area(sw, mul), "fmax_vs_width": fig_fmax(sw, mul),
            "delay_vs_sta": fig_delay(), "settling_curves": fig_settling()}
    for name, fig in figs.items():
        fig.savefig(OUT / f"{name}.svg")
        if png:
            fig.savefig(png / f"{name}.png", dpi=110)
        plt.close(fig)
        print(f"wrote figures/{name}.svg")


if __name__ == "__main__":
    main()
