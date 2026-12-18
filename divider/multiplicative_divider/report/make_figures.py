#!/usr/bin/env python3
"""
make_figures.py - regenerate the figures of REPORT.md (multiplicative dividers:
Newton-Raphson and Goldschmidt with the Dadda tree or the sequential radix-16
multiplier), compared with the other dividers.

  python divider/multiplicative_divider/report/make_figures.py [--png <dir>]

Reads ../results/quartus_sweep.csv and the sweeps of the other divider
projects. Worst-case latency comes from the cycle formula of the RTL
(verified against all 14 simulated W/W configurations and the 15 board runs):
    L = 7 + M * c + 1     (the +1 = the one correction step)
    M = 2*IT + 2 (Newton-Raphson) or IT + 2 (Goldschmidt)
    c = 3 (Dadda tree) or MW/4 + 3 (sequential radix-16)
Writes SVG files to figures/:
  area_vs_width.svg      post-fit LEs vs W
  latency_vs_width.svg   worst-case cycles per division vs W
  time_vs_width.svg      worst-case time per division at Fmax vs W
  area_time_32_64.svg    area vs time per division at 32 and 64 bit, all dividers
--png <dir> also writes PNG previews there (not committed).
"""
from __future__ import annotations

import csv
import sys
from pathlib import Path

import matplotlib

matplotlib.use("Agg")
import matplotlib.pyplot as plt  # noqa: E402
from matplotlib.ticker import FuncFormatter, NullFormatter  # noqa: E402

HERE = Path(__file__).resolve().parent
RES = HERE.parent / "results"
DIV = HERE.parents[1]
OUT = HERE / "figures"
WIDTHS = [8, 16, 32, 64, 128]
G, P = 4, 8

S1, S2, S3, S4, S5 = "#257de0", "#f47230", "#00b894", "#f2a600", "#ee7fac"
INK, INK2, REF = "#191919", "#666666", "#8a8a8a"
# (key, label, ALGO, MULT_ARCH, colour, line style)
DESIGNS = [("nr_tree", "Newton-Raphson, Dadda tree", 0, 0, S1, "-"),
           ("gs_tree", "Goldschmidt, 2 Dadda trees", 1, 0, S2, "-"),
           ("nr_seq", "Newton-Raphson, sequential multiplier", 0, 1, S1, "--"),
           ("gs_seq", "Goldschmidt, 2 sequential multipliers", 1, 1, S2, "--")]

plt.rcParams.update({
    "font.family": "sans-serif", "font.size": 10, "axes.edgecolor": "#bdbdbd",
    "axes.labelcolor": INK, "xtick.color": INK2, "ytick.color": INK2,
    "axes.grid": True, "grid.color": "#e8e8e8", "grid.linewidth": 0.8,
    "axes.spines.top": False, "axes.spines.right": False, "svg.fonttype": "none",
    "figure.facecolor": "white", "axes.facecolor": "white",
})
PLAIN = FuncFormatter(lambda v, _: f"{v:,.0f}" if v >= 1 else f"{v:g}")


def iterations(wn):
    bits, it = P + 1, 0
    while bits < wn + 1:
        bits, it = 2 * bits - 1, it + 1
    return it


def mult_width(wn, wd):
    return (max(wn + G + 2, wn + 1, wd) + 3) // 4 * 4


def latency(w, algo, arch):
    it = iterations(w)
    m = 2 * it + 2 if algo == 0 else it + 2
    c = 3 if arch == 0 else mult_width(w, w) // 4 + 3
    return 7 + m * c + 1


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
    ax.set_xlim(6.5, 150)
    ax.set_xlabel("operand width W (W / W, unsigned)")


def cfg(s):
    return dict(kv.split("=", 1) for kv in s.split(";"))


def load():
    d = {k: {} for k, *_ in DESIGNS}
    for r in csv.DictReader(open(RES / "quartus_sweep.csv", encoding="utf-8")):
        c = cfg(r["config"])
        if c["WN"] != c["WD"] or c["SIGNED"] != "0":
            continue
        w, a, m = int(c["WN"]), int(c["ALGO"]), int(c["MULT_ARCH"])
        key = next(k for k, _, da, dm, *_ in DESIGNS if (da, dm) == (a, m))
        f = float(r["fmax_slow_85c_mhz"])
        L = latency(w, a, m)
        d[key][w] = {"le": int(r["le_total"]), "fmax": f, "L": L, "t": L / f * 1000}
    refs = {"comb": {}, "seq": {}, "pipe": {}}
    for key, path, sel, lat in (
            ("comb", "shift_and_substract_core", lambda c: c["ARCH"] == "1", lambda w: 1),
            ("seq", "sequential_divider", lambda c: c["VARIANT"] == "1", lambda w: w + 1),
            ("pipe", "array_divider", lambda c: c["ROWS_PER_STAGE"] == "1", lambda w: w + 2)):
        for r in csv.DictReader(open(DIV / path / "results" / "quartus_sweep.csv", encoding="utf-8")):
            c = cfg(r["config"])
            if c["WN"] == c["WD"] and c["SIGNED"] == "0" and sel(c) and r["status"] == "ok":
                w, f = int(c["WN"]), float(r["fmax_slow_85c_mhz"])
                refs[key][w] = {"le": int(r["le_total"]), "fmax": f, "L": lat(w), "t": lat(w) / f * 1000}
    return d, refs


def line(ax, xs, ys, color, label, ls="-", lw=2.0):
    ax.plot(xs, ys, linestyle=ls, color=color, lw=lw, marker="o", ms=6, mec="white", mew=2,
            label=label, zorder=3)


def series(dd, field):
    ws = [w for w in WIDTHS if w in dd]
    return ws, [dd[w][field] for w in ws]


def fig_area(d, refs):
    fig, ax = plt.subplots(figsize=(7.6, 4.6))
    title(ax, "Area: post-fit logic elements (analysis revision)")
    for key, label, _, _, col, ls in DESIGNS:
        line(ax, *series(d[key], "le"), col, label, ls=ls)
    line(ax, *series(refs["seq"], "le"), INK2, "sequential restoring divider", ls=":")
    line(ax, *series(refs["comb"], "le"), REF, "combinational divider", ls=(0, (6, 2, 1, 2)))
    width_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [100, 300, 1000, 3000, 10000])
    ax.set_ylim(50, 25000)
    ax.set_ylabel("logic elements")
    ax.legend(frameon=False, fontsize=8.5, loc="upper left")
    fig.tight_layout()
    return fig


def fig_latency(d, refs):
    fig, ax = plt.subplots(figsize=(7.6, 4.6))
    title(ax, "Worst-case cycles per division")
    for key, label, a, m, col, ls in DESIGNS:
        ws = WIDTHS if m == 1 else [8, 16, 32, 64]
        line(ax, ws, [latency(w, a, m) for w in ws], col, label, ls=ls)
    line(ax, WIDTHS, [w + 1 for w in WIDTHS], INK2, "sequential restoring divider (W + 1)", ls=":")
    width_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [10, 30, 100, 300])
    ax.set_ylim(7, 500)
    ax.set_ylabel("clock cycles (accept to result)")
    ax.legend(frameon=False, fontsize=8.5, loc="upper left")
    fig.tight_layout()
    return fig


def fig_time(d, refs):
    fig, ax = plt.subplots(figsize=(7.6, 4.6))
    title(ax, "Worst-case time per division at each design's Fmax")
    for key, label, _, _, col, ls in DESIGNS:
        line(ax, *series(d[key], "t"), col, label, ls=ls)
    line(ax, *series(refs["seq"], "t"), INK2, "sequential restoring divider", ls=":")
    line(ax, *series(refs["comb"], "t"), REF, "combinational divider", ls=(0, (6, 2, 1, 2)))
    width_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [10, 30, 100, 300, 1000, 3000, 10000])
    ax.set_ylim(10, 12000)
    ax.set_ylabel("ns")
    ax.legend(frameon=False, fontsize=8.5, loc="upper left")
    fig.tight_layout()
    return fig


def fig_area_time(d, refs):
    fig, axes = plt.subplots(1, 2, figsize=(10.2, 4.6), sharey=False)
    marks = [(key, label, col, "o" if ls == "-" else "D") for key, label, _, _, col, ls in DESIGNS]
    others = [("comb", "combinational", REF, "s"), ("seq", "sequential restoring", INK2, "^"),
              ("pipe", "pipelined array (latency)", S3, "v")]
    for ax, w in zip(axes, (32, 64)):
        title(ax, f"{w} / {w} bit: area vs time per division")
        for key, label, col, mk in marks:
            if w in d[key]:
                p = d[key][w]
                ax.plot([p["le"]], [p["t"]], mk, ms=9, color=col, mec="white", mew=1.5, zorder=3, label=label)
        for key, label, col, mk in others:
            if w in refs[key]:
                p = refs[key][w]
                ax.plot([p["le"]], [p["t"]], mk, ms=9, color=col, mec="white", mew=1.5, zorder=3, label=label)
        ax.set_xscale("log")
        ax.set_yscale("log")
        ax.set_xlabel("logic elements")
        plain_log(ax.xaxis, [300, 1000, 3000, 10000])
        plain_log(ax.yaxis, [100, 300, 1000, 3000])
        ax.set_xlim(150, 25000)
        ax.set_ylim(80, 3000)
    axes[0].set_ylabel("worst-case time per division (ns)")
    seen = {}
    for ax in axes:                     # union of both panels (Goldschmidt + trees: 32 bit only)
        for h, l in zip(*ax.get_legend_handles_labels()):
            seen.setdefault(l, h)
    fig.legend(list(seen.values()), list(seen), frameon=False, fontsize=8.5, loc="lower center", ncol=4)
    fig.tight_layout(rect=(0, 0.11, 1, 1))
    return fig


def main():
    png = None
    if "--png" in sys.argv:
        png = Path(sys.argv[sys.argv.index("--png") + 1])
        png.mkdir(parents=True, exist_ok=True)
    OUT.mkdir(exist_ok=True)
    d, refs = load()
    figs = {"area_vs_width": fig_area(d, refs), "latency_vs_width": fig_latency(d, refs),
            "time_vs_width": fig_time(d, refs), "area_time_32_64": fig_area_time(d, refs)}
    for name, fig in figs.items():
        fig.savefig(OUT / f"{name}.svg")
        if png:
            fig.savefig(png / f"{name}.png", dpi=110)
        plt.close(fig)
        print(f"wrote figures/{name}.svg")


if __name__ == "__main__":
    main()
