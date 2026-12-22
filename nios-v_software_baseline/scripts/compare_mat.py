#!/usr/bin/env python3
"""compare_mat.py - software matrix multiplication on Nios V/m vs the two hardware
matrix multipliers (2D systolic array, pipelined fused dot-product engine).

    python nios-v_software_baseline/scripts/compare_mat.py

For every N (3, 5, 7), element width W (8, 16) and signedness:
  * software (measured on the board, results/sw_mat_baseline.csv): cycles of the
    optimised C routine (mm_*, the primary reference) and of the straightforward
    one (mmn_*), mean over the random matrices ("typical") and slowest measured
    ("worst");
  * hardware (matrix_multiplier/*, measured by the on-board bench at the same
    50 MHz clock): latency L (first slice in -> last row of C out) and matrix
    interval II (cycles per matrix in a stream), area = LEs of the analysis
    revision (unsigned, quartus_sweep.csv; the fused engine at P = 3).
Area of the software solution = the whole Nios V/m system (compare.py: NIOS).
Writes results/sw_mat_vs_hw.csv and prints a table.
"""
import csv
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MAT = ROOT.parent / "matrix_multiplier"
sys.path.insert(0, str(Path(__file__).resolve().parent))
from compare import NIOS, read, parse_cfg  # noqa: E402

CLK_MHZ = 50.0
HW = [("systolic array (A)", "2d_systolic_array", "sa_{n}x{n}_w{w}_{s}", lambda c: True),
      ("fused dot-product engine (B)", "pipelined_fused_dot-product_engine", "fd_{n}x{n}_w{w}_{s}",
       lambda c: c.get("P") == "3")]


def hw_point(proj, pattern, match, n, w, sgn):
    board = {r["name"]: r for r in read(MAT / proj / "results" / "board_results.csv")}
    b = board.get(pattern.format(n=n, w=w, s="s" if sgn else "u"))
    sweep = [r for r in read(MAT / proj / "results" / "quartus_sweep.csv")
             if (c := parse_cfg(r["config"])).get("N") == str(n) and c.get("W") == str(w)
             and c.get("SIGNED") == "0" and match(c) and r["status"] == "ok"]
    if not b or not sweep:
        return None
    return dict(lat=int(b["latency_cycles"]), ii=float(b["ii_cycles"]), le=int(sweep[0]["le_total"]),
                fmax=float(sweep[0]["fmax_slow_85c_mhz"]))


def main():
    sw = {r["name"]: r for r in read(ROOT / "results" / "sw_mat_baseline.csv")}
    rows = []
    for n in (3, 5, 7):
        for w in (8, 16):
            for sgn in (0, 1):
                t = f"{'s' if sgn else 'u'}{w}_{n}"
                opt, nav = sw[f"mm_{t}"], sw[f"mmn_{t}"]
                base = dict(n=n, width=w, signed=sgn,
                            sw_opt_typ=float(opt["net_mean_random"]), sw_opt_min=int(opt["net_min"]),
                            sw_opt_max=int(opt["net_max"]),
                            sw_naive_typ=float(nav["net_mean_random"]), sw_naive_max=int(nav["net_max"]),
                            sw_opt_cycles_per_mac=float(opt["cycles_per_mac_random"]))
                for label, proj, pat, match in HW:
                    h = hw_point(proj, pat, match, n, w, sgn)
                    if h is None:          # 7 x 7 x 16 does not fit the systolic array
                        continue
                    c = base["sw_opt_typ"]
                    rows.append(dict(
                        base, hw_design=label, hw_latency_cycles=h["lat"], hw_ii_cycles=h["ii"],
                        hw_le=h["le"], hw_fmax_mhz=h["fmax"],
                        speedup_latency_typ=round(c / h["lat"], 1),
                        speedup_latency_worst=round(base["sw_opt_max"] / h["lat"], 1),
                        throughput_ratio_typ=round(c / h["ii"], 1),
                        sw_matrices_per_s=round(CLK_MHZ * 1e6 / c),
                        hw_matrices_per_s=round(CLK_MHZ * 1e6 / h["ii"]),
                        nios_le_per_hw_le=round(NIOS["system_le"] / h["le"], 2),
                        throughput_per_le_ratio=round((1 / h["ii"] / h["le"]) / (1 / c / NIOS["system_le"])),
                        speedup_vs_naive_typ=round(base["sw_naive_typ"] / h["lat"], 1)))

    with open(ROOT / "results" / "sw_mat_vs_hw.csv", "w", newline="", encoding="utf-8") as f:
        wr = csv.DictWriter(f, fieldnames=list(rows[0]))
        wr.writeheader()
        wr.writerows(rows)

    print(f"Nios V/m system: {NIOS['system_le']} LEs, {NIOS['system_m9k']} M9K\n")
    print("Software, cycles per N x N product at 50 MHz (random matrices; min..max over all 16):")
    for n in (3, 5, 7):
        for w in (8, 16):
            for t in "us":
                o, v = sw[f"mm_{t}{w}_{n}"], sw[f"mmn_{t}{w}_{n}"]
                print(f"  {n}x{n} {w:>2}-bit {t.upper()}  optimised {float(o['net_mean_random']):>9.0f} "
                      f"({o['net_min']}..{o['net_max']}, {o['cycles_per_mac_random']} cyc/MAC)   "
                      f"straightforward {float(v['net_mean_random']):>9.0f}  -> {float(v['net_mean_random']) / float(o['net_mean_random']):.1f}x")
    print("\nHardware vs optimised software, same 50 MHz clock (unsigned rows):")
    print(f"  {'N':>2} {'W':>2} {'design':30} {'LEs':>6} {'L':>4} {'II':>4} {'SW/L':>8} {'SWmax/L':>8} "
          f"{'SW/II':>8} {'tput/LE':>8}")
    for r in rows:
        if r["signed"]:
            continue
        print(f"  {r['n']:>2} {r['width']:>2} {r['hw_design']:30} {r['hw_le']:>6} {r['hw_latency_cycles']:>4} "
              f"{r['hw_ii_cycles']:>4g} {r['speedup_latency_typ']:>8} {r['speedup_latency_worst']:>8} "
              f"{r['throughput_ratio_typ']:>8} {r['throughput_per_le_ratio']:>8}")
    print(f"\ncompare_mat: wrote results/sw_mat_vs_hw.csv ({len(rows)} rows)")


if __name__ == "__main__":
    main()
