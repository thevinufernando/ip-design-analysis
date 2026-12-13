#!/usr/bin/env python3
"""
delay_sweep.py - measure the real propagation delay of combinational cores on
the FPGA with the delay probe (PROBE=1 builds, see comb_delay_probe.sv).

For every PROBE configuration of scripts/board.json:
  1. program output_files/board/<name>.sof, check bench + probe, PLL locked
  2. load random operand vectors into the bench's vector RAM
  3. COARSE sweep: capture window 0..160 ns in --coarse steps; for each window
     run a burst and read the probe's on-chip counters
       ERR_CNT  vectors whose capture differed from the settled value
       REF_ERR  vectors whose logic-free reference bit was not yet captured
  4. FINE sweep (1 tap = 156.25 ps) around both thresholds, repeated with
     --sets different random vector sets
  5. functional check at a long window: every result read back and compared
     with the Python golden model (the probe build must still multiply right)
  6. thresholds:
       window(core) = smallest window with 0 errors at and above it
       window(ref)  = same for the reference path (tCO + tSU + clock skew)
       logic delay  = window(core) - window(ref)
       window(50%)  = smallest window from which <= 50 % of the vectors fail
                      (median transition settled); window(90%): <= 10 % fail
  7. results/delay/<name>.json (full curves) + results/delay_results.csv,
     together with the Timing Analyzer's predicted windows for the same
     placement (results/board_builds.csv)

Examples (repository root, board connected):
  python common/host/delay_sweep.py multiplier/shift_and_add_core
  python common/host/delay_sweep.py multiplier/shift_and_add_core --only probe_16x16_uu --sets 8
"""
from __future__ import annotations

import argparse
import csv
import datetime as _dt
import json
import random
import sys
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "scripts"))
sys.path.insert(0, str(HERE))
import bench_regs as R  # noqa: E402
from bench import DutInfo, corners, from_words, golden, words  # noqa: E402
from fpga_link import FpgaLink, FpgaLinkError  # noqa: E402
from program_fpga import program  # noqa: E402

# probe registers (comb_delay_probe.sv)
P_ID, P_STATUS, P_POS, P_CMD, P_CLEAR = 0x3000, 0x3001, 0x3002, 0x3003, 0x3004
P_VEC, P_ERR, P_REF, P_TAPS, P_STEP_FS, P_MASK = 0x3005, 0x3006, 0x3007, 0x3008, 0x3009, 0x3010
PROBE_MAGIC = 0x9A5E0001


class Probe:
    def __init__(self, link: FpgaLink, dut: DutInfo):
        self.link, self.dut = link, dut
        if link.read(P_ID) != PROBE_MAGIC:
            raise RuntimeError("delay probe not found (not a PROBE build?)")
        self.taps = link.read(P_TAPS)
        self.step_ns = link.read(P_STEP_FS) / 1e6
        st = link.read(P_STATUS)
        if not st & 1:
            raise RuntimeError("PLL not locked")
        self.n = 0

    def ns(self, pos: int) -> float:
        return pos * self.step_ns

    def set_phase(self, target: int) -> None:
        pos = self.link.read(P_POS)
        delta = (target - pos) % self.taps
        if delta:
            up = delta <= self.taps // 2
            steps = delta if up else self.taps - delta
            self.link.write(P_CMD, (int(up) << 16) | steps)
            for _ in range(200):
                st = self.link.read(P_STATUS)
                if not st & 2:
                    break
            if st & 4:
                raise RuntimeError("PLL phase-shift error (phasedone never returned)")
            pos = self.link.read(P_POS)
            if pos != target:
                raise RuntimeError(f"phase position {pos} != {target}")

    def load(self, pairs: list[tuple[int, int]]) -> None:
        d = self.dut
        data: list[int] = []
        for a, b in pairs:
            data += words(a & ((1 << d.wa) - 1), 4) + words(b & ((1 << d.wb) - 1), 4)
        self.link.write(R.OPRAM_BASE, *data)
        self.link.write(R.A_BURST_N, len(pairs))
        self.n = len(pairs)

    def run(self) -> tuple[int, int, int]:
        """One burst at the current phase -> (vectors, core errors, reference errors)."""
        self.link.write(P_CLEAR, 1)
        self.link.write(R.A_CTRL, R.CTRL_BURST)
        for _ in range(200):
            if not self.link.read(R.A_STATUS) & R.ST_BUSY:
                break
        vec, err, ref = self.link.read_burst(P_VEC, 3)
        if vec != self.n:
            raise RuntimeError(f"probe measured {vec} of {self.n} vectors")
        return vec, err, ref

    def err_mask(self) -> int:
        return from_words(self.link.read_burst(P_MASK, (self.dut.wp + 31) // 32))

    def results(self) -> list[int]:
        rw = self.dut.res_words
        raw = self.link.read_burst(R.RESRAM_BASE, 8 * self.n) if rw > 3 else \
            [w for i in range(self.n) for w in self.link.read_burst(R.RESRAM_BASE + 8 * i, rw)]
        step = 8 if rw > 3 else rw
        return [from_words(raw[i * step:i * step + rw]) for i in range(self.n)]


def threshold(points: dict[int, tuple[int, int]], idx: int, top: int) -> int | None:
    """Smallest position from which every measured position up to `top` has
    zero errors (idx 0 = core, 1 = reference)."""
    best = None
    for pos in sorted(points, reverse=True):
        if pos > top:
            continue
        if points[pos][idx] == 0:
            best = pos
        else:
            break
    return best


def settle_point(points: dict[int, tuple[int, int]], n: dict[int, int], frac: float) -> int | None:
    """Smallest position from which at most `frac` of the vectors fail at every
    larger measured position (frac = 0.5 -> half of the transitions settled)."""
    best = None
    for pos in sorted(points, reverse=True):
        if points[pos][0] <= frac * n[pos]:
            best = pos
        else:
            break
    return best


def sweep_config(pdir: Path, cfg: dict, args) -> dict:
    name = cfg["name"]
    sof = pdir / "output_files" / "board" / f"{name}.sof"
    t0 = time.time()
    if not args.no_program:
        program(sof)
    rng = random.Random(args.seed)
    with FpgaLink() as link:
        if link.read(R.A_ID) != R.BENCH_MAGIC:
            raise RuntimeError("bench_core magic mismatch")
        dut = DutInfo(link)
        if not dut.variant & 1:
            raise RuntimeError("not a PROBE build (DUT_INFO variant bit 0 clear)")
        dut.res_words = (dut.wp + 1 + 31) // 32  # result = {ref_ok, product}
        print(f"  DUT: {dut}")
        pr = Probe(link, dut)
        depth = 1 << dut.vec_aw
        top = pr.taps - args.coarse            # last coarse position (~157.5 ns)

        def vector_set(k: int) -> list[tuple[int, int]]:
            pairs = [(a, b) for a in corners(dut.wa) for b in corners(dut.wb)] if k == 0 else []
            pairs += [(rng.getrandbits(dut.wa), rng.getrandbits(dut.wb)) for _ in range(depth - len(pairs))]
            return pairs

        # ---------------------------------------------------- coarse sweep
        sets = [vector_set(k) for k in range(args.sets)]
        pr.load(sets[0])
        coarse: dict[int, tuple[int, int]] = {}
        for pos in range(0, pr.taps, args.coarse):
            pr.set_phase(pos)
            _, err, ref = pr.run()
            coarse[pos] = (err, ref)
        c_core = threshold(coarse, 0, top)
        c_ref = threshold(coarse, 1, top)
        if c_core is None or c_ref is None:
            raise RuntimeError("no error-free window found up to 160 ns")
        print(f"  coarse: core passes from {pr.ns(c_core):.2f} ns, reference from {pr.ns(c_ref):.2f} ns")

        # ---------------------------------------------------- fine sweeps
        lo_c, hi_c = max(0, c_core - 2 * args.coarse), min(top, c_core + args.coarse)
        lo_r, hi_r = max(0, c_ref - 2 * args.coarse), min(top, c_ref + args.coarse)
        fine_pos = sorted(set(range(lo_c, hi_c + 1)) | set(range(lo_r, hi_r + 1)))
        fine: dict[int, list[int]] = {p: [0, 0] for p in fine_pos}
        nvec: dict[int, int] = {p: 0 for p in fine_pos}
        for k, pairs in enumerate(sets):
            pr.load(pairs)
            for pos in fine_pos:
                pr.set_phase(pos)
                vec, err, ref = pr.run()
                fine[pos][0] += err
                fine[pos][1] += ref
                nvec[pos] += vec
        # merge: fine points override coarse ones in their range
        merged = {p: (e, r) for p, (e, r) in coarse.items()}
        nall = {p: depth for p in coarse}
        for p, (e, r) in fine.items():
            merged[p] = (e, r)
            nall[p] = nvec[p]
        f_core = threshold(merged, 0, top)
        f_ref = threshold(merged, 1, top)
        f_50 = settle_point(merged, nall, 0.5)    # median transition settled
        f_90 = settle_point(merged, nall, 0.1)    # 90 % of transitions settled

        # which product bits are late: OR of failing bits over all vector sets,
        # one tap below the threshold and at the 50 % point
        masks = {}
        for label, pos in (("below_threshold", max(0, f_core - 1)), ("at_50pct", f_50 or 0)):
            m = 0
            pr.set_phase(pos)
            for pairs in sets:
                pr.load(pairs)
                pr.run()
                m |= pr.err_mask()
            masks[label] = m

        # ------------------------------------------- functional check (long window)
        pr.load(sets[0])
        pr.set_phase(top)
        _, err, ref = pr.run()
        res = pr.results()
        mism = 0
        for (a, b), r in zip(sets[0], res):
            if (r & ((1 << dut.wp) - 1)) != golden(dut, a, b) or not (r >> dut.wp) & 1:
                mism += 1
        pr.set_phase(0)

    out = {
        "name": name, "config": cfg, "dut": dut.as_dict(),
        "timestamp": _dt.datetime.now().isoformat(timespec="seconds"),
        "step_ns": pr.step_ns, "taps": pr.taps, "vectors_per_point_fine": len(sets) * depth,
        "window_core_ns": pr.ns(f_core), "window_ref_ns": pr.ns(f_ref),
        "logic_delay_ns": pr.ns(f_core) - pr.ns(f_ref),
        "window_50pct_ns": pr.ns(f_50) if f_50 is not None else None,
        "window_90pct_ns": pr.ns(f_90) if f_90 is not None else None,
        "failing_bits": {k: hex(v) for k, v in masks.items()},
        "lowest_failing_bit": {k: ((v & -v).bit_length() - 1 if v else None) for k, v in masks.items()},
        "functional_check": {"vectors": len(res), "mismatches": mism, "window_ns": pr.ns(top)},
        "coarse": {f"{pr.ns(p):.3f}": {"err": e, "ref_err": r, "n": depth} for p, (e, r) in sorted(coarse.items())},
        "fine": {f"{pr.ns(p):.3f}": {"err": e, "ref_err": r, "n": nvec[p]} for p, (e, r) in sorted(fine.items())},
        "runtime_s": round(time.time() - t0, 1),
    }
    status = "PASS" if mism == 0 else "FAIL"
    out["status"] = status
    print(f"  window: core {out['window_core_ns']:.2f} ns, reference {out['window_ref_ns']:.2f} ns "
          f"-> logic delay {out['logic_delay_ns']:.2f} ns   (50% / 90% of transitions settled at "
          f"{out['window_50pct_ns']:.2f} / {out['window_90pct_ns']:.2f} ns)")
    print(f"  functional check at {pr.ns(top):.1f} ns: {len(res) - mism}/{len(res)} correct -> {status} "
          f"({out['runtime_s']:.0f}s)")
    return out


CSV_FIELDS = ["name", "status", "wa", "wb", "a_signed", "b_signed", "variant",
              "window_core_ns", "window_ref_ns", "logic_delay_ns", "window_50pct_ns", "window_90pct_ns",
              "sta_slow_85c_window_ns", "sta_slow_0c_window_ns", "sta_fast_0c_window_ns",
              "sta_ref_slow_85c_window_ns", "sta_ref_fast_0c_window_ns",
              "measured_vs_slow85_pct", "vectors_per_point", "le_total", "timestamp"]


def save(pdir: Path, cfgfile: dict, res: dict) -> None:
    ddir = pdir / "results" / "delay"
    ddir.mkdir(parents=True, exist_ok=True)
    (ddir / f"{res['name']}.json").write_text(json.dumps(res, indent=2), encoding="utf-8")
    builds = {}
    bpath = pdir / cfgfile.get("builds_csv", "results/board_builds.csv")
    if bpath.exists():
        with bpath.open(newline="", encoding="utf-8") as f:
            builds = {r["config"]: r for r in csv.DictReader(f)}
    b = builds.get(res["name"], {})
    d = res["dut"]
    s85 = b.get("probe_core_slow_85c_window_ns", "")
    row = {"name": res["name"], "status": res["status"], "wa": d["wa"], "wb": d["wb"],
           "a_signed": int(d["a_signed"]), "b_signed": int(d["b_signed"]),
           "variant": f"0x{d['variant']:02x}",
           "window_core_ns": f"{res['window_core_ns']:.3f}", "window_ref_ns": f"{res['window_ref_ns']:.3f}",
           "logic_delay_ns": f"{res['logic_delay_ns']:.3f}",
           "window_50pct_ns": f"{res['window_50pct_ns']:.3f}" if res["window_50pct_ns"] is not None else "",
           "window_90pct_ns": f"{res['window_90pct_ns']:.3f}" if res.get("window_90pct_ns") is not None else "",
           "sta_slow_85c_window_ns": s85,
           "sta_slow_0c_window_ns": b.get("probe_core_slow_0c_window_ns", ""),
           "sta_fast_0c_window_ns": b.get("probe_core_fast_0c_window_ns", ""),
           "sta_ref_slow_85c_window_ns": b.get("probe_ref_slow_85c_window_ns", ""),
           "sta_ref_fast_0c_window_ns": b.get("probe_ref_fast_0c_window_ns", ""),
           "measured_vs_slow85_pct": f"{100 * res['window_core_ns'] / float(s85):.1f}" if s85 else "",
           "vectors_per_point": res["vectors_per_point_fine"], "le_total": b.get("le_total", ""),
           "timestamp": res["timestamp"]}
    path = pdir / "results" / "delay_results.csv"
    rows = {}
    if path.exists():
        with path.open(newline="", encoding="utf-8") as f:
            rows = {r["name"]: r for r in csv.DictReader(f)}
    rows[row["name"]] = row
    order = [c["name"] for c in cfgfile["configs"]]
    with path.open("w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=CSV_FIELDS, extrasaction="ignore")
        w.writeheader()
        for k in sorted(rows, key=lambda n: order.index(n) if n in order else len(order)):
            w.writerow(rows[k])


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("project_dir", type=Path)
    ap.add_argument("--only", help="comma separated PROBE configuration names")
    ap.add_argument("--coarse", type=int, default=16, help="coarse step in phase taps (16 = 2.5 ns)")
    ap.add_argument("--sets", type=int, default=4, help="random vector sets (x256) for the fine sweep")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--no-program", action="store_true")
    args = ap.parse_args()

    pdir = args.project_dir.resolve()
    cfgfile = json.loads((pdir / "scripts" / "board.json").read_text(encoding="utf-8"))
    configs = [c for c in cfgfile["configs"] if c.get("PROBE")]
    if args.only:
        wanted = {x.strip() for x in args.only.split(",")}
        configs = [c for c in configs if c["name"] in wanted]
    n_fail = 0
    for cfg in configs:
        print(f"=== {cfg['name']}")
        if not (pdir / "output_files" / "board" / f"{cfg['name']}.sof").exists():
            print("  SKIP: not built (run common/scripts/build_board.py --only ...)")
            continue
        try:
            try:
                res = sweep_config(pdir, cfg, args)
            except (TimeoutError, OSError, FpgaLinkError) as e:
                # the USB-Blaster link occasionally stalls; one clean retry
                print(f"  link problem ({e or type(e).__name__}) - retrying this configuration once")
                res = sweep_config(pdir, cfg, args)
        except Exception as e:
            print(f"  ERROR: {e}")
            n_fail += 1
            continue
        save(pdir, cfgfile, res)
        n_fail += res["status"] != "PASS"
    print(f"=== done, {n_fail} configuration(s) failed")
    return 1 if n_fail else 0


if __name__ == "__main__":
    sys.exit(main())
