#!/usr/bin/env python3
"""run_sw.py - run a benchmark program on the DE0-Nano and check it.

    python nios-v_software_baseline/scripts/run_sw.py [--bench mul|div|mat] [--no-program]
                                                      [--seconds N] [--log FILE]

  --bench mul (default): multiplication, files results/sw_raw.csv, sw_baseline.csv, sw_run.log
  --bench div          : division,       files results/sw_div_raw.csv, sw_div_baseline.csv,
                         sw_div_run.log; every {r, q} checked with the RISC-V rules
  --bench mat          : matrix multiplication, files results/sw_mat_raw.csv (one row per
                         matrix product, without the matrices), sw_mat_baseline.csv,
                         sw_mat_run.log (with the matrices); every element of C checked

  1. program output_files/niosv_baseline.sof (quartus_pgm, common/scripts/program_fpga.py)
  2. download + start sw/build/app.elf (niosv-download -g), then read the JTAG UART
     with juart-terminal for --seconds
  3. read lines until 'DONE', check EVERY result against Python's exact integers
     (no DONE line - e.g. a USB-Blaster stall - -> programmed and run once more)
  4. write results/sw_raw.csv      (one row per measured call)
         results/sw_baseline.csv (one row per routine: cycles min/mean/max, errors)
         results/sw_run.log      (the raw JTAG UART text)

Cycles: raw = counter difference around the call (interrupts off);
        net = raw - calibration (median of the empty-routine measurements),
        i.e. the cost of calling the routine with operands in memory and
        getting the product back in memory.
"""
import argparse
import csv
import statistics
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
REPO = ROOT.parent
sys.path.insert(0, str(REPO / "common" / "scripts"))
import program_fpga  # noqa: E402
import build_sw      # noqa: E402  (tool paths / environment)

# per benchmark: file prefix, corner vectors per routine, default capture time (s)
BENCH = {"mul": dict(prefix="sw", ncorner=8, seconds=40),
         "div": dict(prefix="sw_div", ncorner=16, seconds=90),
         "mat": dict(prefix="sw_mat", ncorner=6, seconds=300)}
JUART = Path(r"D:\Quartus_Prime_Lite\quartus\bin64\juart-terminal.exe")
CLK_HZ = 50_000_000


def to_signed(x, bits):
    return x - (1 << bits) if x >> (bits - 1) else x


def capture(elf, seconds, out):
    """Download + start the program, then read the JTAG UART for 'seconds'.

    juart-terminal quirks (Windows): it needs a console (with a pipe/pty stdin it
    fails 'restoring console attributes') and it only writes its output at exit
    when stdout is not a console - so it runs through PowerShell for a fixed
    time (-o) and the captured file is read at the end.
    Nothing is lost by starting the program first: when the JTAG UART FIFO is
    full the (polled) driver simply waits until the terminal drains it.
    The '-r' reset of niosv-download is not used: it needs the debug reset
    wired to the CPU reset ('Invalid reset option'); loading the ELF and
    resuming at its entry point restarts the program anyway.
    """
    env = build_sw.tool_env()
    # forward slashes: niosv-download hands the path to GDB, which treats '\'
    # as an escape ('D:Projectsip_design...: No such file' -> CPU never started)
    build_sw.run([build_sw.NIOSV_BIN / "niosv-download.exe", "-g", Path(elf).as_posix()], env)
    t0 = time.time()
    # Launched through PowerShell ('& juart-terminal > file'): PowerShell gives it
    # a console and collects its stdout; spawned directly from Python (pipe,
    # file, hidden console) it attached but nothing reached the file.
    # juart-terminal quirks (Windows), found by trial:
    #  * stdin must be INHERITED - with stdin=DEVNULL it attaches to the JTAG
    #    UART but never reads any data;
    #  * 'restoring console attributes failed' (no console) is harmless;
    #  * it writes its output in blocks / at exit when stdout is a pipe, so it
    #    runs for a fixed time (-o) and the pipe is read at the end.
    #  * stderr as a pipe too (exactly the combination that was verified).
    r = subprocess.run([str(JUART), "-o", str(seconds)],
                       stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=seconds + 60)
    out.write_bytes(r.stdout)
    lines = read_log(out)
    print(f"run_sw: captured {len(lines)} lines in {time.time() - t0:.1f} s -> {out.relative_to(ROOT)}")
    return lines


def read_log(path):
    raw = Path(path).read_bytes()
    enc = "utf-16" if raw[:2] in (b"\xff\xfe", b"\xfe\xff") else "utf-8-sig"
    text = raw.decode(enc, errors="replace")      # PowerShell '>' writes UTF-16
    return [l.strip() for l in text.splitlines() if l.strip()]


def expected(name, w, s, av, bv, rbits):
    """Exact result: product (mul) or {r, q} (div, RISC-V / C rules)."""
    x, y = (to_signed(av, w), to_signed(bv, w)) if s else (av, bv)
    if DIVIDE:
        if y == 0:
            q, r = -1, x
        else:
            q = abs(x) // abs(y)                  # truncate toward zero
            if (x < 0) != (y < 0):
                q = -q
            r = x - q * y                         # sign of the dividend
        return ((r & ((1 << w) - 1)) << w) | (q & ((1 << w) - 1))
    return (x * y) % (1 << rbits)


DIVIDE = False                                    # set by main() for --bench div
NCORNER = 8


def analyse(lines):
    cal = [int(l.split(",")[1]) for l in lines if l.startswith("CAL,")]
    if not cal:
        sys.exit("run_sw: no calibration lines - program did not run?")
    cal0 = statistics.median_low(cal)          # an actual (integer) sample
    rows, errors = [], 0
    for l in lines:
        if not l.startswith("R,"):
            continue
        _, name, w, s, idx, a, b, p, cyc = l.split(",")
        w, s, idx, cyc = int(w), int(s), int(idx), int(cyc)
        pw = len(p) * 4
        av, bv, pv = int(a, 16), int(b, 16), int(p, 16)
        exp = expected(name, w, s, av, bv, pw)
        ok = exp == pv
        errors += not ok
        impl = ("shift_sub" if name.startswith("sd_") else "compiler") if DIVIDE else \
               ("shift_add" if name.startswith("sa_") else "compiler")
        rows.append(dict(name=name, impl=impl,
                         width=w, signed=s, idx=idx, kind="corner" if idx < NCORNER else "random",
                         a=a, b=b, p=p, expected=f"{exp:0{pw // 4}x}", ok=int(ok),
                         raw_cycles=cyc, net_cycles=cyc - cal0))
    n_done = next((int(l.split(",")[1]) for l in lines if l.startswith("DONE,")), None)
    return cal, cal0, rows, errors, n_done


def summarise(rows, cal0):
    out = []
    for name in dict.fromkeys(r["name"] for r in rows):
        rs = [r for r in rows if r["name"] == name]
        net = [r["net_cycles"] for r in rs]
        rnd = [r["net_cycles"] for r in rs if r["kind"] == "random"]
        mean = statistics.mean(net)
        out.append(dict(
            name=name, impl=rs[0]["impl"], width=rs[0]["width"], signed=rs[0]["signed"],
            **{("result_bits" if DIVIDE else "product_bits"): len(rs[0]["p"]) * 4}, vectors=len(rs),
            errors=sum(1 - r["ok"] for r in rs), cal_cycles=cal0,
            net_min=min(net), net_mean=round(mean, 1), net_max=max(net),
            net_mean_random=round(statistics.mean(rnd), 1),
            time_us_mean=round(mean / CLK_HZ * 1e6, 3),
            mops_per_s=round(CLK_HZ / mean / 1e6, 4)))
    return out


# ------------------------------------------------------------------ matrices
def analyse_mat(lines):
    """R,<name>,<N>,<W>,<S>,<idx>,<A>,<B>,<C>,<cycles>; CAL,<opt>,<naive>."""
    cal = [tuple(int(x) for x in l.split(",")[1:3]) for l in lines if l.startswith("CAL,")]
    if not cal:
        sys.exit("run_sw: no calibration lines - program did not run?")
    cal_opt = statistics.median_low([c[0] for c in cal])
    cal_naive = statistics.median_low([c[1] for c in cal])
    rows, errors = [], 0
    for l in lines:
        if not l.startswith("R,"):
            continue
        _, name, n, w, s, idx, a, b, c, cyc = l.split(",")
        n, w, s, idx, cyc = int(n), int(w), int(s), int(idx), int(cyc)
        dw = w // 4
        A = [int(a[x * dw:(x + 1) * dw], 16) for x in range(n * n)]
        B = [int(b[x * dw:(x + 1) * dw], 16) for x in range(n * n)]
        C = [int(c[x * 9:(x + 1) * 9], 16) for x in range(n * n)]
        val = (lambda v: to_signed(v, w)) if s else (lambda v: v)
        bad = 0
        for i in range(n):
            for j in range(n):
                exp = sum(val(A[i * n + k]) * val(B[k * n + j]) for k in range(n)) & ((1 << 36) - 1)
                bad += exp != C[i * n + j]
        errors += bad > 0
        naive = name.startswith("mmn_")
        net = cyc - (cal_naive if naive else cal_opt)
        rows.append(dict(name=name, impl="straightforward" if naive else "optimised",
                         n=n, width=w, signed=s, idx=idx,
                         kind="corner" if idx < NCORNER else "random",
                         ok=int(bad == 0), wrong_elements=bad, raw_cycles=cyc, net_cycles=net,
                         cycles_per_mac=round(net / n ** 3, 1)))
    n_done = next((int(l.split(",")[1]) for l in lines if l.startswith("DONE,")), None)
    return (cal_opt, cal_naive), rows, errors, n_done


def summarise_mat(rows, cals):
    out = []
    for name in dict.fromkeys(r["name"] for r in rows):
        rs = [r for r in rows if r["name"] == name]
        n = rs[0]["n"]
        net = [r["net_cycles"] for r in rs]
        rnd = [r["net_cycles"] for r in rs if r["kind"] == "random"]
        mrnd = statistics.mean(rnd)
        out.append(dict(
            name=name, impl=rs[0]["impl"], n=n, width=rs[0]["width"], signed=rs[0]["signed"],
            matrices=len(rs), errors=sum(1 - r["ok"] for r in rs),
            cal_cycles=cals[1] if rs[0]["impl"] == "straightforward" else cals[0],
            net_min=min(net), net_mean_random=round(mrnd, 1), net_max=max(net),
            cycles_per_mac_random=round(mrnd / n ** 3, 1),
            time_us_random=round(mrnd / CLK_HZ * 1e6, 2),
            matrices_per_s_random=round(CLK_HZ / mrnd, 1)))
    return out


def write_csv(path, rows):
    with open(path, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=list(rows[0]))
        w.writeheader()
        w.writerows(rows)


def main():
    ap = argparse.ArgumentParser(description=__doc__,
                                 formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--no-program", action="store_true")
    ap.add_argument("--bench", choices=sorted(BENCH), default="mul")
    ap.add_argument("--seconds", type=int, help="JTAG UART capture time (default 40 mul / 90 div / 300 mat)")
    ap.add_argument("--log", type=Path, help="analyse an existing capture instead of running")
    args = ap.parse_args()
    global DIVIDE, NCORNER
    cfg = BENCH[args.bench]
    DIVIDE, NCORNER = args.bench == "div", cfg["ncorner"]
    seconds = args.seconds or cfg["seconds"]
    pre = cfg["prefix"]

    res = ROOT / "results"
    res.mkdir(exist_ok=True)
    if args.log:
        lines = read_log(args.log)
    else:
        elf = build_sw.elf_path(args.bench)
        if elf is None:
            sys.exit(f"run_sw: no ELF - run scripts/build_sw.py --bench {args.bench} first")
        for attempt in (1, 2):
            # The USB-Blaster link stalls now and then (CLAUDE.md): a capture
            # without the DONE line is programmed and run once more.
            if not args.no_program or attempt == 2:
                program_fpga.program(ROOT / "output_files" / "niosv_baseline.sof")
                print("run_sw: FPGA programmed")
            lines = capture(elf, seconds, res / f"{pre}_run.log")
            if any(l.startswith("DONE,") for l in lines):
                break
            print(f"run_sw: attempt {attempt}: no DONE line ({len(lines)} lines captured)")
    if not any(l.startswith("DONE,") for l in lines):
        sys.exit("run_sw: no DONE line - increase --seconds (or the program did not run)")

    if args.bench == "mat":
        cals, rows, errors, n_done = analyse_mat(lines)
        if not rows:
            sys.exit("run_sw: no result lines")
        summ = summarise_mat(rows, cals)
        write_csv(res / f"{pre}_raw.csv", rows)
        write_csv(res / f"{pre}_baseline.csv", summ)
        print(f"calibration: optimised {cals[0]}, straightforward {cals[1]} cycles")
        print(f"{'routine':10} {'N':>2} {'W':>3} {'s':>2} {'mats':>5} {'err':>4} {'min':>8} "
              f"{'mean(rnd)':>10} {'max':>8} {'cyc/MAC':>8}")
        for r in summ:
            print(f"{r['name']:10} {r['n']:>2} {r['width']:>3} {r['signed']:>2} {r['matrices']:>5} "
                  f"{r['errors']:>4} {r['net_min']:>8} {r['net_mean_random']:>10} {r['net_max']:>8} "
                  f"{r['cycles_per_mac_random']:>8}")
        print(f"run_sw: {len(rows)} matrix products checked, {errors} wrong"
              f"{'' if n_done == len(rows) else f' (DONE reported {n_done})'}")
        return 1 if errors or n_done != len(rows) else 0

    cal, cal0, rows, errors, n_done = analyse(lines)
    if not rows:
        sys.exit("run_sw: no result lines")
    summ = summarise(rows, cal0)
    write_csv(res / f"{pre}_raw.csv", rows)
    write_csv(res / f"{pre}_baseline.csv", summ)

    print(f"calibration: median {cal0} cycles (min {min(cal)}, max {max(cal)}, n={len(cal)})")
    print(f"{'routine':9} {'W':>4} {'s':>2} {'vec':>4} {'err':>4} {'min':>7} {'mean':>9} {'max':>7}  us/op")
    for r in summ:
        print(f"{r['name']:9} {r['width']:>4} {r['signed']:>2} {r['vectors']:>4} {r['errors']:>4} "
              f"{r['net_min']:>7} {r['net_mean']:>9} {r['net_max']:>7}  {r['time_us_mean']}")
    print(f"run_sw: {len(rows)} {'results' if DIVIDE else 'products'} checked, {errors} errors"
          f"{'' if n_done == len(rows) else f' (DONE reported {n_done})'}")
    return 1 if errors or n_done != len(rows) else 0


if __name__ == "__main__":
    sys.exit(main())
