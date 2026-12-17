#!/usr/bin/env python3
"""
make_analysis.py - cross-design analysis of all multiplier designs (Step 10).

  python multiplier/analysis/make_analysis.py [--png <dir>]

Merges the committed results of every multiplier project and the Nios V/m software
baseline into one table (W x W, unsigned) and draws the figures of ANALYSIS_REPORT.md.

Inputs (read only):
  multiplier/<design>/results/quartus_sweep.csv   area, Fmax (analysis revisions)
  multiplier/<design>/results/board_results.csv   latency / II measured on the board at 50 MHz
  multiplier/<design>/results/delay_results.csv   measured propagation delay (combinational)
  nios-v_software_baseline/results/sw_baseline.csv  software cycles per product
Outputs:
  summary.csv            one row per design and width (all metrics)
  figures/*.svg          area, Fmax, latency, throughput, area-time, Pareto, measured delay
--png <dir> also writes PNG previews there (not committed).

Definitions ("own clock" = each design clocked at its own worst-case Fmax, slow 85 C):
  latency_ns    time from the operands being captured in registers to the product being
                registered: combinational one period (1000 / Fmax); sequential ceil(W/k)
                periods (the iterations after the load cycle)
  throughput    combinational: Fmax (registered core, a new product every cycle);
                sequential: Fmax / (ceil(W/k) + 1)  (II includes the load cycle)
  board_*       latency / II in cycles as measured on the board at 50 MHz (accept -> valid,
                includes the operand-capture cycle; combinational cores in comb_handshake)
  area-time     LEs x latency_ns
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
MUL = HERE.parent
SWRES = MUL.parent / "nios-v_software_baseline" / "results"
OUT = HERE / "figures"
WIDTHS = [8, 16, 32, 64, 128]
DEVICE_LES = 22320
NIOS = dict(le=5324, m9k=38, fmax=70.2)       # Nios V/m system (niosv_baseline.fit/.sta)
BENCH_MHZ = 50.0

# design key -> (label, project, kind, k bits/cycle, sweep matcher, board name prefix)
DESIGNS = {
    "sa":   ("shift-and-add (comb.)", "shift_and_add_core", "comb", None,
             lambda c, w: c.get("WIDTH") == str(w) and c.get("SIGNED") == "0" and c.get("ARCH") == "1",
             "same"),
    "v1":   ("sequential v1", "sequential_multiplier", "seq", 1,
             lambda c, w: c.get("VARIANT") == "1" and c.get("BITS_PER_CYCLE") == "1", "v1"),
    "v2":   ("sequential v2", "sequential_multiplier", "seq", 1,
             lambda c, w: c.get("VARIANT") == "2" and c.get("BITS_PER_CYCLE") == "1", "v2"),
    "r2":   ("radix-4 (2 bits/cycle)", "sequential_multiplier", "seq", 2,
             lambda c, w: c.get("VARIANT") == "3" and c.get("BITS_PER_CYCLE") == "2", "r2"),
    "r4":   ("radix-16 (4 bits/cycle)", "sequential_multiplier", "seq", 4,
             lambda c, w: c.get("VARIANT") == "3" and c.get("BITS_PER_CYCLE") == "4", "r4"),
    "r8":   ("radix-256 (8 bits/cycle)", "sequential_multiplier", "seq", 8,
             lambda c, w: c.get("VARIANT") == "3" and c.get("BITS_PER_CYCLE") == "8", "r8"),
    "arr":  ("array (carry-save)", "array_multiplier", "comb", None,
             lambda c, w: c.get("FINAL_ADDER") == "0", "arr"),
    "wal":  ("Wallace tree", "tree_multiplier", "comb", None, lambda c, w: c.get("TREE") == "0", "wal"),
    "dad":  ("Dadda tree", "tree_multiplier", "comb", None, lambda c, w: c.get("TREE") == "1", "dad"),
}
DELAY_NAME = {"sa": "probe_{w}x{w}_uu", "arr": "probe_{w}x{w}_uu",
              "wal": "probe_wal_{w}x{w}_uu", "dad": "probe_dad_{w}x{w}_uu"}

# figures: five representative designs (fixed palette order) + software (ink)
S1, S2, S3, S4, S5 = "#257de0", "#f47230", "#00b894", "#f2a600", "#ee7fac"
INK, INK2, REF = "#191919", "#666666", "#8a8a8a"
MAIN = [("v2", S1), ("r8", S2), ("sa", S3), ("arr", S4), ("dad", S5)]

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
    wa, wb = c.get("WA", c.get("WIDTH")), c.get("WB", c.get("WIDTH"))
    return (wa == str(w) and wb == str(w) and c.get("A_SIGNED", c.get("SIGNED", "0")) == "0"
            and c.get("B_SIGNED", "0") == "0" and c.get("AUTO_SWAP", "1") == "1")


def build_rows():
    sw = {r["name"]: r for r in read(SWRES / "sw_baseline.csv")}
    rows = []
    for key, (label, proj, kind, k, match, bprefix) in DESIGNS.items():
        res = MUL / proj / "results"
        sweep = [r for r in read(res / "quartus_sweep.csv")]
        board = {r["name"]: r for r in read(res / "board_results.csv")}
        delay = {r["name"]: r for r in read(res / "delay_results.csv")} if (res / "delay_results.csv").exists() else {}
        for w in WIDTHS:
            s = next((r for r in sweep if square_unsigned(cfg(r["config"]), w)
                      and match(cfg(r["config"]), w)), None)
            if s is None:
                continue
            fit = s["status"] == "ok"
            le = int(s["le_total"] or s["map_le_estimate"])
            fmax = float(s["fmax_slow_85c_mhz"]) if fit and s["fmax_slow_85c_mhz"] else None
            b = board.get(f"{bprefix}_{w}x{w}_uu") or board.get(f"{bprefix}_{w}x{w}_ss")
            L = int(b["latency_cycles"]) if b else None
            II = float(b["ii_cycles"]) if b else None
            src = "board" if b else None
            if kind == "seq" and L is None:
                L = II = math.ceil(w / k) + 1
                src = "formula"
            d = delay.get(DELAY_NAME.get(key, "").format(w=w))
            if kind == "comb":
                lat_ns = 1000.0 / fmax if fmax else None
                tput = fmax
            else:
                n = math.ceil(w / k)               # iterations after the load cycle
                lat_ns = n * 1000.0 / fmax if fmax else None
                tput = fmax / (n + 1) if fmax else None   # II = n + 1 (load cannot overlap)
            row = dict(design=key, label=label, kind=kind, width=w, fit=int(fit), le=le,
                       le_pct=round(100 * le / DEVICE_LES, 1),
                       registers=int(s["registers"] or 0) if fit else None, fmax_mhz=fmax,
                       logic_levels=s.get("sta_slow_85c_logic_levels") or None,
                       board_latency_cycles=L, board_ii_cycles=II, board_source=src,
                       board_mops=round(BENCH_MHZ / II, 3) if II else None,
                       meets_50mhz=int(fmax >= BENCH_MHZ) if fmax else None,
                       measured_window_ns=float(d["window_core_ns"]) if d else None,
                       sta_window_ns=float(d["sta_slow_85c_window_ns"]) if d and d["sta_slow_85c_window_ns"] else None,
                       latency_ns=round(lat_ns, 2) if lat_ns else None,
                       throughput_mops=round(tput, 3) if tput else None,
                       area_time_le_ns=round(le * lat_ns) if lat_ns else None,
                       mops_per_kle=round(tput / le * 1000, 3) if tput else None)
            c = sw.get(f"c_u{w}")
            if c and row["latency_ns"]:
                cyc = float(c["net_mean"])
                row["speedup_vs_c_board"] = round(cyc / L, 1) if L else None
                row["speedup_vs_c_time"] = round((cyc * 1000 / NIOS["fmax"]) / lat_ns, 1)
            rows.append(row)
    # software rows (compiler '*' and hand-written), Nios V/m system area
    for pre, label in (("c_u", "software: compiler '*'"), ("sa_u", "software: hand-written")):
        for w in WIDTHS:
            c = sw[f"{pre}{w}"]
            cyc = float(c["net_mean"])
            lat = cyc * 1000 / NIOS["fmax"]
            rows.append(dict(design=pre.rstrip("_u") + "_sw", label=label, kind="sw", width=w, fit=1,
                             le=NIOS["le"], le_pct=round(100 * NIOS["le"] / DEVICE_LES, 1),
                             fmax_mhz=NIOS["fmax"], board_latency_cycles=round(cyc, 1),
                             board_ii_cycles=round(cyc, 1), board_source="board",
                             board_mops=round(BENCH_MHZ / cyc, 4), meets_50mhz=1,
                             latency_ns=round(lat, 1), throughput_mops=round(NIOS["fmax"] / cyc, 4),
                             area_time_le_ns=round(NIOS["le"] * lat),
                             mops_per_kle=round(NIOS["fmax"] / cyc / NIOS["le"] * 1000, 5)))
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
    ax.set_xlabel("operand width W (W x W, unsigned)")


def series(rows, key, field, fit_only=True):
    pts = [(r["width"], r[field]) for r in rows if r["design"] == key and r.get(field)
           and (r["fit"] or not fit_only)]
    return zip(*pts) if pts else ([], [])


def line(ax, xs, ys, color, label, ls="-", lw=2.0, marker="o"):
    ax.plot(xs, ys, ls, color=color, lw=lw, marker=marker, ms=6, mec="white", mew=2,
            label=label, zorder=3)


def lab(key):
    return DESIGNS[key][0]


def fig_area(rows):
    fig, ax = plt.subplots(figsize=(7.6, 4.6))
    title(ax, "Area: post-fit logic elements (analysis revision, W x W unsigned)")
    for key, col in MAIN:
        xs, ys = series(rows, key, "le", fit_only=False)
        line(ax, xs, ys, col, lab(key))
        for r in rows:            # mark the configurations that do not fit
            if r["design"] == key and not r["fit"]:
                ax.plot([r["width"]], [r["le"]], "x", color=col, ms=9, mew=2.5, zorder=4)
    ax.axhline(DEVICE_LES, color=REF, lw=1.2, ls="--")
    ax.text(7, DEVICE_LES * 1.12, "EP4CE22 capacity: 22,320 LEs", fontsize=8.5, color=INK2)
    ax.axhline(NIOS["le"], color=INK, lw=1.2, ls=":")
    ax.text(7, NIOS["le"] * 1.12, "Nios V/m system (software baseline): 5,324 LEs", fontsize=8.5, color=INK)
    width_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [30, 100, 300, 1000, 3000, 10000, 30000])
    ax.set_ylim(15, 100000)
    ax.set_ylabel("logic elements  (x = does not fit)")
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
    ax.text(180, BENCH_MHZ * 0.93, "50 MHz board clock", fontsize=8.5, color=INK2, ha="right", va="top")
    width_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [10, 20, 50, 100, 200, 400])
    ax.set_ylim(7, 450)
    ax.set_ylabel("Fmax (MHz)")
    ax.legend(frameon=False, fontsize=8.5, loc="lower left", ncol=2)
    fig.tight_layout()
    return fig


def fig_latency(rows):
    fig, ax = plt.subplots(figsize=(7.6, 4.6))
    title(ax, "Latency of one product, each design at its own Fmax")
    xs, ys = series(rows, "c_sw", "latency_ns")
    line(ax, xs, ys, INK, "software: compiler '*' (Nios V/m, 70.2 MHz)", lw=2.5)
    for key, col in MAIN:
        xs, ys = series(rows, key, "latency_ns")
        line(ax, xs, ys, col, lab(key))
    width_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [3, 10, 30, 100, 300, 1000, 3000, 10000, 30000, 100000, 300000],
              ["3", "10", "30", "100", "300", "1 µs", "3 µs", "10 µs", "30 µs", "100 µs", "300 µs"])
    ax.set_ylim(2.5, 400000)
    ax.set_ylabel("latency (ns)")
    ax.legend(frameon=False, fontsize=8.5, loc="upper left", ncol=2)
    fig.tight_layout()
    return fig


def fig_throughput(rows):
    fig, ax = plt.subplots(figsize=(7.6, 4.6))
    title(ax, "Throughput, each design at its own Fmax")
    xs, ys = series(rows, "c_sw", "throughput_mops")
    line(ax, xs, ys, INK, "software: compiler '*' (Nios V/m, 70.2 MHz)", lw=2.5)
    for key, col in MAIN:
        xs, ys = series(rows, key, "throughput_mops")
        line(ax, xs, ys, col, lab(key))
    width_axis(ax)
    ax.set_yscale("log")
    plain_log(ax.yaxis, [0.001, 0.01, 0.1, 1, 10, 100], ["0.001", "0.01", "0.1", "1", "10", "100"])
    ax.set_ylim(0.002, 400)
    ax.set_ylabel("million products / s")
    ax.legend(frameon=False, fontsize=8.5, loc="lower left", ncol=2)
    fig.tight_layout()
    return fig


def fig_area_time(rows):
    fig, ax = plt.subplots(figsize=(7.6, 4.6))
    title(ax, "Area-time product (LEs x latency at own Fmax; lower is better)")
    xs, ys = series(rows, "c_sw", "area_time_le_ns")
    line(ax, xs, ys, INK, "software: compiler '*' (Nios V/m system)", lw=2.5)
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


def fig_pareto(rows):
    fig, axes = plt.subplots(1, 2, figsize=(9.6, 4.6), sharey=True)
    colors = dict(MAIN)
    for ax, w in zip(axes, (32, 64)):
        title(ax, f"{w} x {w} bit: area vs latency (own Fmax)")
        pts = [r for r in rows if r["width"] == w and r["kind"] != "sw" and r["latency_ns"]]
        front = [r for r in pts if not any(o["le"] <= r["le"] and o["latency_ns"] <= r["latency_ns"]
                                           and (o["le"], o["latency_ns"]) != (r["le"], r["latency_ns"])
                                           for o in pts)]
        front.sort(key=lambda r: r["le"])
        ax.plot([r["le"] for r in front], [r["latency_ns"] for r in front], "-", color=REF, lw=1.2,
                zorder=1, label="Pareto front")
        for r in pts:
            col = colors.get(r["design"], REF)
            ax.plot([r["le"]], [r["latency_ns"]], "o", ms=8, color=col, mec="white", mew=2, zorder=3)
            short = r["label"].replace(" (comb.)", "").replace(" (carry-save)", "").replace(
                " bits/cycle", "b/c").replace("sequential ", "seq. ")
            dy = {"wal": 9, "dad": -9}.get(r["design"], 4)
            ax.annotate(short, (r["le"], r["latency_ns"]), xytext=(7, dy), textcoords="offset points",
                        va="center",
                        fontsize=7.5, color=INK)
        ax.set_xscale("log")
        ax.set_yscale("log")
        plain_log(ax.xaxis, [100, 300, 1000, 3000, 10000])
        ax.set_xlim(70, 40000)
        ax.set_xlabel("logic elements")
    plain_log(axes[0].yaxis, [5, 10, 30, 100, 300, 1000])
    axes[0].set_ylim(5, 1500)
    axes[0].set_ylabel("latency (ns)")
    axes[0].legend(frameon=False, fontsize=8.5, loc="upper right")
    fig.tight_layout()
    return fig


def fig_measured_delay(rows):
    fig, ax = plt.subplots(figsize=(7.6, 4.4))
    title(ax, "Measured propagation delay on the board (combinational designs)")
    for key, col, ls in (("sa", S3, "-"), ("arr", S4, "-"), ("wal", REF, "--"), ("dad", S5, "-")):
        xs, ys = series(rows, key, "measured_window_ns")
        line(ax, xs, ys, col, lab(key), ls=ls)
    ax.set_xscale("log", base=2)
    ax.set_xticks(WIDTHS[:4])
    ax.set_xticklabels([str(w) for w in WIDTHS[:4]])
    ax.set_xlim(6.5, 80)
    ax.set_xlabel("operand width W (W x W, unsigned)")
    ax.set_yscale("log")
    plain_log(ax.yaxis, [3, 5, 10, 20, 50, 100])
    ax.set_ylim(3, 110)
    ax.set_ylabel("error-free window (ns)")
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
            "measured_delay": fig_measured_delay(rows)}
    for name, fig in figs.items():
        fig.savefig(OUT / f"{name}.svg")
        if png:
            fig.savefig(png / f"{name}.png", dpi=110)
        plt.close(fig)
        print(f"wrote figures/{name}.svg")


if __name__ == "__main__":
    main()
