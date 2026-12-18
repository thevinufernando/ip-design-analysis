#!/usr/bin/env python3
"""
make_figures.py - regenerate the figures of REPORT.md (pipelined restoring
array divider), compared with the combinational and sequential dividers.

  python divider/array_divider/report/make_figures.py [--png <dir>]

Reads ../results/quartus_sweep.csv and the sweeps of
../../shift_and_substract_core (combinational) and ../../sequential_divider
(restoring). Writes SVG files to figures/:
  area_vs_width.svg        post-fit LEs vs W, rows per stage k = 1, 2, 4, 8
  throughput_vs_width.svg  divisions per second at Fmax vs W
  stage_depth.svg          32/32 and 64/64: LEs, registers and Fmax vs k
  efficiency_vs_width.svg  throughput per area vs W
--png <dir> also writes PNG previews there (not committed).
"""
from __future__ import annotations

import csv
import math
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
WIDTHS = [8, 16, 32, 64]
KS = [1, 2, 4, 8]

S1, S2, S3, S4 = "#257de0", "#f47230", "#00b894", "#f2a600"
INK, INK2, REF = "#191919", "#666666", "#8a8a8a"
K_COL = {1: S1, 2: S2, 4: S3, 8: S4}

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
    ax.set_xlim(6.5, 80)
    ax.set_xlabel("operand width W (W / W, unsigned)")


def cfg(s):
    return dict(kv.split("=", 1) for kv in s.split(";"))


def load():
    """'k1'..'k8' -> {W: {le, regs, mem, fmax, tput}}; 'comb', 'seq' references.
    tput = divisions per second at Fmax (million): pipelined and combinational
    Fmax (one per cycle), sequential restoring Fmax / (W + 1)."""
    d = {f"k{k}": {} for k in KS}
    d["comb"], d["seq"] = {}, {}
    for r in csv.DictReader(open(RES / "quartus_sweep.csv", encoding="utf-8")):
        c = cfg(r["config"])
        if c["WN"] != c["WD"] or c["SIGNED"] != "0":
            continue
        w, k, f = int(c["WN"]), int(c["ROWS_PER_STAGE"]), float(r["fmax_slow_85c_mhz"])
        d[f"k{k}"][w] = {"le": int(r["le_total"]), "regs": int(r["registers"]),
                         "mem": int(r["mem_bits"] or 0), "fmax": f, "tput": f,
                         "L": math.ceil(w / k) + 2}
    for r in csv.DictReader(open(DIV / "shift_and_substract_core" / "results" / "quartus_sweep.csv",
                                 encoding="utf-8")):
        c = cfg(r["config"])
        if c["WN"] == c["WD"] and c["SIGNED"] == "0" and c["ARCH"] == "1" and r["status"] == "ok":
            f = float(r["fmax_slow_85c_mhz"])
            d["comb"][int(c["WN"])] = {"le": int(r["le_total"]), "fmax": f, "tput": f}
    for r in csv.DictReader(open(DIV / "sequential_divider" / "results" / "quartus_sweep.csv",
                                 encoding="utf-8")):
        c = cfg(r["config"])
        if c["WN"] == c["WD"] and c["SIGNED"] == "0" and c["VARIANT"] == "1":
            w, f = int(c["WN"]), float(r["fmax_slow_85c_mhz"])
            d["seq"][w] = {"le": int(r["le_total"]), "fmax": f, "tput": f / (w + 1)}
    return d


def line(ax, xs, ys, color, label, ls="-", lw=2.0):
    ax.plot(xs, ys, ls, color=color, lw=lw, marker="o", ms=6, mec="white", mew=2,
            label=label, zorder=3)


def series(d, key, field):
    ws = [w for w in WIDTHS if w in d[key]]
    return ws, [d[key][w][field] for w in ws]


def refs(ax, d, field):
    line(ax, *series(d, "comb", field), REF, "combinational (shift-and-subtract)", ls="--")
    line(ax, *series(d, "seq", field), INK2, "sequential restoring", ls=":")


def fig_area(d):
    fig, ax = plt.subplots(figsize=(7.6, 4.6))
    title(ax, "Area: post-fit logic elements (analysis revision)")
    for k in KS:
        line(ax, *series(d, f"k{k}", "le"), K_COL[k], f"pipelined, {k} row{'s' if k > 1 else ''} per stage")
    refs(ax, d, "le")
    width_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [30, 100, 300, 1000, 3000, 10000])
    ax.set_ylim(50, 12000)
    ax.set_ylabel("logic elements")
    ax.legend(frameon=False, fontsize=8.5, loc="upper left")
    fig.tight_layout()
    return fig


def fig_throughput(d):
    fig, ax = plt.subplots(figsize=(7.6, 4.6))
    title(ax, "Throughput at each design's Fmax")
    for k in KS:
        line(ax, *series(d, f"k{k}", "tput"), K_COL[k], f"pipelined, k = {k}")
    refs(ax, d, "tput")
    width_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [1, 3, 10, 30, 100, 300])
    ax.set_ylim(1, 400)
    ax.set_ylabel("million divisions / s")
    ax.legend(frameon=False, fontsize=8.5, loc="lower left", ncol=2)
    fig.tight_layout()
    return fig


def fig_depth(d):
    fig, (a, b) = plt.subplots(1, 2, figsize=(10.0, 4.8))
    title(a, "Area vs rows per stage")
    title(b, "Fmax (= divisions / µs) vs rows per stage")
    for w, col in ((32, S1), (64, S2)):
        ks = [k for k in KS if w in d[f"k{k}"]]
        line(a, ks, [d[f"k{k}"][w]["le"] for k in ks], col, f"{w} / {w}: logic elements")
        line(a, ks, [d[f"k{k}"][w]["regs"] for k in ks], col, f"{w} / {w}: registers", ls="--")
        line(b, ks, [d[f"k{k}"][w]["fmax"] for k in ks], col, f"{w} / {w}")
    for ax in (a, b):
        ax.set_xscale("log", base=2)
        ax.set_xticks(KS)
        ax.set_xticklabels([str(k) for k in KS])
        ax.set_xlabel("rows per pipeline stage k")
        ax.set_yscale("log")
    plain_log(a.yaxis, [300, 1000, 3000, 10000])
    a.set_ylim(250, 10000)
    a.legend(frameon=False, fontsize=8.5, loc="upper center", ncol=2, bbox_to_anchor=(0.5, -0.17))
    plain_log(b.yaxis, [10, 20, 50, 100, 200])
    b.set_ylim(10, 200)
    b.set_ylabel("Fmax (MHz)")
    b.legend(frameon=False, fontsize=8.5, loc="upper right")
    fig.tight_layout(rect=(0, 0.06, 1, 1))
    return fig


def fig_efficiency(d):
    fig, ax = plt.subplots(figsize=(7.6, 4.6))
    title(ax, "Throughput per area (higher is better)")
    for k in KS:
        ws = [w for w in WIDTHS if w in d[f"k{k}"]]
        line(ax, ws, [d[f"k{k}"][w]["tput"] / d[f"k{k}"][w]["le"] * 1000 for w in ws], K_COL[k],
             f"pipelined, k = {k}")
    for key, col, ls, lab in (("comb", REF, "--", "combinational (shift-and-subtract)"),
                              ("seq", INK2, ":", "sequential restoring")):
        ws = [w for w in WIDTHS if w in d[key]]
        line(ax, ws, [d[key][w]["tput"] / d[key][w]["le"] * 1000 for w in ws], col, lab, ls=ls)
    width_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [1, 10, 100, 1000])
    ax.set_ylim(0.5, 1500)
    ax.set_ylabel("million divisions / s per 1,000 LEs")
    ax.legend(frameon=False, fontsize=8.5, loc="upper right")
    fig.tight_layout()
    return fig


def main():
    png = None
    if "--png" in sys.argv:
        png = Path(sys.argv[sys.argv.index("--png") + 1])
        png.mkdir(parents=True, exist_ok=True)
    OUT.mkdir(exist_ok=True)
    d = load()
    figs = {"area_vs_width": fig_area(d), "throughput_vs_width": fig_throughput(d),
            "stage_depth": fig_depth(d), "efficiency_vs_width": fig_efficiency(d)}
    for name, fig in figs.items():
        fig.savefig(OUT / f"{name}.svg")
        if png:
            fig.savefig(png / f"{name}.png", dpi=110)
        plt.close(fig)
        print(f"wrote figures/{name}.svg")


if __name__ == "__main__":
    main()
