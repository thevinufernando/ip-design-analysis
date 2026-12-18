#!/usr/bin/env python3
"""
make_analysis.py - cross-design analysis of all divider designs.

  python divider/analysis/make_analysis.py [--png <dir>]

Merges the committed results of every divider project and the Nios V/m software
baseline (division) into one table (W / W, unsigned) and draws the figures of
ANALYSIS_REPORT.md. Same structure as multiplier/analysis/make_analysis.py.

Inputs (read only):
  divider/<design>/results/quartus_sweep.csv    area, Fmax (analysis revisions)
  divider/<design>/results/board_results.csv    latency / II measured on the board at 50 MHz
  divider/shift_and_substract_core/results/delay_results.csv  measured propagation delay
  nios-v_software_baseline/results/sw_div_baseline.csv        software cycles per division
Outputs:
  summary.csv            one row per design and width (all metrics)
  figures/*.svg          area, Fmax, latency, throughput, area-time, Pareto, measured delay
--png <dir> also writes PNG previews there (not committed).

Latency L (cycles, accept -> result valid, as the bench counts it) where a width was
not run on the board: the design's cycle formula, which every board run matched:
  sequential restoring W + 1, non-restoring W + 2, radix 2^k ceil(W/k) + 2,
  pipelined ceil(W/k) + 2 (II = 1), multiplicative worst case 7 + M*c + 1.
Combinational dividers on the board: L = COMB_CYCLES + 1 (multicycle wrapper), board only.

Definitions ("own clock" = each design clocked at its own worst-case Fmax, slow 85 C):
  latency_ns    operands registered -> result registered:
                combinational one period; all others (L - 1) periods (L without the
                accept / operand-capture cycle; multiplicative: worst case)
  throughput    combinational and pipelined: Fmax (a new division every cycle);
                sequential and multiplicative: Fmax / L (one division at a time; II = L)
  area-time     LEs x latency_ns
Software: compiler '/' '%' on the Nios V/m system (5,324 LEs) at its own Fmax 70.2 MHz;
'typical' = mean over random-length operands, 'worst' = slowest measured division.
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
DIV = HERE.parent
SWRES = DIV.parent / "nios-v_software_baseline" / "results"
OUT = HERE / "figures"
WIDTHS = [8, 16, 32, 64, 128]
DEVICE_LES = 22320
NIOS = dict(le=5324, m9k=38, fmax=70.2)       # Nios V/m system (niosv_baseline.fit/.sta)
BENCH_MHZ = 50.0


def mdiv_latency(w, algo, arch):
    """Worst-case latency of the multiplicative dividers (their report, Section 2)."""
    bits, it = 9, 0
    while bits < w + 1:
        bits, it = 2 * bits - 1, it + 1
    mw = (max(w + 6, w + 1, w) + 3) // 4 * 4
    m = 2 * it + 2 if algo == 0 else it + 2
    c = 3 if arch == 0 else mw // 4 + 3
    return 7 + m * c + 1


V = lambda **kv: (lambda c: all(c.get(k) == str(v) for k, v in kv.items()))  # noqa: E731

# key -> (label, project, kind, sweep matcher, board name pattern, L formula(w) or None)
#   kind: comb | seq | pipe | mdiv
DESIGNS = {
    "ct":   ("combinational (trimmed)", "shift_and_substract_core", "comb", V(ARCH=1),
             "div_{w}x{w}_{s}", None),
    "cf":   ("combinational (full stages)", "shift_and_substract_core", "comb", V(ARCH=0),
             "div_{w}x{w}_{s}_arch0", None),
    "rest": ("sequential restoring", "sequential_divider", "seq", V(VARIANT=1),
             "v1_{w}x{w}_{s}", lambda w: w + 1),
    "nrst": ("sequential non-restoring", "sequential_divider", "seq", V(VARIANT=2),
             "v2_{w}x{w}_{s}", lambda w: w + 2),
    "r2":   ("radix-4 (2 bits/cycle)", "sequential_divider", "seq", V(VARIANT=3, BITS_PER_CYCLE=2),
             "r2_{w}x{w}_{s}", lambda w: math.ceil(w / 2) + 2),
    "r4":   ("radix-16 (4 bits/cycle)", "sequential_divider", "seq", V(VARIANT=3, BITS_PER_CYCLE=4),
             "r4_{w}x{w}_{s}", lambda w: math.ceil(w / 4) + 2),
    "r8":   ("radix-256 (8 bits/cycle)", "sequential_divider", "seq", V(VARIANT=3, BITS_PER_CYCLE=8),
             "r8_{w}x{w}_{s}", lambda w: math.ceil(w / 8) + 2),
    "p1":   ("pipelined array, 1 row/stage", "array_divider", "pipe", V(ROWS_PER_STAGE=1),
             "pipe_{w}x{w}_{s}_k1", lambda w: w + 2),
    "p2":   ("pipelined array, 2 rows/stage", "array_divider", "pipe", V(ROWS_PER_STAGE=2),
             "pipe_{w}x{w}_{s}_k2", lambda w: math.ceil(w / 2) + 2),
    "p4":   ("pipelined array, 4 rows/stage", "array_divider", "pipe", V(ROWS_PER_STAGE=4),
             "pipe_{w}x{w}_{s}_k4", lambda w: math.ceil(w / 4) + 2),
    "p8":   ("pipelined array, 8 rows/stage", "array_divider", "pipe", V(ROWS_PER_STAGE=8),
             "pipe_{w}x{w}_{s}_k8", lambda w: math.ceil(w / 8) + 2),
    "nrt":  ("Newton-Raphson, Dadda tree", "multiplicative_divider", "mdiv", V(ALGO=0, MULT_ARCH=0),
             "nr_tree_{w}x{w}_{s}", lambda w: mdiv_latency(w, 0, 0)),
    "gst":  ("Goldschmidt, 2 Dadda trees", "multiplicative_divider", "mdiv", V(ALGO=1, MULT_ARCH=0),
             "gs_tree_{w}x{w}_{s}", lambda w: mdiv_latency(w, 1, 0)),
    "nrs":  ("Newton-Raphson, sequential mult.", "multiplicative_divider", "mdiv", V(ALGO=0, MULT_ARCH=1),
             "nr_seq_{w}x{w}_{s}", lambda w: mdiv_latency(w, 0, 1)),
    "gss":  ("Goldschmidt, 2 sequential mult.", "multiplicative_divider", "mdiv", V(ALGO=1, MULT_ARCH=1),
             "gs_seq_{w}x{w}_{s}", lambda w: mdiv_latency(w, 1, 1)),
}

# figures: six representative designs (fixed palette order) + software (ink)
S1, S2, S3, S4, S5, S6 = "#257de0", "#f47230", "#00b894", "#f2a600", "#ee7fac", "#7b61ff"
INK, INK2, REF = "#191919", "#666666", "#8a8a8a"
MAIN = [("rest", S1), ("r2", S2), ("ct", S3), ("p1", S4), ("nrt", S5), ("gss", S6)]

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


def square_unsigned(c, w):
    return c.get("WN") == str(w) and c.get("WD") == str(w) and c.get("SIGNED") == "0"


def build_rows():
    sw = {r["name"]: r for r in read(SWRES / "sw_div_baseline.csv")}
    rows = []
    for key, (label, proj, kind, match, bname, formula) in DESIGNS.items():
        res = DIV / proj / "results"
        sweep = read(res / "quartus_sweep.csv")
        board = {r["name"]: r for r in read(res / "board_results.csv")}
        for w in WIDTHS:
            s = next((r for r in sweep if square_unsigned(cfg(r["config"]), w)
                      and match(cfg(r["config"])) and r["status"] == "ok"), None)
            if s is None:
                continue
            le = int(s["le_total"])
            fmax = float(s["fmax_slow_85c_mhz"])
            b = board.get(bname.format(w=w, s="uu")) or board.get(bname.format(w=w, s="ss"))
            L = II = None
            src = None
            if b:
                L, src = int(b["latency_cycles"]), "board"
                II = 1.0 if kind == "pipe" else float(L)      # mdiv: worst case (burst avg in board csv)
            elif formula:
                L, src = formula(w), "formula"
                II = 1.0 if kind == "pipe" else float(L)
            if kind == "comb":
                lat_ns, tput = 1000.0 / fmax, fmax
            else:
                lat_ns = (formula(w) - 1) * 1000.0 / fmax
                tput = fmax if kind == "pipe" else fmax / formula(w)
            row = dict(design=key, label=label, kind=kind, width=w, le=le,
                       le_pct=round(100 * le / DEVICE_LES, 1), registers=int(s["registers"] or 0),
                       mem_bits=int(s["mem_bits"] or 0), fmax_mhz=fmax,
                       logic_levels=s.get("sta_slow_85c_logic_levels") or None,
                       board_latency_cycles=L, board_ii_cycles=II, board_source=src,
                       board_mdivs=round(BENCH_MHZ / II, 3) if II else None,
                       meets_50mhz=int(fmax >= BENCH_MHZ) if kind != "comb" else None,
                       latency_ns=round(lat_ns, 2), throughput_mdivs=round(tput, 3),
                       area_time_le_ns=round(le * lat_ns),
                       mdivs_per_kle=round(tput / le * 1000, 3))
            c = sw.get(f"c_u{w}")
            if c:
                typ, worst = float(c["net_mean_random"]), int(c["net_max"])
                if L:
                    row["speedup_vs_c_board"] = round(typ / L, 1)
                    row["speedup_vs_c_worst_board"] = round(worst / L, 1)
                row["speedup_vs_c_time"] = round((typ * 1000 / NIOS["fmax"]) / lat_ns, 1)
            rows.append(row)
    # software rows: compiler '/' '%' and hand-written, Nios V/m system area, own clock 70.2 MHz
    for pre, label in (("c_u", "software: compiler '/' '%'"), ("sd_u", "software: hand-written")):
        for w in WIDTHS:
            c = sw[f"{pre}{w}"]
            cyc, worst = float(c["net_mean_random"]), int(c["net_max"])
            lat = cyc * 1000 / NIOS["fmax"]
            rows.append(dict(design=pre.rstrip("_u") + "_sw", label=label, kind="sw", width=w,
                             le=NIOS["le"], le_pct=round(100 * NIOS["le"] / DEVICE_LES, 1),
                             fmax_mhz=NIOS["fmax"], board_latency_cycles=round(cyc, 1),
                             board_ii_cycles=round(cyc, 1), board_source="board",
                             board_mdivs=round(BENCH_MHZ / cyc, 4), meets_50mhz=1,
                             sw_worst_cycles=worst,
                             latency_ns=round(lat, 1), throughput_mdivs=round(NIOS["fmax"] / cyc, 4),
                             area_time_le_ns=round(NIOS["le"] * lat),
                             mdivs_per_kle=round(NIOS["fmax"] / cyc / NIOS["le"] * 1000, 5)))
    return rows


def delay_rows():
    p = DIV / "shift_and_substract_core" / "results" / "delay_results.csv"
    return {r["name"]: r for r in read(p)}


def write_csv(rows, path):
    keys = []
    for r in rows:
        keys += [k for k in r if k not in keys]
    with open(path, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=keys)
        w.writeheader()
        w.writerows(rows)


# -------------------------------------------------------------------------- figures
def plain_log(axis, ticks, labels=None):
    axis.set_major_formatter(PLAIN)
    axis.set_minor_formatter(NullFormatter())
    axis.set_ticks(ticks)
    if labels:
        axis.set_ticklabels(labels)


def title(ax, text):
    ax.set_title(text, loc="left", fontsize=11, fontweight="bold")


def width_axis(ax):
    ax.set_xscale("log", base=2)
    ax.set_xticks(WIDTHS)
    ax.set_xticklabels([str(w) for w in WIDTHS])
    ax.set_xlim(6.5, 185)
    ax.set_xlabel("operand width W (W / W, unsigned)")


def series(rows, key, field):
    pts = [(r["width"], r[field]) for r in rows if r["design"] == key and r.get(field)]
    return zip(*pts) if pts else ([], [])


def line(ax, xs, ys, color, label, ls="-", lw=2.0, marker="o"):
    ax.plot(xs, ys, linestyle=ls, color=color, lw=lw, marker=marker, ms=6, mec="white", mew=2,
            label=label, zorder=3)


def lab(key):
    return DESIGNS[key][0]


def fig_area(rows):
    fig, ax = plt.subplots(figsize=(7.6, 4.6))
    title(ax, "Area: post-fit logic elements (analysis revision, W / W unsigned)")
    for key, col in MAIN:
        xs, ys = series(rows, key, "le")
        line(ax, xs, ys, col, lab(key))
    ax.axhline(DEVICE_LES, color=REF, lw=1.2, ls="--")
    ax.text(7, DEVICE_LES * 1.12, "EP4CE22 capacity: 22,320 LEs", fontsize=8.5, color=INK2)
    ax.axhline(NIOS["le"], color=INK, lw=1.2, ls=":")
    ax.text(7, NIOS["le"] * 1.12, "Nios V/m system (software baseline): 5,324 LEs", fontsize=8.5, color=INK)
    width_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [30, 100, 300, 1000, 3000, 10000, 30000])
    ax.set_ylim(40, 60000)
    ax.set_ylabel("logic elements")
    ax.legend(frameon=False, fontsize=8.5, loc="lower right", ncol=1)
    fig.tight_layout()
    return fig


def fig_fmax(rows):
    fig, ax = plt.subplots(figsize=(7.6, 4.4))
    title(ax, "Worst-case Fmax (slow corner, 85 C) of each design")
    for key, col in MAIN:
        xs, ys = series(rows, key, "fmax_mhz")
        line(ax, xs, ys, col, lab(key))
    ax.axhline(BENCH_MHZ, color=REF, lw=1.2, ls="--")
    ax.text(180, BENCH_MHZ * 1.07, "50 MHz board clock", fontsize=8.5, color=INK2, ha="right", va="bottom")
    width_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [3, 10, 30, 100, 300])
    ax.set_ylim(2.5, 450)
    ax.set_ylabel("Fmax (MHz)")
    ax.legend(frameon=False, fontsize=8.5, loc="lower left", ncol=2)
    fig.tight_layout()
    return fig


def fig_latency(rows):
    fig, ax = plt.subplots(figsize=(7.6, 4.6))
    title(ax, "Latency of one division, each design at its own Fmax")
    xs, ys = series(rows, "c_sw", "latency_ns")
    line(ax, xs, ys, INK, "software: compiler '/' '%' typical (Nios V/m, 70.2 MHz)", lw=2.5)
    for key, col in MAIN:
        xs, ys = series(rows, key, "latency_ns")
        line(ax, xs, ys, col, lab(key))
    width_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [10, 30, 100, 300, 1000, 3000, 10000, 30000, 100000],
              ["10", "30", "100", "300", "1 µs", "3 µs", "10 µs", "30 µs", "100 µs"])
    ax.set_ylim(8, 200000)
    ax.set_ylabel("latency (ns)")
    ax.legend(frameon=False, fontsize=8.5, loc="upper left", ncol=2)
    fig.tight_layout()
    return fig


def fig_throughput(rows):
    fig, ax = plt.subplots(figsize=(7.6, 5.6))
    title(ax, "Throughput, each design at its own Fmax")
    xs, ys = series(rows, "c_sw", "throughput_mdivs")
    line(ax, xs, ys, INK, "software: compiler '/' '%' typical (Nios V/m, 70.2 MHz)", lw=2.5)
    for key, col in MAIN:
        xs, ys = series(rows, key, "throughput_mdivs")
        line(ax, xs, ys, col, lab(key))
    width_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [0.01, 0.1, 1, 10, 100], ["0.01", "0.1", "1", "10", "100"])
    ax.set_ylim(0.005, 600)
    ax.set_ylabel("million divisions / s")
    ax.legend(frameon=False, fontsize=8.5, loc="upper center", bbox_to_anchor=(0.5, -0.16), ncol=2)
    fig.tight_layout()
    return fig


def fig_area_time(rows):
    fig, ax = plt.subplots(figsize=(7.6, 4.6))
    title(ax, "Area-time product (LEs x latency at own Fmax; lower is better)")
    xs, ys = series(rows, "c_sw", "area_time_le_ns")
    line(ax, xs, ys, INK, "software: compiler '/' '%' typical (Nios V/m system)", lw=2.5)
    for key, col in MAIN:
        xs, ys = series(rows, key, "area_time_le_ns")
        line(ax, xs, ys, col, lab(key))
    width_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [1e3, 1e4, 1e5, 1e6, 1e7, 1e8, 1e9],
              ["1k", "10k", "100k", "1M", "10M", "100M", "1G"])
    ax.set_ylim(500, 3e9)
    ax.set_ylabel("LE x ns")
    ax.legend(frameon=False, fontsize=8.5, loc="upper left", ncol=2)
    fig.tight_layout()
    return fig


SHORT = {"ct": "comb. trimmed", "cf": "comb. full", "rest": "restoring", "nrst": "non-restoring",
         "r2": "radix-4", "r4": "radix-16", "r8": "radix-256", "p1": "pipe k=1", "p2": "pipe k=2",
         "p4": "pipe k=4", "p8": "pipe k=8", "nrt": "NR tree", "gst": "GS trees",
         "nrs": "NR seq.", "gss": "GS seq."}


def pareto(pts):
    front = [r for r in pts if not any(o["le"] <= r["le"] and o["latency_ns"] <= r["latency_ns"]
                                       and (o["le"], o["latency_ns"]) != (r["le"], r["latency_ns"])
                                       for o in pts)]
    return sorted(front, key=lambda r: r["le"])


# label offsets (points) and alignment per width: the 64-bit designs cluster tightly
OFFS = {
    32: dict(rest=(-9, -10, "right"), nrst=(-9, 9, "right"), r2=(5, 12, "left"), r4=(0, -15, "center"),
             r8=(0, -15, "center"), ct=(8, -7, "left"), cf=(8, -6, "left"), p8=(-9, 7, "right"),
             p4=(8, -8, "left"), p2=(8, 5, "left"), p1=(8, 4, "left")),
    64: dict(rest=(-9, -10, "right"), nrst=(-9, 11, "right"), r2=(2, 16, "center"), r4=(2, -16, "center"),
             r8=(8, 7, "left"), ct=(8, -6, "left"), cf=(8, -8, "left"), p8=(-10, 13, "right"),
             p4=(-10, -11, "right"), p2=(8, 12, "left"), p1=(8, 5, "left")),
}


def fig_pareto(rows):
    fig, axes = plt.subplots(2, 1, figsize=(9.0, 9.0))
    colors = dict(MAIN)
    for ax, w in zip(axes, (32, 64)):
        title(ax, f"{w} / {w} bit: area vs latency (own Fmax)")
        pts = [r for r in rows if r["width"] == w and r["kind"] != "sw"]
        front = pareto(pts)
        ax.plot([r["le"] for r in front], [r["latency_ns"] for r in front], "-", color=REF, lw=1.2,
                zorder=1, label="Pareto front")
        for r in pts:
            col = colors.get(r["design"], REF)
            ax.plot([r["le"]], [r["latency_ns"]], "o", ms=8, color=col, mec="white", mew=2, zorder=3)
            dx, dy, ha = OFFS[w].get(r["design"], (8, 0, "left"))
            far = abs(dx) > 9 or abs(dy) > 9
            ax.annotate(SHORT[r["design"]], (r["le"], r["latency_ns"]), xytext=(dx, dy),
                        textcoords="offset points", va="center", ha=ha, fontsize=8, color=INK,
                        arrowprops=dict(arrowstyle="-", lw=0.6, color=REF) if far else None)
        ax.set_xscale("log")
        ax.set_yscale("log")
        plain_log(ax.xaxis, [100, 300, 1000, 3000, 10000])
        ax.set_xlim(150, 30000)
        ax.set_xlabel("logic elements")
        plain_log(ax.yaxis, [30, 100, 300, 1000, 3000])
        ax.set_ylim(70 if w == 32 else 200, 1200 if w == 32 else 3000)
        ax.set_ylabel("latency (ns)")
    axes[0].legend(frameon=False, fontsize=8.5, loc="upper right")
    fig.tight_layout()
    return fig


def fig_measured_delay(drows):
    fig, ax = plt.subplots(figsize=(7.6, 4.4))
    title(ax, "Combinational divider (trimmed): measured delay vs static timing")
    ws = [8, 16, 32]
    meas = [float(drows[f"probe_{w}x{w}_uu"]["window_core_ns"]) for w in ws]
    sta = [float(drows[f"probe_{w}x{w}_uu"]["sta_slow_85c_window_ns"]) for w in ws]
    fast = [float(drows[f"probe_{w}x{w}_uu"]["sta_fast_0c_window_ns"]) for w in ws]
    line(ax, ws, sta, REF, "STA, slow corner 85 C", ls="--")
    line(ax, ws, meas, S3, "measured on the board (error-free window)")
    line(ax, ws, fast, INK2, "STA, fast corner 0 C", ls=":")
    ax.set_xscale("log", base=2)
    ax.set_xticks(ws)
    ax.set_xticklabels([str(w) for w in ws])
    ax.set_xlim(6.5, 40)
    ax.set_xlabel("operand width W (W / W, unsigned)")
    ax.set_yscale("log")
    plain_log(ax.yaxis, [5, 10, 20, 50, 100, 200])
    ax.set_ylim(5, 200)
    ax.set_ylabel("launch-to-capture window (ns)")
    ax.legend(frameon=False, fontsize=8.5, loc="upper left")
    fig.tight_layout()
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
    figs = {"area_vs_width": fig_area(rows), "fmax_vs_width": fig_fmax(rows),
            "latency_vs_width": fig_latency(rows), "throughput_vs_width": fig_throughput(rows),
            "area_time": fig_area_time(rows), "pareto_32_64": fig_pareto(rows),
            "measured_delay": fig_measured_delay(delay_rows())}
    for name, fig in figs.items():
        fig.savefig(OUT / f"{name}.svg")
        if png:
            fig.savefig(png / f"{name}.png", dpi=110)
        plt.close(fig)
        print(f"wrote figures/{name}.svg")


if __name__ == "__main__":
    main()
