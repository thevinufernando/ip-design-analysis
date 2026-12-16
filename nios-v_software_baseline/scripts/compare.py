#!/usr/bin/env python3
"""compare.py - software baseline (Nios V/m) vs the hardware multipliers (Step 9.4).

    python nios-v_software_baseline/scripts/compare.py

For each square width W x W (8..128) and signedness it puts side by side:
  * software: mean/min/max cycles of the C '*' (c_*, libgcc; the primary reference)
    and of the hand-written shift-and-add (sa_*) from results/sw_baseline.csv (measured on the board),
  * hardware: latency / II measured by the on-board bench (board_results.csv of
    each design; 50 MHz) and area from the analysis sweeps (quartus_sweep.csv).
Area of the software solution = the whole Nios V/m system (CPU + bus + JTAG UART
+ 32 KB RAM) from the fitter report.
Writes results/sw_vs_hw.csv and prints a table.
"""
import csv
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
MULT = ROOT.parent / "multiplier"
CLK_MHZ = 50.0
WIDTHS = [8, 16, 32, 64, 128]

# Nios V/m system area (output_files/niosv_baseline.fit.rpt, by entity)
NIOS = dict(system_le=5324, system_regs=2952, system_m9k=38, cpu_le=4167, core_le=2968,
            ram_kbit=256)

# (label, project dir, board name pattern (W, sign), sweep row matcher (W) -> dict)
HW = [
    ("shift-add comb", "shift_and_add_core", "same_{w}x{w}_{s}",
     lambda c, w: c.get("WIDTH") == str(w) and c.get("SIGNED") == "0" and c.get("ARCH") == "0"),
    ("sequential v2 (1 bit/cycle)", "sequential_multiplier", "v2_{w}x{w}_{s}",
     lambda c, w: c.get("VARIANT") == "2" and c.get("WA") == str(w) and c.get("WB") == str(w)
     and c.get("A_SIGNED") == "0"),
    ("sequential radix-256 (8 bits/cycle)", "sequential_multiplier", "r8_{w}x{w}_{s}",
     lambda c, w: c.get("VARIANT") == "3" and c.get("BITS_PER_CYCLE") == "8"
     and c.get("WA") == str(w) and c.get("WB") == str(w)),
    ("array", "array_multiplier", "arr_{w}x{w}_{s}",
     lambda c, w: c.get("WA") == str(w) and c.get("WB") == str(w) and c.get("A_SIGNED") == "0"
     and c.get("FINAL_ADDER") == "0"),
    ("Dadda tree", "tree_multiplier", "dad_{w}x{w}_{s}",
     lambda c, w: c.get("WA") == str(w) and c.get("WB") == str(w) and c.get("A_SIGNED") == "0"
     and c.get("TREE") == "1"),
]


SEQ_BITS = {"sequential v2 (1 bit/cycle)": 1, "sequential radix-256 (8 bits/cycle)": 8}


def read(path):
    with open(path, encoding="utf-8") as f:
        return list(csv.DictReader(f))


def parse_cfg(s):
    return dict(kv.split("=", 1) for kv in s.split(";") if "=" in kv)


def hw_point(proj, pattern, match, w):
    """Latency/II from the board (either signedness, unsigned preferred) and area."""
    board = {r["name"]: r for r in read(MULT / proj / "results" / "board_results.csv")}
    b = board.get(pattern.format(w=w, s="uu")) or board.get(pattern.format(w=w, s="ss"))
    sweep = [r for r in read(MULT / proj / "results" / "quartus_sweep.csv")
             if match(parse_cfg(r["config"]), w)]
    s = sweep[0] if sweep else None
    out = dict(lat=None, ii=None, le=None, fmax=None, fit=None, board=bool(b))
    if b:
        out.update(lat=int(b["latency_cycles"]), ii=float(b["ii_cycles"]))
    if s:
        out.update(le=int(s["le_total"] or s["map_le_estimate"]), fit=s["status"],
                   fmax=float(s["fmax_slow_85c_mhz"]) if s["fmax_slow_85c_mhz"] else None)
    return out


def main():
    sw = {r["name"]: r for r in read(ROOT / "results" / "sw_baseline.csv")}
    rows = []
    for w in WIDTHS:
        for sgn in (0, 1):
            t = "s" if sgn else "u"
            sa = sw.get(f"sa_{t}{w}")
            cc = sw.get(f"c_{t}{w}")
            base = dict(width=w, signed=sgn,
                        sw_sa_mean=sa and float(sa["net_mean"]), sw_sa_min=sa and int(sa["net_min"]),
                        sw_sa_max=sa and int(sa["net_max"]),
                        sw_c_mean=cc and float(cc["net_mean"]), sw_c_min=cc and int(cc["net_min"]),
                        sw_c_max=cc and int(cc["net_max"]))
            for label, proj, pat, match in HW:
                h = hw_point(proj, pat, match, w)
                h["src"] = "board" if h["lat"] is not None else None
                k = SEQ_BITS.get(label)
                if h["lat"] is None and k:          # sequential: L = II = ceil(W/k) + 1
                    h["lat"] = h["ii"] = -(-w // k) + 1   # (matched by every board run)
                    h["src"] = "formula"
                if h["lat"] is None and h["le"] is None:
                    continue
                r = dict(base, hw_design=label, hw_latency_cycles=h["lat"], hw_latency_source=h["src"],
                         hw_ii_cycles=h["ii"],
                         hw_le=h["le"], hw_fit=h["fit"], hw_fmax_mhz=h["fmax"], hw_on_board=int(h["board"]))
                c, sa_m = base["sw_c_mean"], base["sw_sa_mean"]
                lat, ii, le = h["lat"], h["ii"], h["le"]
                # primary reference: the compiler's '*' (what a programmer writes)
                r["speedup_vs_c"] = round(c / lat, 1) if c and lat else None
                r["throughput_ratio_vs_c"] = round(c / ii, 1) if c and ii else None
                r["nios_le_per_hw_le"] = round(NIOS["system_le"] / le, 1) if le else None
                r["hw_mops"] = round(CLK_MHZ / ii, 3) if ii else None
                r["sw_c_mops"] = round(CLK_MHZ / c, 4) if c else None
                r["throughput_per_le_ratio_vs_c"] = (
                    round((CLK_MHZ / ii / le) / (CLK_MHZ / c / NIOS["system_le"]))
                    if c and ii and le and h["fit"] == "ok" else None)
                r["speedup_vs_sa"] = round(sa_m / lat, 1) if sa_m and lat else None
                rows.append(r)

    with open(ROOT / "results" / "sw_vs_hw.csv", "w", newline="", encoding="utf-8") as f:
        wr = csv.DictWriter(f, fieldnames=list(rows[0]))
        wr.writeheader()
        wr.writerows(rows)

    print(f"Nios V/m system: {NIOS['system_le']} LEs ({NIOS['cpu_le']} CPU incl. debug+timer, "
          f"{NIOS['core_le']} core), {NIOS['system_m9k']} M9K ({NIOS['ram_kbit']} Kbit program RAM)\n")
    print("Software (unsigned / signed), net cycles per product at 50 MHz:")
    for w in WIDTHS:
        for sgn in (0, 1):
            t = "s" if sgn else "u"
            sa, cc = sw.get(f"sa_{t}{w}"), sw.get(f"c_{t}{w}")
            line = f"  {w:>3}x{w:<3} {'S' if sgn else 'U'}  shift-add {sa['net_mean']:>8} (min {sa['net_min']}, max {sa['net_max']})"
            if cc:
                line += f"   C '*' {cc['net_mean']:>7} (min {cc['net_min']}, max {cc['net_max']})"
            print(line)
    print("\nHardware vs compiler '*' (unsigned rows):")
    print(f"  {'W':>3} {'design':38} {'LEs':>6} {'L':>4} {'src':>7} {'C/L':>7} {'C/II':>7} {'tput/LE':>8}")
    for r in rows:
        if r["signed"]:
            continue
        print(f"  {r['width']:>3} {r['hw_design']:38} {str(r['hw_le']):>6} {str(r['hw_latency_cycles']):>4} "
              f"{str(r['hw_latency_source']):>7} {str(r['speedup_vs_c']):>7} "
              f"{str(r['throughput_ratio_vs_c']):>7} {str(r['throughput_per_le_ratio_vs_c']):>8}")
    print(f"\ncompare: wrote results/sw_vs_hw.csv ({len(rows)} rows)")


if __name__ == "__main__":
    main()
