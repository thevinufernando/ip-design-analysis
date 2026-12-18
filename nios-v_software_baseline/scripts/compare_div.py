#!/usr/bin/env python3
"""compare_div.py - software division on Nios V/m vs the hardware dividers.

    python nios-v_software_baseline/scripts/compare_div.py

For each W / W width (8..128) and signedness it puts side by side:
  * software (measured on the board, results/sw_div_baseline.csv): cycles of the
    C '/' and '%' (c_*, libgcc / Knuth D at 128 bit; the primary reference) and
    of the hand-written restoring shift-and-subtract (sd_*):
      mean over the random operands (random bit lengths, as on the hardware
      bench) and the worst case seen (max over corners + random);
  * hardware (divider/*): latency L and initiation interval II in cycles at the
    same 50 MHz clock - measured by the on-board bench where that configuration
    was built, otherwise from the design's cycle formula (verified by every board
    run) - and area (LEs) from the analysis sweeps (unsigned W / W).
Area of the software solution = the whole Nios V/m system (CPU + bus + JTAG UART
+ 32 KB RAM), as for the multiplier comparison (compare.py: NIOS).
The libgcc routines' time depends on the quotient's length, the hardware
dividers' does not (except the multiplicative ones: L - 1 or L).
Writes results/sw_div_vs_hw.csv and prints a table.
"""
import csv
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
DIV = ROOT.parent / "divider"
sys.path.insert(0, str(Path(__file__).resolve().parent))
from compare import NIOS, read, parse_cfg  # noqa: E402  (same Nios V/m system)

CLK_MHZ = 50.0
WIDTHS = [8, 16, 32, 64, 128]


def ceil_div(a, b):
    return -(-a // b)


def mdiv_latency(w, algo, arch):
    """Worst-case latency of the multiplicative dividers (report Section 2)."""
    bits, it = 9, 0
    while bits < w + 1:
        bits, it = 2 * bits - 1, it + 1
    mw = (max(w + 6, w + 1, w) + 3) // 4 * 4
    m = 2 * it + 2 if algo == 0 else it + 2
    c = 3 if arch == 0 else mw // 4 + 3
    return 7 + m * c + 1


# (label, project, board name pattern, sweep matcher(cfg, w), formula (w) -> (L, II) or None)
HW = [
    ("combinational (trimmed)", "shift_and_substract_core", "div_{w}x{w}_{s}",
     lambda c, w: c.get("ARCH") == "1", None),
    ("sequential restoring", "sequential_divider", "v1_{w}x{w}_{s}",
     lambda c, w: c.get("VARIANT") == "1", lambda w: (w + 1, w + 1)),
    ("sequential radix-4 (2 bits/cycle)", "sequential_divider", "r2_{w}x{w}_{s}",
     lambda c, w: c.get("VARIANT") == "3" and c.get("BITS_PER_CYCLE") == "2",
     lambda w: (ceil_div(w, 2) + 2, ceil_div(w, 2) + 2)),
    ("pipelined array (1 row/stage)", "array_divider", "pipe_{w}x{w}_{s}_k1",
     lambda c, w: c.get("ROWS_PER_STAGE") == "1", lambda w: (w + 2, 1)),
    ("Newton-Raphson, Dadda tree", "multiplicative_divider", "nr_tree_{w}x{w}_{s}",
     lambda c, w: c.get("ALGO") == "0" and c.get("MULT_ARCH") == "0",
     lambda w: (mdiv_latency(w, 0, 0),) * 2),
    ("Goldschmidt, sequential multipliers", "multiplicative_divider", "gs_seq_{w}x{w}_{s}",
     lambda c, w: c.get("ALGO") == "1" and c.get("MULT_ARCH") == "1",
     lambda w: (mdiv_latency(w, 1, 1),) * 2),
]


def hw_point(proj, pattern, match, formula, w):
    """Latency/II (board where built, either signedness, else formula) and area."""
    board = {r["name"]: r for r in read(DIV / proj / "results" / "board_results.csv")}
    b = board.get(pattern.format(w=w, s="uu")) or board.get(pattern.format(w=w, s="ss"))
    sweep = [r for r in read(DIV / proj / "results" / "quartus_sweep.csv")
             if (c := parse_cfg(r["config"])).get("WN") == str(w) and c.get("WD") == str(w)
             and c.get("SIGNED") == "0" and match(c, w) and r["status"] == "ok"]
    s = sweep[0] if sweep else None
    if s is None:                        # not compiled at this width (does not fit / too slow)
        return None
    out = dict(le=int(s["le_total"]), fmax=float(s["fmax_slow_85c_mhz"]), lat=None, ii=None, src=None)
    if b:
        # variable-latency designs: the bench's latency is the worst single op,
        # II the burst average; the worst case is the formula's L
        out.update(lat=int(b["latency_cycles"]), ii=float(b["ii_cycles"]), src="board")
    elif formula:
        out["lat"], out["ii"] = formula(w)
        out["src"] = "formula"
    if out["lat"] is None:
        return None
    out["meets_50mhz"] = int(out["fmax"] >= CLK_MHZ or proj == "shift_and_substract_core")
    return out


def main():
    sw = {r["name"]: r for r in read(ROOT / "results" / "sw_div_baseline.csv")}
    rows = []
    for w in WIDTHS:
        for sgn in (0, 1):
            t = "s" if sgn else "u"
            sd, cc = sw[f"sd_{t}{w}"], sw[f"c_{t}{w}"]
            base = dict(width=w, signed=sgn,
                        sw_c_mean=float(cc["net_mean_random"]), sw_c_min=int(cc["net_min"]),
                        sw_c_max=int(cc["net_max"]),
                        sw_sd_mean=float(sd["net_mean_random"]), sw_sd_min=int(sd["net_min"]),
                        sw_sd_max=int(sd["net_max"]))
            for label, proj, pat, match, formula in HW:
                h = hw_point(proj, pat, match, formula, w)
                if h is None:
                    continue
                c, lat, ii, le = base["sw_c_mean"], h["lat"], h["ii"], h["le"]
                rows.append(dict(
                    base, hw_design=label, hw_latency_cycles=lat, hw_latency_source=h["src"],
                    hw_ii_cycles=round(ii, 2), hw_le=le, hw_fmax_mhz=h["fmax"],
                    hw_meets_50mhz=h["meets_50mhz"],
                    speedup_vs_c=round(c / lat, 1),                     # typical division
                    speedup_vs_c_worst=round(base["sw_c_max"] / lat, 1),
                    throughput_ratio_vs_c=round(c / ii, 1),
                    hw_mdivs=round(CLK_MHZ / ii, 3), sw_c_mdivs=round(CLK_MHZ / c, 4),
                    nios_le_per_hw_le=round(NIOS["system_le"] / le, 1),
                    throughput_per_le_ratio_vs_c=round((CLK_MHZ / ii / le) / (CLK_MHZ / c / NIOS["system_le"])),
                    speedup_vs_sd=round(base["sw_sd_mean"] / lat, 1)))

    with open(ROOT / "results" / "sw_div_vs_hw.csv", "w", newline="", encoding="utf-8") as f:
        wr = csv.DictWriter(f, fieldnames=list(rows[0]))
        wr.writeheader()
        wr.writerows(rows)

    print(f"Nios V/m system: {NIOS['system_le']} LEs, {NIOS['system_m9k']} M9K "
          f"({NIOS['ram_kbit']} Kbit program RAM)\n")
    print("Software, net cycles per division (q and r) at 50 MHz - mean over random operands, min..max:")
    for w in WIDTHS:
        for t in "us":
            sd, cc = sw[f"sd_{t}{w}"], sw[f"c_{t}{w}"]
            print(f"  {w:>3}/{w:<3} {t.upper()}  shift-sub {float(sd['net_mean_random']):>8.0f} "
                  f"({sd['net_min']}..{sd['net_max']})   C '/' '%' {float(cc['net_mean_random']):>7.0f} "
                  f"({cc['net_min']}..{cc['net_max']})")
    print("\nHardware vs C '/' '%' (unsigned rows; C/L = typical speed-up, Cmax/L = worst case):")
    print(f"  {'W':>3} {'design':37} {'LEs':>6} {'L':>4} {'II':>6} {'src':>7} {'C/L':>6} "
          f"{'Cmax/L':>7} {'C/II':>7} {'tput/LE':>8}")
    for r in rows:
        if r["signed"]:
            continue
        flag = "" if r["hw_meets_50mhz"] else "  (Fmax < 50 MHz)"
        print(f"  {r['width']:>3} {r['hw_design']:37} {r['hw_le']:>6} {r['hw_latency_cycles']:>4} "
              f"{r['hw_ii_cycles']:>6} {r['hw_latency_source']:>7} {r['speedup_vs_c']:>6} "
              f"{r['speedup_vs_c_worst']:>7} {r['throughput_ratio_vs_c']:>7} "
              f"{r['throughput_per_le_ratio_vs_c']:>8}{flag}")
    print(f"\ncompare_div: wrote results/sw_div_vs_hw.csv ({len(rows)} rows)")


if __name__ == "__main__":
    main()
