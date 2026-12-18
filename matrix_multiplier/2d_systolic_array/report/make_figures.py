#!/usr/bin/env python3
"""
make_figures.py - regenerate the figures of REPORT.md (2D output-stationary
systolic array matrix multiplier).

  python matrix_multiplier/2d_systolic_array/report/make_figures.py [--png <dir>]

Reads ../results/quartus_sweep.csv (analysis revision, unsigned rows) and
../results/board_results.csv. Writes SVG files to figures/:
  area_vs_n.svg        post-fit LEs vs N for 8- and 16-bit elements (7 x 7 x 16:
                       synthesis estimate, does not fit)
  throughput_vs_n.svg  multiply-accumulates per second vs N: at each
                       configuration's own Fmax and on the 50 MHz board
  latency_vs_n.svg     time for one matrix product vs N: at own Fmax and at 50 MHz
  efficiency_vs_n.svg  throughput per area (GMAC/s per 1,000 LEs) vs N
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
OUT = HERE / "figures"
NS = [3, 5, 7]
DEVICE_LES = 22320
EST_7x7_W16 = 37761                    # results/synthesis_estimate_7x7_w16.txt
BOARD_MHZ = 50.0

S1, S2 = "#257de0", "#f47230"
INK, INK2, REF = "#191919", "#666666", "#8a8a8a"
COL = {8: S1, 16: S2}

plt.rcParams.update({
    "font.family": "sans-serif", "font.size": 10, "axes.edgecolor": "#bdbdbd",
    "axes.labelcolor": INK, "xtick.color": INK2, "ytick.color": INK2,
    "axes.grid": True, "grid.color": "#e8e8e8", "grid.linewidth": 0.8,
    "axes.spines.top": False, "axes.spines.right": False, "svg.fonttype": "none",
    "figure.facecolor": "white", "axes.facecolor": "white",
})
PLAIN = FuncFormatter(lambda v, _: f"{v:,.0f}" if v >= 1 else f"{v:g}")


def load():
    d = {8: {}, 16: {}}
    for r in csv.DictReader(open(RES / "quartus_sweep.csv", encoding="utf-8")):
        c = dict(kv.split("=", 1) for kv in r["config"].split(";"))
        if c["SIGNED"] != "0" or r["status"] != "ok":
            continue
        n, w = int(c["N"]), int(c["W"])
        f = float(r["fmax_slow_85c_mhz"])
        d[w][n] = {"le": int(r["le_total"]), "fmax": f, "L": 3 * n + 2}
    return d


def title(ax, text):
    ax.set_title(text, loc="left", fontsize=11, fontweight="bold")


def n_axis(ax):
    ax.set_xticks(NS)
    ax.set_xticklabels([f"{n} x {n}" for n in NS])
    ax.set_xlim(2.4, 7.6)
    ax.set_xlabel("matrix size N x N")


def plain_log(axis, ticks, labels=None):
    axis.set_major_formatter(PLAIN)
    axis.set_minor_formatter(NullFormatter())
    axis.set_ticks(ticks)
    if labels:
        axis.set_ticklabels(labels)


def line(ax, xs, ys, color, label, ls="-", marker="o"):
    ax.plot(xs, ys, linestyle=ls, color=color, lw=2, marker=marker, ms=7, mec="white", mew=2,
            label=label, zorder=3)


def series(d, w, fn):
    xs = sorted(d[w])
    return xs, [fn(d[w][n], n) for n in xs]


def fig_area(d):
    fig, ax = plt.subplots(figsize=(7.4, 4.4))
    title(ax, "Area: post-fit logic elements (analysis revision, unsigned)")
    for w in (8, 16):
        xs, ys = series(d, w, lambda p, n: p["le"])
        line(ax, xs, ys, COL[w], f"{w}-bit elements")
    ax.plot([5, 7], [d[16][5]["le"], EST_7x7_W16], ":", color=COL[16], lw=1.5, zorder=2)
    ax.plot([7], [EST_7x7_W16], "x", color=COL[16], ms=10, mew=2.5, zorder=4,
            label="7 x 7, 16 bit: synthesis estimate (does not fit)")
    ax.axhline(DEVICE_LES, color=REF, lw=1.2, ls="--")
    ax.text(2.5, DEVICE_LES * 1.08, "EP4CE22 capacity: 22,320 LEs", fontsize=8.5, color=INK2)
    n_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [1000, 3000, 10000, 30000])
    ax.set_ylim(1000, 60000)
    ax.set_ylabel("logic elements")
    ax.legend(frameon=False, fontsize=8.5, loc="lower right")
    fig.tight_layout()
    return fig


def fig_throughput(d):
    fig, ax = plt.subplots(figsize=(7.4, 4.4))
    title(ax, "Throughput: multiply-accumulates per second (N^2 per cycle)")
    for w in (8, 16):
        xs, ys = series(d, w, lambda p, n: n * n * p["fmax"] / 1000)
        line(ax, xs, ys, COL[w], f"{w}-bit, own Fmax")
        xs, ys = series(d, w, lambda p, n: n * n * BOARD_MHZ / 1000)
        line(ax, xs, ys, COL[w], f"{w}-bit, 50 MHz board", ls="--", marker="s")
    n_axis(ax)
    ax.set_ylim(0, 7)
    ax.set_ylabel("G multiply-accumulates / s")
    ax.legend(frameon=False, fontsize=8.5, loc="upper left")
    fig.tight_layout()
    return fig


def fig_latency(d):
    fig, ax = plt.subplots(figsize=(7.4, 4.4))
    title(ax, "Latency of one matrix product (3N + 2 cycles)")
    for w in (8, 16):
        xs, ys = series(d, w, lambda p, n: p["L"] * 1000 / p["fmax"])
        line(ax, xs, ys, COL[w], f"{w}-bit, own Fmax")
    xs = NS
    line(ax, xs, [(3 * n + 2) * 1000 / BOARD_MHZ for n in xs], INK2, "any width, 50 MHz board",
         ls="--", marker="s")
    n_axis(ax)
    ax.set_ylim(0, 500)
    ax.set_ylabel("ns (first slice in -> last row of C out)")
    ax.legend(frameon=False, fontsize=8.5, loc="upper left")
    fig.tight_layout()
    return fig


def fig_efficiency(d):
    fig, ax = plt.subplots(figsize=(7.4, 4.2))
    title(ax, "Throughput per area: constant in N")
    for w in (8, 16):
        xs, ys = series(d, w, lambda p, n: n * n * p["fmax"] / p["le"])
        line(ax, xs, ys, COL[w], f"{w}-bit elements")
        for x, y in zip(xs, ys):
            ax.annotate(f"{y:.2f}", (x, y), xytext=(0, 9), textcoords="offset points", ha="center",
                        fontsize=8.5, color=INK)
    n_axis(ax)
    ax.set_ylim(0, 0.8)
    ax.set_ylabel("G multiply-accumulates / s per 1,000 LEs")
    ax.legend(frameon=False, fontsize=8.5, loc="center right")
    fig.tight_layout()
    return fig


def main():
    png = None
    if "--png" in sys.argv:
        png = Path(sys.argv[sys.argv.index("--png") + 1])
        png.mkdir(parents=True, exist_ok=True)
    OUT.mkdir(exist_ok=True)
    d = load()
    figs = {"area_vs_n": fig_area(d), "throughput_vs_n": fig_throughput(d),
            "latency_vs_n": fig_latency(d), "efficiency_vs_n": fig_efficiency(d)}
    for name, fig in figs.items():
        fig.savefig(OUT / f"{name}.svg")
        if png:
            fig.savefig(png / f"{name}.png", dpi=110)
        plt.close(fig)
        print(f"wrote figures/{name}.svg")


if __name__ == "__main__":
    main()
