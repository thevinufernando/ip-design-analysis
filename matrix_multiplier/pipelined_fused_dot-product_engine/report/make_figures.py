#!/usr/bin/env python3
"""
make_figures.py - regenerate the figures of REPORT.md (pipelined fused
dot-product engine), compared with the 2D systolic array (Design A).

  python matrix_multiplier/pipelined_fused_dot-product_engine/report/make_figures.py [--png <dir>]

Reads ../results/quartus_sweep.csv and ../../2d_systolic_array/results/quartus_sweep.csv
(analysis revisions, unsigned rows; this design at P = 3). Writes SVG files to figures/:
  area_vs_n.svg         post-fit LEs vs N, both designs, 8- and 16-bit elements
  throughput_vs_n.svg   multiply-accumulates per second at own Fmax vs N, both designs
  efficiency_vs_n.svg   throughput per area (GMAC/s per 1,000 LEs) vs N, both designs
  pipeline_depth.svg    7 x 7 x 16 bit: Fmax and LEs vs tree stages per pipeline segment P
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
RES_B = HERE.parent / "results" / "quartus_sweep.csv"
RES_A = HERE.parents[1] / "2d_systolic_array" / "results" / "quartus_sweep.csv"
OUT = HERE / "figures"
NS = [3, 5, 7]
DEVICE_LES = 22320
EST_A_7x7_W16 = 37761                  # 2d_systolic_array/results/synthesis_estimate_7x7_w16.txt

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


def cfg(s):
    return dict(kv.split("=", 1) for kv in s.split(";"))


def load(path, design):
    d, pipe = {8: {}, 16: {}}, {}
    for r in csv.DictReader(open(path, encoding="utf-8")):
        c = cfg(r["config"])
        if c["SIGNED"] != "0" or r["status"] != "ok":
            continue
        n, w = int(c["N"]), int(c["W"])
        p = {"le": int(r["le_total"]), "fmax": float(r["fmax_slow_85c_mhz"])}
        if design == "B" and c["P"] != "3":
            pipe[int(c["P"])] = p
            continue
        p["macs"] = (n * n if design == "A" else n) * p["fmax"]      # MAC per second (M)
        if design == "B" and n == 7 and w == 16:
            pipe[3] = p
        d[w][n] = p
    return d, pipe


def title(ax, text):
    ax.set_title(text, loc="left", fontsize=11, fontweight="bold")


def n_axis(ax):
    ax.set_xticks(NS)
    ax.set_xticklabels([f"{n} x {n}" for n in NS])
    ax.set_xlim(2.4, 7.6)
    ax.set_xlabel("matrix size N x N")


def plain_log(axis, ticks):
    axis.set_major_formatter(PLAIN)
    axis.set_minor_formatter(NullFormatter())
    axis.set_ticks(ticks)


def line(ax, xs, ys, color, label, ls="-", marker="o"):
    ax.plot(xs, ys, linestyle=ls, color=color, lw=2, marker=marker, ms=7, mec="white", mew=2,
            label=label, zorder=3)


def series(d, w, fn):
    xs = sorted(d[w])
    return xs, [fn(d[w][n], n) for n in xs]


def both(ax, A, B, fn):
    for w in (8, 16):
        xs, ys = series(B, w, fn)
        line(ax, xs, ys, COL[w], f"fused engine (B), {w} bit")
        xs, ys = series(A, w, fn)
        line(ax, xs, ys, COL[w], f"systolic array (A), {w} bit", ls="--", marker="s")


def fig_area(A, B):
    fig, ax = plt.subplots(figsize=(7.4, 4.6))
    title(ax, "Area: post-fit logic elements (analysis revision, unsigned)")
    both(ax, A, B, lambda p, n: p["le"])
    ax.plot([7], [EST_A_7x7_W16], "x", color=COL[16], ms=10, mew=2.5, zorder=4,
            label="systolic 7 x 7 x 16: synthesis estimate (no fit)")
    ax.axhline(DEVICE_LES, color=REF, lw=1.2, ls=":")
    ax.text(7.55, DEVICE_LES * 0.86, "EP4CE22 capacity: 22,320 LEs", fontsize=8.5, color=INK2, ha="right")
    n_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [1000, 3000, 10000, 30000, 100000])
    ax.set_ylim(700, 200000)
    ax.set_ylabel("logic elements")
    ax.legend(frameon=False, fontsize=8, loc="upper left", ncol=2)
    fig.tight_layout()
    return fig


def fig_throughput(A, B):
    fig, ax = plt.subplots(figsize=(7.4, 4.6))
    title(ax, "Throughput at own Fmax: B does N MACs per cycle, A does N^2")
    both(ax, A, B, lambda p, n: p["macs"] / 1000)
    n_axis(ax)
    ax.set_ylim(0, 7)
    ax.set_ylabel("G multiply-accumulates / s")
    ax.legend(frameon=False, fontsize=8, loc="upper left")
    fig.tight_layout()
    return fig


def fig_efficiency(A, B):
    fig, ax = plt.subplots(figsize=(7.4, 4.6))
    title(ax, "Throughput per area: falls with N for B (N^2 buffers, N-wide tree)")
    both(ax, A, B, lambda p, n: p["macs"] / p["le"])
    n_axis(ax)
    ax.set_ylim(0, 0.8)
    ax.set_ylabel("G multiply-accumulates / s per 1,000 LEs")
    ax.legend(frameon=False, fontsize=8, loc="upper right")
    fig.tight_layout()
    return fig


def fig_pipeline(pipe):
    ps = sorted(pipe)
    fig, axes = plt.subplots(1, 2, figsize=(9.2, 4.0))
    ax = axes[0]
    title(ax, "7 x 7 x 16 bit: Fmax vs pipeline segment")
    line(ax, range(len(ps)), [pipe[p]["fmax"] for p in ps], S1, "Fmax")
    ax.set_ylim(0, 140)
    ax.set_ylabel("Fmax (MHz)")
    ax = axes[1]
    title(ax, "... and logic elements")
    line(ax, range(len(ps)), [pipe[p]["le"] for p in ps], S2, "LEs")
    ax.set_ylim(0, 14000)
    ax.set_ylabel("logic elements")
    for ax in axes:
        ax.set_xticks(range(len(ps)))
        ax.set_xticklabels([("16 (none)" if p == 16 else str(p)) for p in ps])
        ax.set_xlabel("tree stages per pipeline segment P")
    fig.tight_layout()
    return fig


def main():
    png = None
    if "--png" in sys.argv:
        png = Path(sys.argv[sys.argv.index("--png") + 1])
        png.mkdir(parents=True, exist_ok=True)
    OUT.mkdir(exist_ok=True)
    A, _ = load(RES_A, "A")
    B, pipe = load(RES_B, "B")
    figs = {"area_vs_n": fig_area(A, B), "throughput_vs_n": fig_throughput(A, B),
            "efficiency_vs_n": fig_efficiency(A, B), "pipeline_depth": fig_pipeline(pipe)}
    for name, fig in figs.items():
        fig.savefig(OUT / f"{name}.svg")
        if png:
            fig.savefig(png / f"{name}.png", dpi=110)
        plt.close(fig)
        print(f"wrote figures/{name}.svg")


if __name__ == "__main__":
    main()
