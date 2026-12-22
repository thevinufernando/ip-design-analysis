#!/usr/bin/env python3
"""
make_analysis.py - cross-design analysis of the matrix multipliers.

  python matrix_multiplier/analysis/make_analysis.py [--png <dir>]

Merges the committed results of both matrix-multiplier projects and the Nios V/m
software baseline (matrix multiplication) into one table and draws the figures
of ANALYSIS_REPORT.md. Same structure as multiplier/ and divider/analysis.

Inputs (read only):
  matrix_multiplier/<design>/results/quartus_sweep.csv   area, Fmax (analysis revisions)
  matrix_multiplier/<design>/results/board_results.csv   latency L / matrix interval II at 50 MHz
  matrix_multiplier/2d_systolic_array/results/synthesis_estimate_7x7_w16.txt  (7 x 7 x 16, no fit)
  nios-v_software_baseline/results/sw_mat_baseline.csv   software cycles per matrix product
Outputs:
  summary.csv            one row per design, N, element width, signedness (and pipeline depth P)
  figures/*.svg          area, Fmax, latency, throughput, efficiency, area-vs-throughput
--png <dir> also writes PNG previews there (not committed).

Definitions ("own clock" = each design clocked at its own worst-case Fmax, slow 85 C):
  L, II         latency (first slice in -> last row of C out) and matrix interval in cycles,
                measured on the board at 50 MHz (identical in simulation)
  latency_ns    L / Fmax   (as in the two design reports)
  matrices/s    Fmax / II;  MAC/s = N^3 * Fmax / II
  area-time     LEs x latency_ns
Software: optimised C (mm_*) and the straightforward triple loop (mmn_*) on the Nios V/m
system (5,324 LEs) at its own Fmax 70.2 MHz; 'typical' = mean over random matrices,
'worst' = slowest measured.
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
MAT = HERE.parent
SWRES = MAT.parent / "nios-v_software_baseline" / "results"
OUT = HERE / "figures"
NS = [3, 5, 7]
DEVICE_LES = 22320
NIOS = dict(le=5324, m9k=38, fmax=70.2)       # Nios V/m system (niosv_baseline.fit/.sta)
BENCH_MHZ = 50.0
EST_A_7x7_W16 = 37761

# key -> (label, project, board name prefix)
DESIGNS = {
    "sa": ("systolic array (A)", "2d_systolic_array", "sa"),
    "fd": ("fused dot-product engine (B)", "pipelined_fused_dot-product_engine", "fd"),
}
S1, S2, S3 = "#257de0", "#f47230", "#00b894"
INK, INK2, REF = "#191919", "#666666", "#8a8a8a"
COL = {"sa": S1, "fd": S3}

plt.rcParams.update({
    "font.family": "sans-serif", "font.size": 10, "axes.edgecolor": "#bdbdbd",
    "axes.labelcolor": INK, "xtick.color": INK2, "ytick.color": INK2,
    "axes.grid": True, "grid.color": "#e8e8e8", "grid.linewidth": 0.8,
    "axes.spines.top": False, "axes.spines.right": False, "svg.fonttype": "none",
    "figure.facecolor": "white", "axes.facecolor": "white",
})
PLAIN = FuncFormatter(lambda v, _: f"{v:,.0f}" if v >= 1 else f"{v:g}")


# ----------------------------------------------------------------------------- data
def read(path):
    with open(path, encoding="utf-8") as f:
        return list(csv.DictReader(f))


def cfg(s):
    return dict(kv.split("=", 1) for kv in s.split(";") if "=" in kv)


def build_rows():
    rows = []
    for key, (label, proj, bpre) in DESIGNS.items():
        res = MAT / proj / "results"
        board = {r["name"]: r for r in read(res / "board_results.csv")}
        builds = {r["config"]: r for r in read(res / "board_builds.csv")}
        for s in read(res / "quartus_sweep.csv"):
            c = cfg(s["config"])
            if s["status"] != "ok":
                continue
            n, w, sg = int(c["N"]), int(c["W"]), int(c["SIGNED"])
            p = int(c.get("P", 0)) or None
            design = key if (p in (None, 3)) else f"{key}_p{p}"
            bname = f"{bpre}_{n}x{n}_w{w}_{'s' if sg else 'u'}"
            b = board.get(bname) if design == key else None
            bb = builds.get(bname) if design == key else None
            le, fmax = int(s["le_total"]), float(s["fmax_slow_85c_mhz"])
            # L / II: board (identical to simulation); for the P study take the
            # simulated latency of the signed 7 x 7 x 16 runs (fused engine report)
            if b:
                L, II = int(b["latency_cycles"]), float(b["ii_cycles"])
            elif key == "fd":
                L = {1: 69, 2: 64, 4: 61, 16: 59}.get(p)
                II = float(n * n)
            else:
                L = II = None
            lat = L / fmax * 1000 if L else None
            mats = fmax / II if II else None                      # M matrices / s
            rows.append(dict(
                design=design, label=label + (f", P = {p}" if design != key else ""), kind="hw",
                n=n, width=w, signed=sg, pipe_p=p, fit=1, le=le, le_pct=round(100 * le / DEVICE_LES, 1),
                registers=int(s["registers"] or 0), mem_bits=int(s["mem_bits"] or 0), fmax_mhz=fmax,
                logic_levels=s.get("sta_slow_85c_logic_levels") or None,
                board_latency_cycles=L, board_ii_cycles=II,
                board_le=int(bb["le_total"]) if bb else None,
                board_mmat_per_s=round(BENCH_MHZ / II, 4) if II else None,
                latency_ns=round(lat, 1) if lat else None,
                mmat_per_s=round(mats, 3) if mats else None,
                gmac_per_s=round(n ** 3 * mats / 1000, 3) if mats else None,
                area_time_le_ns=round(le * lat) if lat else None,
                gmac_per_s_per_kle=round(n ** 3 * mats / le, 4) if mats else None))
    # the systolic array's 7 x 7 x 16: synthesis estimate only
    rows.append(dict(design="sa", label="systolic array (A)", kind="hw", n=7, width=16, signed=0,
                     fit=0, le=EST_A_7x7_W16, le_pct=round(100 * EST_A_7x7_W16 / DEVICE_LES, 1)))
    # software
    sw = {r["name"]: r for r in read(SWRES / "sw_mat_baseline.csv")}
    for pre, label in (("mm", "software: optimised C"), ("mmn", "software: straightforward C")):
        for n in NS:
            for w in (8, 16):
                for sg in (0, 1):
                    r = sw[f"{pre}_{'s' if sg else 'u'}{w}_{n}"]
                    cyc, worst = float(r["net_mean_random"]), int(r["net_max"])
                    lat = cyc / NIOS["fmax"] * 1000
                    mats = NIOS["fmax"] / cyc
                    rows.append(dict(
                        design=f"{pre}_sw", label=label, kind="sw", n=n, width=w, signed=sg, fit=1,
                        le=NIOS["le"], le_pct=round(100 * NIOS["le"] / DEVICE_LES, 1),
                        fmax_mhz=NIOS["fmax"], board_latency_cycles=round(cyc, 1),
                        board_ii_cycles=round(cyc, 1), sw_worst_cycles=worst,
                        board_mmat_per_s=round(BENCH_MHZ / cyc, 6),
                        latency_ns=round(lat, 1), mmat_per_s=round(mats, 6),
                        gmac_per_s=round(n ** 3 * mats / 1000, 6),
                        area_time_le_ns=round(NIOS["le"] * lat),
                        gmac_per_s_per_kle=round(n ** 3 * mats / NIOS["le"], 7)))
    return rows


def write_csv(rows, path):
    keys = []
    for r in rows:
        keys += [k for k in r if k not in keys]
    with open(path, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=keys)
        w.writeheader()
        w.writerows(rows)


# -------------------------------------------------------------------------- figures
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


def series(rows, design, w, field, signed=0):
    pts = sorted((r["n"], r[field]) for r in rows if r["design"] == design and r["width"] == w
                 and r["signed"] == signed and r.get("fit", 1) and r.get(field) is not None)
    return zip(*pts) if pts else ((), ())


def line(ax, xs, ys, color, label, ls="-", marker="o", lw=2.0):
    ax.plot(xs, ys, linestyle=ls, color=color, lw=lw, marker=marker, ms=7, mec="white", mew=2,
            label=label, zorder=3)


def hw_lines(ax, rows, field, scale=1.0):
    for d, lab in (("sa", "systolic array (A)"), ("fd", "fused engine (B)")):
        for w, ls, mk in ((8, "-", "o"), (16, "--", "s")):
            xs, ys = series(rows, d, w, field)
            line(ax, xs, [y * scale for y in ys], COL[d], f"{lab}, {w} bit", ls=ls, marker=mk)


def sw_lines(ax, rows, field, scale=1.0):
    for w, ls, mk in ((8, "-", "o"), (16, "--", "s")):
        xs, ys = series(rows, "mm_sw", w, field)
        line(ax, xs, [y * scale for y in ys], INK, f"software, optimised C, {w} bit", ls=ls, marker=mk, lw=2.5)


def fig_area(rows):
    fig, ax = plt.subplots(figsize=(7.6, 4.6))
    title(ax, "Area: post-fit logic elements (analysis revision, unsigned)")
    hw_lines(ax, rows, "le")
    ax.plot([7], [EST_A_7x7_W16], "x", color=COL["sa"], ms=10, mew=2.5, zorder=4,
            label="systolic 7 x 7 x 16: synthesis estimate (no fit)")
    ax.axhline(DEVICE_LES, color=REF, lw=1.2, ls=":")
    ax.text(7.55, DEVICE_LES * 0.86, "EP4CE22 capacity: 22,320 LEs", fontsize=8.5, color=INK2, ha="right")
    ax.axhline(NIOS["le"], color=INK, lw=1.0, ls=":")
    ax.text(7.55, NIOS["le"] * 0.86, "Nios V/m system: 5,324 LEs", fontsize=8.5, color=INK, ha="right")
    n_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [1000, 3000, 10000, 30000, 100000])
    ax.set_ylim(700, 200000)
    ax.set_ylabel("logic elements")
    ax.legend(frameon=False, fontsize=8, loc="upper left", ncol=2)
    fig.tight_layout()
    return fig


def fig_fmax(rows):
    fig, ax = plt.subplots(figsize=(7.6, 4.4))
    title(ax, "Worst-case Fmax (slow corner, 85 C)")
    hw_lines(ax, rows, "fmax_mhz")
    ax.axhline(BENCH_MHZ, color=REF, lw=1.2, ls=":")
    ax.text(7.55, BENCH_MHZ * 1.05, "50 MHz board clock", fontsize=8.5, color=INK2, ha="right", va="bottom")
    n_axis(ax)
    ax.set_ylim(0, 230)
    ax.set_ylabel("Fmax (MHz)")
    ax.legend(frameon=False, fontsize=8, loc="lower left", ncol=2)
    fig.tight_layout()
    return fig


def fig_latency(rows):
    fig, ax = plt.subplots(figsize=(7.6, 4.6))
    title(ax, "Latency of one matrix product, each design at its own Fmax")
    sw_lines(ax, rows, "latency_ns")
    hw_lines(ax, rows, "latency_ns")
    n_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [30, 100, 300, 1000, 3000, 10000, 30000, 100000, 1000000],
              ["30", "100", "300", "1 µs", "3 µs", "10 µs", "30 µs", "100 µs", "1 ms"])
    ax.set_ylim(40, 3000000)
    ax.set_ylabel("latency (ns)")
    ax.legend(frameon=False, fontsize=8, loc="upper left", ncol=2)
    fig.tight_layout()
    return fig


def fig_throughput(rows):
    fig, ax = plt.subplots(figsize=(7.6, 5.4))
    title(ax, "Throughput: multiply-accumulates per second at own Fmax")
    sw_lines(ax, rows, "gmac_per_s", 1000)
    hw_lines(ax, rows, "gmac_per_s", 1000)
    n_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [1, 10, 100, 1000, 10000], ["1 M", "10 M", "100 M", "1 G", "10 G"])
    ax.set_ylim(0.3, 20000)
    ax.set_ylabel("multiply-accumulates / s")
    ax.legend(frameon=False, fontsize=8, loc="upper center", bbox_to_anchor=(0.5, -0.16), ncol=2)
    fig.tight_layout()
    return fig


def fig_efficiency(rows):
    fig, ax = plt.subplots(figsize=(7.6, 5.4))
    title(ax, "Throughput per area (MAC/s per 1,000 LEs, own Fmax)")
    sw_lines(ax, rows, "gmac_per_s_per_kle", 1000)
    hw_lines(ax, rows, "gmac_per_s_per_kle", 1000)
    n_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [0.1, 1, 10, 100, 1000], ["0.1 M", "1 M", "10 M", "100 M", "1 G"])
    ax.set_ylim(0.05, 3000)
    ax.set_ylabel("multiply-accumulates / s per 1,000 LEs")
    ax.legend(frameon=False, fontsize=8, loc="upper center", bbox_to_anchor=(0.5, -0.16), ncol=2)
    fig.tight_layout()
    return fig


def fig_area_throughput(rows):
    fig, axes = plt.subplots(1, 2, figsize=(10.0, 4.8), sharey=True)
    for ax, w in zip(axes, (8, 16)):
        title(ax, f"{w}-bit elements: area vs throughput (own Fmax)")
        for d, mk in (("sa", "o"), ("fd", "s")):
            for r in rows:
                if r["design"] == d and r["width"] == w and r["signed"] == 0 and r.get("fit", 1):
                    ax.plot([r["le"]], [r["mmat_per_s"]], mk, ms=9, color=COL[d], mec="white", mew=2, zorder=3)
                    ax.annotate(f"{r['n']}x{r['n']}", (r["le"], r["mmat_per_s"]), xytext=(7, 0),
                                textcoords="offset points", va="center", fontsize=8, color=INK)
        for r in rows:
            if r["design"] == "mm_sw" and r["width"] == w and r["signed"] == 0:
                ax.plot([r["le"]], [r["mmat_per_s"]], "D", ms=7, color=INK, mec="white", mew=1.5, zorder=3)
                ax.annotate(f"{r['n']}x{r['n']}", (r["le"], r["mmat_per_s"]), xytext=(7, 0),
                            textcoords="offset points", va="center", fontsize=8, color=INK)
        ax.set_xscale("log")
        ax.set_yscale("log")
        plain_log(ax.xaxis, [1000, 3000, 10000, 30000])
        ax.set_xlim(600, 40000)
        ax.set_xlabel("logic elements")
    plain_log(axes[0].yaxis, [0.001, 0.01, 0.1, 1, 10, 100], ["0.001", "0.01", "0.1", "1", "10", "100"])
    axes[0].set_ylim(0.0005, 200)
    axes[0].set_ylabel("million matrix products / s")
    hs = [plt.Line2D([], [], marker="o", ls="", color=COL["sa"], ms=8, label="systolic array (A)"),
          plt.Line2D([], [], marker="s", ls="", color=COL["fd"], ms=8, label="fused engine (B)"),
          plt.Line2D([], [], marker="D", ls="", color=INK, ms=7, label="Nios V/m + optimised C")]
    fig.legend(handles=hs, frameon=False, fontsize=8.5, loc="lower center", ncol=3)
    fig.tight_layout(rect=(0, 0.08, 1, 1))
    return fig


def main():
    png = None
    if "--png" in sys.argv:
        png = Path(sys.argv[sys.argv.index("--png") + 1])
        png.mkdir(parents=True, exist_ok=True)
    rows = build_rows()
    write_csv(rows, HERE / "summary.csv")
    print(f"wrote summary.csv ({len(rows)} rows)")
    OUT.mkdir(exist_ok=True)
    figs = {"area_vs_n": fig_area(rows), "fmax_vs_n": fig_fmax(rows), "latency_vs_n": fig_latency(rows),
            "throughput_vs_n": fig_throughput(rows), "efficiency_vs_n": fig_efficiency(rows),
            "area_throughput": fig_area_throughput(rows)}
    for name, fig in figs.items():
        fig.savefig(OUT / f"{name}.svg")
        if png:
            fig.savefig(png / f"{name}.png", dpi=110)
        plt.close(fig)
        print(f"wrote figures/{name}.svg")


if __name__ == "__main__":
    main()
