#!/usr/bin/env python3
"""
bench.py - run the on-board correctness + performance test of a project's
board configurations (scripts/board.json, .sof files from build_board.py).

For each configuration:
  1. program output_files/board/<name>.sof into the FPGA (skip: --no-program)
  2. open the JTAG link, check bridge/bench magic and the DUT description
     (operand widths and signedness are read FROM THE BOARD)
  3. single operations: every pair of corner operands + --random random pairs
     -> result checked against a Python big-int golden model, latency read
  4. --bursts bursts of 256 back-to-back random vectors from the vector RAM
     -> every result checked, BURST_CYC / FIRST_LAT / STALL_CYC read
  5. derived: latency (cycles, ns), initiation interval II, throughput
     (ops/cycle, Mops/s at the board clock)
  6. results/board/<name>.json + one row in results/board_results.csv
Matrix multipliers (DUT_MATMUL) use the matrix mode of bench_matmul.py instead of
steps 3-5 (one vector = one k-slice, one result = one row of C).

Examples (repository root, board connected):
  python common/host/bench.py multiplier/shift_and_add_core
  python common/host/bench.py multiplier/shift_and_add_core --only same_8x8_uu --random 200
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
from fpga_link import FpgaLink, FpgaLinkError  # noqa: E402
from program_fpga import program  # noqa: E402


# =========================================================== DUT description
class DutInfo:
    def __init__(self, link: FpgaLink):
        info, clk, caps = link.read_burst(R.A_DUT_INFO, 3)
        info2 = link.read(R.A_DUT_INFO2)
        self.code = info >> 24
        self.variant = (info >> 16) & 0xFF
        self.a_signed = bool(info >> 15 & 1)
        self.wa = info & 0x1FF
        self.b_signed = bool(info2 >> 15 & 1)
        self.wb = info2 & 0x1FF
        self.param = (info2 >> 16) & 0xFF
        self.clk_hz = clk
        self.vec_aw = caps >> 24
        self.res_words = (caps >> 16) & 0xFF
        self.opw_words = (caps >> 8) & 0xFF
        self.version = caps & 0xFF
        self.wp = self.wa + self.wb

    def as_dict(self) -> dict:
        return {k: v for k, v in vars(self).items()}

    def __str__(self) -> str:
        sa = "s" if self.a_signed else "u"
        sb = "s" if self.b_signed else "u"
        op = "/" if self.code == R.DUT_DIVIDER else "x"
        return (f"{R.DUT_CODES.get(self.code, hex(self.code))} {self.wa}{sa} {op} {self.wb}{sb} "
                f"variant=0x{self.variant:02x} param={self.param} clk={self.clk_hz / 1e6:g} MHz "
                f"depth={1 << self.vec_aw} bench v{self.version}")


def to_signed(v: int, w: int) -> int:
    v &= (1 << w) - 1
    return v - (1 << w) if v >> (w - 1) else v


def golden(dut: DutInfo, a: int, b: int) -> int:
    """Expected DUT result for operands a, b (bit patterns), by DUT class.

    multiplier: p = a * b                                     (WA + WB bits)
    divider   : p = {r, q} = remainder << WA | quotient       (WB + WA bits)
                RISC-V / C rules: quotient truncated toward zero, remainder
                with the sign of the dividend; b = 0 -> q = all ones,
                r = dividend (low WB bits); MIN / -1 -> q = MIN, r = 0.
    """
    x = to_signed(a, dut.wa) if dut.a_signed else a & ((1 << dut.wa) - 1)
    y = to_signed(b, dut.wb) if dut.b_signed else b & ((1 << dut.wb) - 1)
    if dut.code == R.DUT_DIVIDER:
        if y == 0:
            q, r = -1, x
        else:
            q = abs(x) // abs(y)                 # truncate toward zero
            if (x < 0) != (y < 0):
                q = -q
            r = x - q * y                        # sign of the dividend
        q &= (1 << dut.wa) - 1                   # MIN / -1 wraps to MIN
        r &= (1 << dut.wb) - 1
        return (r << dut.wa) | q
    return (x * y) & ((1 << dut.wp) - 1)


def rand_pair(rng: random.Random, dut: DutInfo) -> tuple[int, int]:
    """Random operand pair. Multipliers: uniform random bits (unchanged).
    Dividers: uniform operands would almost always give a quotient of 0 or 1,
    so each operand is, with probability 1/2, shortened to a random number of
    significant bits (and given a random sign when signed) - every quotient
    and remainder size gets exercised."""
    if dut.code != R.DUT_DIVIDER:
        return rng.getrandbits(dut.wa), rng.getrandbits(dut.wb)

    def operand(w: int, signed: bool) -> int:
        v = rng.getrandbits(w)
        if rng.getrandbits(1):
            v >>= w - rng.randint(1, w)
            if signed and rng.getrandbits(1):
                v = -v
        return v & ((1 << w) - 1)
    return operand(dut.wa, dut.a_signed), operand(dut.wb, dut.b_signed)


def corners(w: int) -> list[int]:
    ones = (1 << w) - 1
    pat10 = int("10" * 64, 2) & ones
    return [0, 1, 2, ones, 1 << (w - 1), ones >> 1, pat10, pat10 >> 1, (1 << (w - 1)) | 1]


def words(v: int, n: int) -> list[int]:
    return [(v >> (32 * i)) & 0xFFFFFFFF for i in range(n)]


def from_words(ws: list[int]) -> int:
    return sum(w << (32 * i) for i, w in enumerate(ws))


# ================================================================= tests
class BenchRunner:
    def __init__(self, link: FpgaLink, dut: DutInfo):
        self.link, self.dut = link, dut
        self.errors: list[str] = []
        self.n_checked = 0

    def check(self, what: str, a: int, b: int, got: int) -> None:
        exp = golden(self.dut, a, b)
        self.n_checked += 1
        if got != exp:
            self.errors.append(f"{what}: a={a:x} b={b:x} got={got:x} exp={exp:x}")

    def wait_idle(self) -> int:
        for _ in range(1000):
            st = self.link.read(R.A_STATUS)
            if not st & R.ST_BUSY:
                return st
        raise RuntimeError("bench stays busy")

    def single(self, a: int, b: int) -> tuple[int, int, int]:
        d = self.dut
        aw = words(a & ((1 << d.wa) - 1), 4)
        bw = words(b & ((1 << d.wb) - 1), 4)
        self.link.write(R.A_OP_A, *aw, *bw)
        self.link.write(R.A_CTRL, R.CTRL_SINGLE)
        st, _, _, lat = self.link.read_burst(R.A_STATUS, 4)  # STATUS..LAT_CYC
        if st & R.ST_BUSY:
            st = self.wait_idle()
            lat = self.link.read(R.A_LAT_CYC)
        res = from_words(self.link.read_burst(R.A_RESULT, d.res_words))
        return res, lat, st

    def burst(self, pairs: list[tuple[int, int]]) -> dict:
        d = self.dut
        n = len(pairs)
        data: list[int] = []
        for a, b in pairs:
            data += words(a & ((1 << d.wa) - 1), 4) + words(b & ((1 << d.wb) - 1), 4)
        self.link.write(R.OPRAM_BASE, *data)
        self.link.write(R.A_BURST_N, n)
        self.link.write(R.A_CTRL, R.CTRL_BURST)
        st = self.wait_idle()
        burst_cyc, first_lat, stall = self.link.read_burst(R.A_BURST_CYC, 3)
        if d.res_words <= 3:   # few words: address each vector, read only what exists
            raw = []
            for i in range(n):
                raw += self.link.read_burst(R.RESRAM_BASE + 8 * i, d.res_words)
            res = [from_words(raw[i * d.res_words:(i + 1) * d.res_words]) for i in range(n)]
        else:                  # many words: one long auto-increment read
            raw = self.link.read_burst(R.RESRAM_BASE, 8 * n)
            res = [from_words(raw[8 * i:8 * i + d.res_words]) for i in range(n)]
        for i, ((a, b), r) in enumerate(zip(pairs, res)):
            self.check(f"burst[{i}]", a, b, r)
        return {"n": n, "status": st, "burst_cycles": burst_cyc, "first_latency": first_lat,
                "stall_cycles": stall}


def run_config(pdir: Path, cfg: dict, args, link_factory) -> dict:
    name = cfg["name"]
    sof = pdir / "output_files" / "board" / f"{name}.sof"
    t0 = time.time()
    if not args.no_program:
        program(sof)
    rng = random.Random(args.seed)
    with link_factory() as link:
        out: dict = {"name": name, "config": cfg, "sof": str(sof),
                     "timestamp": _dt.datetime.now().isoformat(timespec="seconds")}
        # ---------------------------------------------------- identification
        if link.bridge_id() != R.BRIDGE_MAGIC:
            raise RuntimeError("Virtual-JTAG bridge not found (wrong .sof?)")
        if link.read(R.A_ID) != R.BENCH_MAGIC:
            raise RuntimeError("bench_core magic mismatch")
        dut = DutInfo(link)
        if dut.version < R.MIN_BENCH_VERSION:
            raise RuntimeError(f"bench version {dut.version} too old")
        print(f"  DUT: {dut}")
        out["dut"] = dut.as_dict()
        link.write(R.A_SCRATCH, 0xA5A55A5A)
        assert link.read(R.A_SCRATCH) == 0xA5A55A5A, "scratch register read-back failed"
        link.write(R.A_CTRL, R.CTRL_CLEAR | R.CTRL_DUT_RESET)

        if dut.code == R.DUT_MATMUL:     # matrix multipliers: matrix mode (bench_matmul.py)
            import bench_matmul
            out.update(bench_matmul.run(link, dut, rng, args, cfg))
            out["runtime_s"] = round(time.time() - t0, 1)
            print(f"  {out['status']}: {out['matrices_checked']} matrices / {out['vectors_checked']} rows "
                  f"checked, {out['errors']} error(s); latency {out['latency_cycles']} cyc = "
                  f"{out['latency_ns']:.0f} ns, one matrix every {out['ii_cycles']:g} cyc -> "
                  f"{out['throughput_mops']:.2f} M matrices/s")
            for e in out["error_samples"][:5]:
                print("    " + e)
            return out

        br = BenchRunner(link, dut)
        # ---------------------------------------------------- single ops
        t1 = time.time()
        lats: set[int] = set()
        pairs = [(a, b) for a in corners(dut.wa) for b in corners(dut.wb)]
        pairs += [rand_pair(rng, dut) for _ in range(args.random)]
        for a, b in pairs:
            res, lat, st = br.single(a, b)
            br.check("single", a, b, res)
            lats.add(lat)
            if st & (R.ST_TIMEOUT | R.ST_SPURIOUS) or not st & R.ST_DONE:
                br.errors.append(f"single: bad status 0x{st:x}")
        t_single = time.time() - t1
        print(f"  single ops: {len(pairs)} checked, latency(s) {sorted(lats)} cycles, "
              f"{len(pairs) / t_single:.1f} ops/s over JTAG")

        # ---------------------------------------------------- bursts
        depth = 1 << dut.vec_aw
        bursts = []
        t2 = time.time()
        for k in range(args.bursts):
            if k == 0:
                bp = [(a, b) for a in corners(dut.wa) for b in corners(dut.wb)]
            else:
                bp = []
            bp += [rand_pair(rng, dut) for _ in range(depth - len(bp))]
            bursts.append(br.burst(bp))
        t_burst = time.time() - t2
        if bursts:
            print(f"  bursts: {len(bursts)} x {depth} vectors, BURST_CYC={bursts[0]['burst_cycles']} "
                  f"FIRST_LAT={bursts[0]['first_latency']} STALL={bursts[0]['stall_cycles']} "
                  f"({t_burst:.1f}s over JTAG)")

    # -------------------------------------------------------- derived metrics
    period_ns = 1e9 / dut.clk_hz
    lat = max(lats) if lats else None
    b0 = bursts[0] if bursts else None
    ii = (b0["burst_cycles"] - b0["first_latency"] - 1) / (b0["n"] - 1) if b0 and b0["n"] > 1 else None
    expect = None
    if "COMB_CYCLES" in cfg:  # comb_handshake: L = II = COMB_CYCLES + 1
        expect = int(cfg["COMB_CYCLES"]) + 1
    elif "EXPECT_L" in cfg:   # explicit expectation (e.g. sequential designs)
        expect = int(cfg["EXPECT_L"])
        if dut.param and dut.param != expect:
            br.errors.append(f"DUT reports latency {dut.param}, board.json expects {expect}")
    if expect is not None:
        exp_ii = int(cfg.get("EXPECT_II", expect))
        if lats != {expect} or (ii is not None and abs(ii - exp_ii) > 1e-9):
            br.errors.append(f"timing: latency {sorted(lats)} / II {ii} != expected {expect} / {exp_ii}")
    if any(b["status"] & (R.ST_TIMEOUT | R.ST_SPURIOUS) for b in bursts):
        br.errors.append("burst: timeout/spurious flag")
    status = "PASS" if not br.errors else "FAIL"
    out.update({
        "status": status, "vectors_checked": br.n_checked, "errors": len(br.errors),
        "error_samples": br.errors[:10],
        "latency_cycles": lat, "latency_ns": lat * period_ns if lat is not None else None,
        "ii_cycles": ii, "expected_cycles": expect,
        "ops_per_cycle": (b0["n"] / b0["burst_cycles"]) if b0 else None,
        "throughput_mops": (dut.clk_hz / ii / 1e6) if ii else None,
        "bursts": bursts, "runtime_s": round(time.time() - t0, 1),
    })
    print(f"  {status}: {br.n_checked} results checked, {len(br.errors)} error(s); "
          f"latency {lat} cyc = {out['latency_ns']:.0f} ns, II {ii:g} cyc -> "
          f"{out['throughput_mops']:.2f} Mops/s")
    for e in br.errors[:5]:
        print("    " + e)
    return out


CSV_FIELDS = ["name", "status", "vectors_checked", "errors", "wa", "wb", "a_signed", "b_signed",
              "variant", "param", "clk_mhz", "latency_cycles", "latency_ns", "ii_cycles",
              "expected_cycles", "burst_n", "burst_cycles", "ops_per_cycle", "throughput_mops",
              "runtime_s", "timestamp"]


def save(pdir: Path, cfgfile: dict, res: dict) -> None:
    jdir = pdir / "results" / "board"
    jdir.mkdir(parents=True, exist_ok=True)
    (jdir / f"{res['name']}.json").write_text(json.dumps(res, indent=2), encoding="utf-8")
    d = res.get("dut", {})
    b0 = res["bursts"][0] if res.get("bursts") else {}
    row = {"name": res["name"], "status": res["status"], "vectors_checked": res["vectors_checked"],
           "errors": res["errors"], "wa": d.get("wa"), "wb": d.get("wb"),
           "a_signed": int(d.get("a_signed", 0)), "b_signed": int(d.get("b_signed", 0)),
           "variant": f"0x{d.get('variant', 0):02x}", "param": d.get("param"),
           "clk_mhz": d.get("clk_hz", 0) / 1e6, "latency_cycles": res["latency_cycles"],
           "latency_ns": res["latency_ns"], "ii_cycles": res["ii_cycles"],
           "expected_cycles": res["expected_cycles"], "burst_n": b0.get("n"),
           "burst_cycles": b0.get("burst_cycles"), "ops_per_cycle": f"{res['ops_per_cycle']:.5f}",
           "throughput_mops": f"{res['throughput_mops']:.3f}", "runtime_s": res["runtime_s"],
           "timestamp": res["timestamp"]}
    path = pdir / cfgfile.get("results_csv", "results/board_results.csv")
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
    ap.add_argument("--only", help="comma separated configuration names")
    ap.add_argument("--random", type=int, default=64, help="random single operations")
    ap.add_argument("--bursts", type=int, default=4, help="bursts of 2^VEC_AW random vectors")
    ap.add_argument("--seed", type=int, default=1)
    ap.add_argument("--no-program", action="store_true", help="use the design already in the FPGA")
    args = ap.parse_args()

    pdir = args.project_dir.resolve()
    cfgfile = json.loads((pdir / "scripts" / "board.json").read_text(encoding="utf-8"))
    configs = cfgfile["configs"]
    if args.only:
        wanted = {x.strip() for x in args.only.split(",")}
        configs = [c for c in configs if c["name"] in wanted]
    n_fail = 0
    if not args.only:   # delay-probe builds are measured by delay_sweep.py
        configs = [c for c in configs if not c.get("PROBE")]
    for cfg in configs:
        sof = pdir / "output_files" / "board" / f"{cfg['name']}.sof"
        print(f"=== {cfg['name']}")
        if cfg.get("PROBE"):
            print("  SKIP: delay-probe build, use common/host/delay_sweep.py")
            continue
        if not sof.exists():
            print(f"  SKIP: {sof.name} not built (run common/scripts/build_board.py)")
            continue
        try:
            try:
                res = run_config(pdir, cfg, args, FpgaLink)
            except (TimeoutError, OSError, FpgaLinkError) as e:
                # the USB-Blaster link occasionally stalls; one clean retry
                print(f"  link problem ({e or type(e).__name__}) - retrying this configuration once")
                res = run_config(pdir, cfg, args, FpgaLink)
        except Exception as e:  # keep going with the other configurations
            print(f"  ERROR: {e}")
            n_fail += 1
            continue
        save(pdir, cfgfile, res)
        n_fail += res["status"] != "PASS"
    print(f"=== done, {n_fail} configuration(s) failed")
    return 1 if n_fail else 0


if __name__ == "__main__":
    sys.exit(main())
