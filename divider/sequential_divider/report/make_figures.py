#!/usr/bin/env python3
"""
make_figures.py - regenerate the figures of REPORT.md (sequential dividers:
restoring, non-restoring, radix 2^k), compared with the combinational divider.

  python divider/sequential_divider/report/make_figures.py [--png <dir>]

Reads ../results/quartus_sweep.csv and the combinational divider's sweep
(../../shift_and_substract_core/results/). Writes SVG files to figures/:
  area_vs_width.svg          post-fit LEs vs W (W / W, unsigned)
  fmax_vs_width.svg          worst-case Fmax vs W
  area_latency_tradeoff.svg  time per division (L / Fmax) vs LEs, 32 and 128 bit
  efficiency_vs_width.svg    throughput per area vs W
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
COMB = HERE.parents[1] / "shift_and_substract_core" / "results"
OUT = HERE / "figures"
WIDTHS = [8, 16, 32, 64, 128]

# reference data-viz palette (categorical slots in fixed order) + neutrals
S1, S2, S3, S4, S5 = "#257de0", "#f47230", "#00b894", "#f2a600", "#ee7fac"
INK, INK2, REF = "#191919", "#666666", "#8a8a8a"
# (key, label, VARIANT, BITS_PER_CYCLE, colour)
DESIGNS = [("v1", "restoring", 1, 1, S1), ("v2", "non-restoring", 2, 1, S2),
           ("r2", "radix-4 (k = 2)", 3, 2, S3), ("r4", "radix-16 (k = 4)", 3, 4, S4),
           ("r8", "radix-256 (k = 8)", 3, 8, S5)]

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
    ax.set_xlim(6.5, 150)
    ax.set_xlabel("operand width W (W / W, unsigned)")


def cfg(s):
    return dict(kv.split("=", 1) for kv in s.split(";"))


def latency(v, k, w):
    return w + 1 if v == 1 else -(-w // k) + 2


def load():
    """design key -> {W: {le, fmax, L, t_ns}}; 'comb' = combinational divider"""
    d = {key: {} for key, *_ in DESIGNS}
    d["comb"] = {}
    for r in csv.DictReader(open(RES / "quartus_sweep.csv", encoding="utf-8")):
        c = cfg(r["config"])
        if c["WN"] != c["WD"] or c["SIGNED"] != "0":
            continue
        v, k, w = int(c["VARIANT"]), int(c["BITS_PER_CYCLE"]), int(c["WN"])
        for key, _, dv, dk, _ in DESIGNS:
            if (v, k) == (dv, dk):
                f = float(r["fmax_slow_85c_mhz"])
                L = latency(v, k, w)
                d[key][w] = {"le": int(r["le_total"]), "fmax": f, "L": L, "t": L / f * 1000}
    for r in csv.DictReader(open(COMB / "quartus_sweep.csv", encoding="utf-8")):
        c = cfg(r["config"])
        if c["WN"] == c["WD"] and c["SIGNED"] == "0" and c["ARCH"] == "1" and r["status"] == "ok":
            f = float(r["fmax_slow_85c_mhz"])
            d["comb"][int(c["WN"])] = {"le": int(r["le_total"]), "fmax": f, "L": 1, "t": 1000 / f}
    return d


def line(ax, xs, ys, color, label, ls="-", lw=2.0):
    ax.plot(xs, ys, ls, color=color, lw=lw, marker="o", ms=6, mec="white", mew=2,
            label=label, zorder=3)


def series(d, key, field):
    ws = [w for w in WIDTHS if w in d[key]]
    return ws, [d[key][w][field] for w in ws]


def fig_area(d):
    fig, ax = plt.subplots(figsize=(7.6, 4.6))
    title(ax, "Area: post-fit logic elements (analysis revision, W / W unsigned)")
    for key, label, _, _, col in DESIGNS:
        line(ax, *series(d, key, "le"), col, label)
    line(ax, *series(d, "comb", "le"), REF, "combinational divider (trimmed)", ls="--")
    width_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [30, 100, 300, 1000, 3000, 10000])
    ax.set_ylim(50, 8000)
    ax.set_ylabel("logic elements (incl. 2·(WN+WD) data registers)")
    ax.legend(frameon=False, fontsize=8.5, loc="upper left")
    fig.tight_layout()
    return fig


def fig_fmax(d):
    fig, ax = plt.subplots(figsize=(7.6, 4.6))
    title(ax, "Worst-case Fmax (slow 85 °C)")
    for key, label, _, _, col in DESIGNS:
        line(ax, *series(d, key, "fmax"), col, label)
    line(ax, *series(d, "comb", "fmax"), REF, "combinational divider (trimmed)", ls="--")
    ax.axhline(50, color=REF, lw=1.0, ls=":")
    ax.text(150, 46, "50 MHz board clock", fontsize=8.5, color=INK2, ha="right", va="top")
    width_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [2, 5, 10, 20, 50, 100, 200, 300])
    ax.set_ylim(2, 400)
    ax.set_ylabel("Fmax (MHz)")
    ax.legend(frameon=False, fontsize=8.5, loc="lower left", ncol=2)
    fig.tight_layout()
    return fig


def fig_tradeoff(d):
    fig, axes = plt.subplots(1, 2, figsize=(10.0, 4.4))
    for ax, w in zip(axes, (32, 128)):
        title(ax, f"{w} / {w} bit: area vs time per division")
        for key, label, _, _, col in DESIGNS:
            p = d[key][w]
            ax.plot([p["le"]], [p["t"]], "o", ms=9, color=col, mec="white", mew=2, zorder=3,
                    label=label)
            ax.annotate(f"{p['L']} cyc", (p["le"], p["t"]), xytext=(7, 4),
                        textcoords="offset points", fontsize=8, color=INK2)
        if w in d["comb"]:
            p = d["comb"][w]
            ax.plot([p["le"]], [p["t"]], "s", ms=8, color=REF, mec="white", mew=2, zorder=3,
                    label="combinational")
            ax.annotate("1 cyc", (p["le"], p["t"]), xytext=(7, 4), textcoords="offset points",
                        fontsize=8, color=INK2)
        ax.set_xscale("log")
        ax.set_xlabel("logic elements")
        ax.xaxis.set_major_formatter(PLAIN)
        ax.xaxis.set_minor_formatter(NullFormatter())
    axes[0].set_xticks([200, 300, 500, 1000, 2000])
    axes[0].set_xlim(180, 2000)
    axes[0].set_ylim(0, 230)
    axes[1].set_xticks([1000, 2000, 3000])
    axes[1].set_xlim(800, 4000)
    axes[1].set_ylim(0, 1800)
    axes[0].set_ylabel("time per division at Fmax (ns) = L / Fmax")
    handles, labels = axes[0].get_legend_handles_labels()
    fig.legend(handles, labels, frameon=False, fontsize=8.5, loc="lower center", ncol=6)
    fig.tight_layout(rect=(0, 0.08, 1, 1))
    return fig


def fig_efficiency(d):
    fig, ax = plt.subplots(figsize=(7.6, 4.6))
    title(ax, "Throughput per area (higher is better)")
    for key, label, _, _, col in DESIGNS:
        ws = [w for w in WIDTHS if w in d[key]]
        ys = [d[key][w]["fmax"] / d[key][w]["L"] / d[key][w]["le"] * 1000 for w in ws]
        line(ax, ws, ys, col, label)
    ws = [w for w in WIDTHS if w in d["comb"]]
    line(ax, ws, [d["comb"][w]["fmax"] / d["comb"][w]["le"] * 1000 for w in ws], REF,
         "combinational divider (trimmed)", ls="--")
    width_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [0.1, 1, 10, 100, 1000])
    ax.set_ylim(0.15, 1500)
    ax.set_ylabel("million divisions / s per 1,000 LEs (at Fmax)")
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
    figs = {"area_vs_width": fig_area(d), "fmax_vs_width": fig_fmax(d),
            "area_latency_tradeoff": fig_tradeoff(d), "efficiency_vs_width": fig_efficiency(d)}
    for name, fig in figs.items():
        fig.savefig(OUT / f"{name}.svg")
        if png:
            fig.savefig(png / f"{name}.png", dpi=110)
        plt.close(fig)
        print(f"wrote figures/{name}.svg")


if __name__ == "__main__":
    main()
