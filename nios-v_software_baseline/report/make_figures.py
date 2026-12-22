#!/usr/bin/env python3
"""
make_figures.py - regenerate the figures of REPORT.md (software baseline on
Nios V/m, compared with the hardware multipliers, dividers and matrix multipliers).

  python nios-v_software_baseline/report/make_figures.py [--png <dir>]

Reads ../results/sw_baseline.csv, ../results/sw_vs_hw.csv (scripts/compare.py),
../results/sw_div_baseline.csv and ../results/sw_div_vs_hw.csv (scripts/compare_div.py),
../results/sw_mat_baseline.csv and ../results/sw_mat_vs_hw.csv (scripts/compare_mat.py).
Writes SVG files to figures/ (matplotlib):
  sw_cycles.svg          cycles per product vs width: compiler '*' and hand-written
  latency_vs_c.svg       cycles per product: compiler '*' vs every hardware design
  speedup_vs_c.svg       hardware speed-up over the compiler '*' (latency ratio)
  area_throughput.svg    area vs throughput at 32 and 64 bit, with the Nios V/m system
  div_sw_cycles.svg      cycles per division vs width: compiler '/' '%' and hand-written
  div_latency_vs_c.svg   cycles per division: compiler (typical and worst) vs every hardware divider
  div_speedup_vs_c.svg   hardware divider speed-up over the compiler (typical division)
  div_area_throughput.svg  area vs throughput at 32 and 64 bit, dividers
  mat_sw_cycles.svg      cycles per matrix product vs N: optimised and straightforward C
  mat_cycles_vs_hw.svg   cycles per matrix: software vs the two hardware designs (latency, interval)
  mat_area_throughput.svg  area vs matrices/s at 7 x 7 x 8 and 5 x 5 x 16 bit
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
WIDTHS = [8, 16, 32, 64, 128]
CLK_MHZ = 50.0
NIOS_LE = 5324

# reference data-viz palette (categorical slots in fixed order) + neutrals
S1, S2, S3, S4, S5 = "#257de0", "#f47230", "#00b894", "#f2a600", "#ee7fac"
INK, INK2, REF = "#191919", "#666666", "#8a8a8a"
HW = [("sequential v2 (1 bit/cycle)", "sequential v2", S1),
      ("sequential radix-256 (8 bits/cycle)", "sequential radix-256", S2),
      ("shift-add comb", "shift-and-add (comb.)", S3),
      ("array", "array (carry-save)", S4),
      ("Dadda tree", "Dadda tree", S5)]
S6 = "#7b61ff"
HW_DIV = [("sequential restoring", "sequential restoring", S1),
          ("sequential radix-4 (2 bits/cycle)", "sequential radix-4", S2),
          ("combinational (trimmed)", "combinational", S3),
          ("pipelined array (1 row/stage)", "pipelined array", S4),
          ("Newton-Raphson, Dadda tree", "Newton-Raphson, tree", S5),
          ("Goldschmidt, sequential multipliers", "Goldschmidt, sequential", S6)]

plt.rcParams.update({
    "font.family": "sans-serif", "font.size": 10, "axes.edgecolor": "#bdbdbd",
    "axes.labelcolor": INK, "xtick.color": INK2, "ytick.color": INK2,
    "axes.grid": True, "grid.color": "#e8e8e8", "grid.linewidth": 0.8,
    "axes.spines.top": False, "axes.spines.right": False, "svg.fonttype": "none",
    "figure.facecolor": "white", "axes.facecolor": "white",
})
PLAIN = FuncFormatter(lambda v, _: f"{v:,.0f}" if v >= 1 else f"{v:g}")


def read(path):
    with open(path, encoding="utf-8") as f:
        return list(csv.DictReader(f))


def num(x):
    return None if x in ("", "None", None) else float(x)


def plain_log(axis, ticks):
    axis.set_major_formatter(PLAIN)
    axis.set_minor_formatter(NullFormatter())
    axis.set_ticks(ticks)


def title(ax, text):
    ax.set_title(text, loc="left", fontsize=11, fontweight="bold")


def width_axis(ax, label="operand width W (W x W)"):
    ax.set_xscale("log", base=2)
    ax.set_xticks(WIDTHS)
    ax.set_xticklabels([str(w) for w in WIDTHS])
    ax.set_xlim(6.5, 175)
    ax.set_xlabel(label)


def end_label(ax, x, y, text, color, dy=0):
    ax.annotate(text, (x, y), xytext=(6, dy), textcoords="offset points",
                va="center", fontsize=9, color=INK)
    ax.plot([x], [y], "o", ms=6, color=color, mec="white", mew=2, zorder=4)


def fig_sw_cycles(sw):
    fig, ax = plt.subplots(figsize=(7.4, 4.4))
    title(ax, "Software multiply on Nios V/m: cycles per product (mean of 48 vectors)")
    get = lambda n, k: [num(sw[f"{n}{w}"][k]) for w in WIDTHS]
    # data-dependence band of the compiler '*' (zero operands -> full-length operands)
    ax.fill_between(WIDTHS, get("c_u", "net_min"), get("c_u", "net_max"), color=S1, alpha=0.12,
                    lw=0, label="compiler '*' unsigned, min-max")
    series = [("c_u", "compiler '*' unsigned", S1, "-"), ("c_s", "compiler '*' signed", S1, "--"),
              ("sa_u", "hand-written shift-add unsigned", S2, "-"),
              ("sa_s", "hand-written shift-add signed", S2, "--")]
    for key, lab, col, ls in series:
        ax.plot(WIDTHS, get(key, "net_mean"), ls, color=col, lw=2, marker="o", ms=6, mec="white",
                mew=2, label=lab, zorder=3)
    width_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [30, 100, 300, 1000, 3000, 10000, 30000])
    ax.set_ylim(30, 40000)
    ax.set_ylabel("clock cycles per product (50 MHz)")
    ax.legend(frameon=False, fontsize=8.5, loc="upper left")
    fig.tight_layout()
    return fig


def fig_latency(sw, cmp_rows):
    fig, ax = plt.subplots(figsize=(7.6, 4.6))
    title(ax, "Cycles per product: compiler '*' on Nios V/m vs hardware (unsigned)")
    c = [num(sw[f"c_u{w}"]["net_mean"]) for w in WIDTHS]
    ax.plot(WIDTHS, c, "-", color=INK, lw=2.5, marker="o", ms=7, mec="white", mew=2,
            label="compiler '*' (software)", zorder=4)
    end_label(ax, 128, c[-1], f"compiler '*'  {c[-1]:,.0f}", INK)
    for key, lab, col in HW:
        pts = [(int(r["width"]), num(r["hw_latency_cycles"])) for r in cmp_rows
               if r["hw_design"] == key and r["signed"] == "0" and num(r["hw_latency_cycles"])]
        xs, ys = zip(*pts)
        ax.plot(xs, ys, "-", color=col, lw=2, marker="o", ms=6, mec="white", mew=2, label=lab, zorder=3)
    width_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [1, 3, 10, 30, 100, 300, 1000, 3000, 10000])
    ax.set_ylim(1.2, 30000)
    ax.set_ylabel("latency (clock cycles, 50 MHz)")
    ax.legend(frameon=False, fontsize=8.5, loc="upper left", ncol=2)
    fig.tight_layout()
    return fig


def fig_speedup(cmp_rows):
    fig, ax = plt.subplots(figsize=(7.6, 4.4))
    title(ax, "Hardware speed-up over the compiler '*' (latency ratio, unsigned)")
    for key, lab, col in HW:
        pts = [(int(r["width"]), num(r["speedup_vs_c"])) for r in cmp_rows
               if r["hw_design"] == key and r["signed"] == "0" and num(r["speedup_vs_c"])]
        xs, ys = zip(*pts)
        ax.plot(xs, ys, "-", color=col, lw=2, marker="o", ms=6, mec="white", mew=2, label=lab, zorder=3)
        ax.annotate(f"{ys[-1]:,.0f}x", (xs[-1], ys[-1]), xytext=(7, 0), textcoords="offset points",
                    va="center", fontsize=8.5, color=INK)
    width_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [10, 30, 100, 300, 1000, 3000])
    ax.set_ylim(8, 3500)
    ax.set_ylabel("software cycles / hardware latency")
    ax.legend(frameon=False, fontsize=8.5, loc="upper left")
    fig.tight_layout()
    return fig


def fig_area_throughput(sw, cmp_rows):
    fig, axes = plt.subplots(1, 2, figsize=(9.4, 4.4), sharey=True)
    for ax, w in zip(axes, (32, 64)):
        title(ax, f"{w} x {w} bit, unsigned")
        c = num(sw[f"c_u{w}"]["net_mean"])
        sw_t = CLK_MHZ / c
        # iso-line: same throughput per LE as the Nios V/m system
        xs = [30, 100000]
        ax.plot(xs, [sw_t * x / NIOS_LE for x in xs], ":", color=REF, lw=1.2, zorder=1)
        ax.plot([NIOS_LE], [sw_t], "s", ms=8, color=INK, mec="white", mew=2, zorder=4,
                label="Nios V/m + compiler '*'")
        ax.annotate("Nios V/m system\n+ compiler '*'", (NIOS_LE, sw_t), xytext=(-8, 14),
                    textcoords="offset points", ha="right", fontsize=8.5, color=INK)
        for key, lab, col in HW:
            r = next((r for r in cmp_rows if r["hw_design"] == key and r["signed"] == "0"
                      and int(r["width"]) == w), None)
            if r and num(r["hw_mops"]) and num(r["hw_le"]):
                ax.plot([num(r["hw_le"])], [num(r["hw_mops"])], "o", ms=8, color=col, mec="white",
                        mew=2, zorder=3, label=lab)
        ax.set_xscale("log")
        ax.set_yscale("log")
        plain_log(ax.xaxis, [30, 100, 300, 1000, 3000, 10000])
        ax.set_xlim(30, 20000)
        ax.set_xlabel("logic elements")
    plain_log(axes[0].yaxis, [0.01, 0.1, 1, 10, 100])
    axes[0].set_yticklabels(["0.01", "0.1", "1", "10", "100"])
    axes[0].set_ylim(0.005, 100)
    axes[0].set_ylabel("throughput (million products / s, 50 MHz)")
    axes[0].text(40, 0.008, "dotted: same throughput per LE as the Nios V/m system",
                 fontsize=8, color=INK2)
    handles, labels = axes[1].get_legend_handles_labels()
    fig.legend(handles, labels, frameon=False, fontsize=8.5, loc="lower center", ncol=3)
    fig.tight_layout(rect=(0, 0.12, 1, 1))
    return fig


def div_series(cmp_rows, key, field):
    pts = [(int(r["width"]), num(r[field])) for r in cmp_rows
           if r["hw_design"] == key and r["signed"] == "0" and num(r[field])]
    return zip(*pts) if pts else ((), ())


def fig_div_sw_cycles(sw):
    fig, ax = plt.subplots(figsize=(7.4, 4.4))
    title(ax, "Software divide on Nios V/m: cycles per division (q and r)")
    get = lambda n, k: [num(sw[f"{n}{w}"][k]) for w in WIDTHS]
    ax.fill_between(WIDTHS, get("c_u", "net_min"), get("c_u", "net_max"), color=S1, alpha=0.12,
                    lw=0, label="compiler '/' '%' unsigned, min-max")
    series = [("c_u", "compiler '/' '%' unsigned", S1, "-"), ("c_s", "compiler '/' '%' signed", S1, "--"),
              ("sd_u", "hand-written shift-subtract unsigned", S2, "-"),
              ("sd_s", "hand-written shift-subtract signed", S2, "--")]
    for key, lab, col, ls in series:
        ax.plot(WIDTHS, get(key, "net_mean_random"), ls, color=col, lw=2, marker="o", ms=6,
                mec="white", mew=2, label=lab, zorder=3)
    width_axis(ax, "operand width W (W / W)")
    ax.set_yscale("log")
    plain_log(ax.yaxis, [30, 100, 300, 1000, 3000, 10000, 30000])
    ax.set_ylim(30, 40000)
    ax.set_ylabel("clock cycles per division (mean, random operands)")
    ax.legend(frameon=False, fontsize=8.5, loc="upper left")
    fig.tight_layout()
    return fig


def fig_div_latency(sw, cmp_rows):
    fig, ax = plt.subplots(figsize=(7.6, 4.8))
    title(ax, "Cycles per division: compiler '/' '%' on Nios V/m vs hardware (unsigned)")
    c = [num(sw[f"c_u{w}"]["net_mean_random"]) for w in WIDTHS]
    cw = [num(sw[f"c_u{w}"]["net_max"]) for w in WIDTHS]
    ax.plot(WIDTHS, cw, "--", color=INK, lw=1.6, marker="o", ms=6, mec="white", mew=2,
            label="compiler '/' '%' worst case", zorder=4)
    ax.plot(WIDTHS, c, "-", color=INK, lw=2.5, marker="o", ms=7, mec="white", mew=2,
            label="compiler '/' '%' typical", zorder=4)
    for key, lab, col in HW_DIV:
        xs, ys = div_series(cmp_rows, key, "hw_latency_cycles")
        ax.plot(xs, ys, "-", color=col, lw=2, marker="o", ms=6, mec="white", mew=2, label=lab, zorder=3)
    width_axis(ax, "operand width W (W / W)")
    ax.set_yscale("log")
    plain_log(ax.yaxis, [1, 3, 10, 30, 100, 300, 1000, 3000, 10000, 30000])
    ax.set_ylim(1.2, 40000)
    ax.set_ylabel("latency (clock cycles, 50 MHz)")
    ax.legend(frameon=False, fontsize=8.5, loc="upper left", ncol=2)
    fig.tight_layout()
    return fig


def fig_div_speedup(cmp_rows):
    fig, ax = plt.subplots(figsize=(7.6, 4.4))
    title(ax, "Hardware divider speed-up over the compiler '/' '%' (typical, unsigned)")
    for key, lab, col in HW_DIV:
        xs, ys = div_series(cmp_rows, key, "speedup_vs_c")
        ax.plot(xs, ys, "-", color=col, lw=2, marker="o", ms=6, mec="white", mew=2, label=lab, zorder=3)
        ax.annotate(f"{ys[-1]:,.0f}x", (xs[-1], ys[-1]), xytext=(7, 0), textcoords="offset points",
                    va="center", fontsize=8.5, color=INK)
    width_axis(ax, "operand width W (W / W)")
    ax.set_yscale("log")
    plain_log(ax.yaxis, [3, 10, 30, 100, 300])
    ax.set_ylim(3, 400)
    ax.set_ylabel("software cycles / hardware latency")
    ax.legend(frameon=False, fontsize=8.5, loc="upper left", ncol=2)
    fig.tight_layout()
    return fig


def fig_div_area_throughput(sw, cmp_rows):
    fig, axes = plt.subplots(1, 2, figsize=(9.4, 4.6), sharey=True)
    for ax, w in zip(axes, (32, 64)):
        title(ax, f"{w} / {w} bit, unsigned")
        sw_t = CLK_MHZ / num(sw[f"c_u{w}"]["net_mean_random"])
        xs = [30, 100000]
        ax.plot(xs, [sw_t * x / NIOS_LE for x in xs], ":", color=REF, lw=1.2, zorder=1)
        ax.plot([NIOS_LE], [sw_t], "s", ms=8, color=INK, mec="white", mew=2, zorder=4,
                label="Nios V/m + compiler '/' '%'")
        ax.annotate("Nios V/m system\n+ compiler '/' '%'", (NIOS_LE, sw_t), xytext=(-8, 14),
                    textcoords="offset points", ha="right", fontsize=8.5, color=INK)
        for key, lab, col in HW_DIV:
            r = next((r for r in cmp_rows if r["hw_design"] == key and r["signed"] == "0"
                      and int(r["width"]) == w), None)
            if r:
                ax.plot([num(r["hw_le"])], [num(r["hw_mdivs"])], "o", ms=8, color=col, mec="white",
                        mew=2, zorder=3, label=lab)
        ax.set_xscale("log")
        ax.set_yscale("log")
        plain_log(ax.xaxis, [100, 300, 1000, 3000, 10000])
        ax.set_xlim(100, 30000)
        ax.set_xlabel("logic elements")
    plain_log(axes[0].yaxis, [0.01, 0.1, 1, 10, 100])
    axes[0].set_yticklabels(["0.01", "0.1", "1", "10", "100"])
    axes[0].set_ylim(0.01, 100)
    axes[0].set_ylabel("throughput (million divisions / s, 50 MHz)")
    axes[0].text(120, 0.014, "dotted: same throughput per LE as the Nios V/m system",
                 fontsize=8, color=INK2)
    handles, labels = axes[1].get_legend_handles_labels()
    fig.legend(handles, labels, frameon=False, fontsize=8.5, loc="lower center", ncol=4)
    fig.tight_layout(rect=(0, 0.13, 1, 1))
    return fig


NS = [3, 5, 7]


def n_axis(ax):
    ax.set_xticks(NS)
    ax.set_xticklabels([f"{n} x {n}" for n in NS])
    ax.set_xlim(2.4, 7.6)
    ax.set_xlabel("matrix size N x N")


def fig_mat_sw_cycles(sw):
    fig, ax = plt.subplots(figsize=(7.4, 4.6))
    title(ax, "Software matrix multiply on Nios V/m (random matrices)")
    series = [("mm_u8", "optimised, 8-bit unsigned", S1, "-"), ("mm_s8", "optimised, 8-bit signed", S1, "--"),
              ("mm_u16", "optimised, 16-bit unsigned", S2, "-"), ("mm_s16", "optimised, 16-bit signed", S2, "--"),
              ("mmn_s8", "straightforward, 8-bit signed", S1, ":"),
              ("mmn_s16", "straightforward, 16-bit signed", S2, ":")]
    for key, lab, col, ls in series:
        ys = [num(sw[f"{key}_{n}"]["net_mean_random"]) for n in NS]
        ax.plot(NS, ys, linestyle=ls, color=col, lw=2, marker="o", ms=6, mec="white", mew=2,
                label=lab, zorder=3)
    n_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [1000, 3000, 10000, 30000, 100000, 300000])
    ax.set_ylim(1500, 600000)
    ax.set_ylabel("clock cycles per N x N product (50 MHz)")
    ax.legend(frameon=False, fontsize=8.5, loc="upper left", ncol=2)
    fig.tight_layout()
    return fig


def fig_mat_cycles_vs_hw(sw, rows):
    fig, axes = plt.subplots(1, 2, figsize=(10.0, 4.6), sharey=True)
    for ax, w in zip(axes, (8, 16)):
        title(ax, f"{w}-bit elements, unsigned")
        ys = [num(sw[f"mm_u{w}_{n}"]["net_mean_random"]) for n in NS]
        ax.plot(NS, ys, "-", color=INK, lw=2.5, marker="o", ms=7, mec="white", mew=2,
                label="software, optimised C (typical)", zorder=4)
        for key, lab, col in (("systolic", "systolic array", S1), ("fused", "fused engine", S3)):
            pts = [(int(r["n"]), num(r["hw_latency_cycles"]), num(r["hw_ii_cycles"])) for r in rows
                   if r["hw_design"].startswith(key) and r["width"] == str(w) and r["signed"] == "0"]
            if not pts:
                continue
            xs, lat, ii = zip(*pts)
            ax.plot(xs, lat, "-", color=col, lw=2, marker="o", ms=6, mec="white", mew=2,
                    label=f"{lab}: latency", zorder=3)
            ax.plot(xs, ii, "--", color=col, lw=2, marker="s", ms=6, mec="white", mew=2,
                    label=f"{lab}: one matrix every", zorder=3)
        n_axis(ax)
        ax.set_yscale("log")
        plain_log(ax.yaxis, [1, 3, 10, 30, 100, 300, 1000, 3000, 10000, 30000, 100000])
        ax.set_ylim(2, 150000)
    axes[0].set_ylabel("clock cycles per matrix (50 MHz)")
    handles, labels = axes[0].get_legend_handles_labels()
    fig.legend(handles, labels, frameon=False, fontsize=8.5, loc="lower center", ncol=3)
    fig.tight_layout(rect=(0, 0.13, 1, 1))
    return fig


def fig_mat_area_throughput(sw, rows):
    fig, axes = plt.subplots(1, 2, figsize=(9.4, 4.6), sharey=True)
    for ax, (n, w) in zip(axes, ((7, 8), (5, 16))):
        title(ax, f"{n} x {n}, {w}-bit, unsigned")
        sw_t = CLK_MHZ / num(sw[f"mm_u{w}_{n}"]["net_mean_random"])        # M matrices / s
        xs = [100, 100000]
        ax.plot(xs, [sw_t * x / NIOS_LE for x in xs], ":", color=REF, lw=1.2, zorder=1)
        ax.plot([NIOS_LE], [sw_t], "s", ms=8, color=INK, mec="white", mew=2, zorder=4,
                label="Nios V/m + optimised C")
        ax.annotate("Nios V/m system\n+ optimised C", (NIOS_LE, sw_t), xytext=(-8, 14),
                    textcoords="offset points", ha="right", fontsize=8.5, color=INK)
        for key, lab, col in (("systolic", "systolic array", S1), ("fused", "fused engine", S3)):
            r = next((r for r in rows if r["hw_design"].startswith(key) and r["n"] == str(n)
                      and r["width"] == str(w) and r["signed"] == "0"), None)
            if r:
                ax.plot([num(r["hw_le"])], [num(r["hw_matrices_per_s"]) / 1e6], "o", ms=8, color=col,
                        mec="white", mew=2, zorder=3, label=lab)
        ax.set_xscale("log")
        ax.set_yscale("log")
        plain_log(ax.xaxis, [300, 1000, 3000, 10000, 30000])
        ax.set_xlim(300, 40000)
        ax.set_xlabel("logic elements")
    plain_log(axes[0].yaxis, [0.001, 0.01, 0.1, 1, 10])
    axes[0].set_yticklabels(["0.001", "0.01", "0.1", "1", "10"])
    axes[0].set_ylim(0.0005, 30)
    axes[0].set_ylabel("million matrix products / s (50 MHz)")
    axes[0].text(330, 0.0008, "dotted: same throughput per LE as the Nios V/m system",
                 fontsize=8, color=INK2)
    handles, labels = axes[1].get_legend_handles_labels()
    fig.legend(handles, labels, frameon=False, fontsize=8.5, loc="lower center", ncol=3)
    fig.tight_layout(rect=(0, 0.1, 1, 1))
    return fig


def main():
    png = None
    if "--png" in sys.argv:
        png = Path(sys.argv[sys.argv.index("--png") + 1])
        png.mkdir(parents=True, exist_ok=True)
    sw = {r["name"]: r for r in read(RES / "sw_baseline.csv")}
    cmp_rows = read(RES / "sw_vs_hw.csv")
    OUT.mkdir(exist_ok=True)
    figs = {"sw_cycles": fig_sw_cycles(sw), "latency_vs_c": fig_latency(sw, cmp_rows),
            "speedup_vs_c": fig_speedup(cmp_rows),
            "area_throughput": fig_area_throughput(sw, cmp_rows)}
    sw_div = {r["name"]: r for r in read(RES / "sw_div_baseline.csv")}
    div_rows = read(RES / "sw_div_vs_hw.csv")
    figs.update({"div_sw_cycles": fig_div_sw_cycles(sw_div),
                 "div_latency_vs_c": fig_div_latency(sw_div, div_rows),
                 "div_speedup_vs_c": fig_div_speedup(div_rows),
                 "div_area_throughput": fig_div_area_throughput(sw_div, div_rows)})
    sw_mat = {r["name"]: r for r in read(RES / "sw_mat_baseline.csv")}
    mat_rows = read(RES / "sw_mat_vs_hw.csv")
    figs.update({"mat_sw_cycles": fig_mat_sw_cycles(sw_mat),
                 "mat_cycles_vs_hw": fig_mat_cycles_vs_hw(sw_mat, mat_rows),
                 "mat_area_throughput": fig_mat_area_throughput(sw_mat, mat_rows)})
    for name, fig in figs.items():
        fig.savefig(OUT / f"{name}.svg")
        if png:
            fig.savefig(png / f"{name}.png", dpi=110)
        plt.close(fig)
        print(f"wrote figures/{name}.svg")


if __name__ == "__main__":
    main()
