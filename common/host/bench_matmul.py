"""
bench_matmul.py - matrix mode of the on-board bench (DUT class DUT_MATMUL).

Used by bench.py for matrix multipliers. The bench itself is unchanged: it
streams VECTORS from its operand RAM through the handshake and stores every
result in its result RAM. For an N x N matrix multiplier
  * one vector  = one k-slice: operand A = column k of A (element i at bits
                  i*W), operand B = row k of B (element j at bits j*W);
  * one result  = one row of C (element j at bits j*CW), CW = 2W + clog2(N);
  * one matrix  = N vectors in, N rows out.
The DUT description comes from the board: W = A width, signedness, N =
DUT_PARAM.

Tests:
  1. single matrices (one burst of N vectors each): corner matrices + random
     ones -> every row checked; latency L = BURST_CYC - 1 (first slice offered
     -> last row valid, as for a single operation: BURST_CYC = L + 1)
  2. --bursts bursts of floor(depth / N) matrices back to back -> every row
     checked; matrix interval II = (BURST_CYC - BURST_CYC(1 matrix)) / (M - 1),
     STALL_CYC (input not accepted) must be 0 for a fully streaming design
Expected timing: board.json EXPECT_L / EXPECT_II of the configuration; without
them the systolic array's L = 3N + 2, II = N. Zero stall cycles are required
when II = N (every slice accepted at once); a design with II > N (e.g. the
fused dot-product engine, II = N^2) stalls its input by design.
Element values of random matrices have random bit lengths (and signs), so
products of every size occur.
"""
from __future__ import annotations

import random

import bench_regs as R


def clog2(n: int) -> int:
    return (n - 1).bit_length()


def words(v: int, n: int) -> list[int]:
    return [(v >> (32 * i)) & 0xFFFFFFFF for i in range(n)]


def from_words(ws: list[int]) -> int:
    return sum(w << (32 * i) for i, w in enumerate(ws))


class Mat:
    def __init__(self, dut):
        self.n = dut.param
        self.w = dut.wa
        self.s = dut.a_signed
        self.cw = 2 * self.w + clog2(self.n)
        self.mask = (1 << self.w) - 1

    def val(self, x: int) -> int:
        x &= self.mask
        return x - (1 << self.w) if self.s and x >> (self.w - 1) else x

    # ---------------------------------------------------------- matrices
    def rand_elem(self, rng: random.Random) -> int:
        x = rng.getrandbits(self.w)
        if rng.getrandbits(1):
            x >>= rng.randrange(self.w)
        if self.s and rng.getrandbits(1):
            x = -x
        return x & self.mask

    def rand(self, rng: random.Random) -> list[list[int]]:
        return [[self.rand_elem(rng) for _ in range(self.n)] for _ in range(self.n)]

    def const(self, v: int) -> list[list[int]]:
        return [[v & self.mask] * self.n for _ in range(self.n)]

    def identity(self) -> list[list[int]]:
        return [[int(i == j) for j in range(self.n)] for i in range(self.n)]

    def corners(self, rng: random.Random) -> list[tuple[list, list]]:
        w = self.w
        mx, mn, ones = (1 << (w - 1)) - 1, 1 << (w - 1), self.mask
        p55, paa = int("01" * (w // 2), 2), int("10" * (w // 2), 2)
        return [(self.const(0), self.rand(rng)), (self.identity(), self.rand(rng)),
                (self.rand(rng), self.identity()), (self.const(mx), self.const(mx)),
                (self.const(mn), self.const(mn)), (self.const(ones), self.const(ones)),
                (self.const(mn), self.const(mx)), (self.const(ones), self.const(mn)),
                (self.const(p55), self.const(paa)), (self.const(1), self.const(ones))]

    # -------------------------------------------------------- golden model
    def golden_rows(self, a, b) -> list[int]:
        rows = []
        for i in range(self.n):
            r = 0
            for j in range(self.n):
                s = sum(self.val(a[i][k]) * self.val(b[k][j]) for k in range(self.n))
                r |= (s & ((1 << self.cw) - 1)) << (j * self.cw)
            rows.append(r)
        return rows

    def slices(self, a, b) -> list[tuple[int, int]]:
        out = []
        for k in range(self.n):
            va = sum(a[i][k] << (i * self.w) for i in range(self.n))
            vb = sum(b[k][j] << (j * self.w) for j in range(self.n))
            out.append((va, vb))
        return out


def wait_idle(link) -> int:
    for _ in range(1000):
        st = link.read(R.A_STATUS)
        if not st & R.ST_BUSY:
            return st
    raise RuntimeError("bench stays busy")


def mat_burst(link, dut, m: Mat, mats, errors: list) -> dict:
    """Stream the matrix pairs back to back, check every row of C."""
    vec = [v for a, b in mats for v in m.slices(a, b)]
    data = []
    for va, vb in vec:
        data += words(va, 4) + words(vb, 4)
    link.write(R.OPRAM_BASE, *data)
    link.write(R.A_BURST_N, len(vec))
    link.write(R.A_CTRL, R.CTRL_BURST)
    st = wait_idle(link)
    burst_cyc, first_lat, stall = link.read_burst(R.A_BURST_CYC, 3)
    n = len(vec)
    if dut.res_words <= 3:
        raw = []
        for i in range(n):
            raw += link.read_burst(R.RESRAM_BASE + 8 * i, dut.res_words)
        rows = [from_words(raw[i * dut.res_words:(i + 1) * dut.res_words]) for i in range(n)]
    else:
        raw = link.read_burst(R.RESRAM_BASE, 8 * n)
        rows = [from_words(raw[8 * i:8 * i + dut.res_words]) for i in range(n)]
    exp = [r for a, b in mats for r in m.golden_rows(a, b)]
    for idx, (got, e) in enumerate(zip(rows, exp)):
        if got != e:
            errors.append(f"matrix {idx // m.n} row {idx % m.n}: got {got:x} exp {e:x}")
    if st & (R.ST_TIMEOUT | R.ST_SPURIOUS) or not st & R.ST_DONE:
        errors.append(f"burst status 0x{st:x}")
    return {"n": n, "matrices": len(mats), "status": st, "burst_cycles": burst_cyc,
            "first_latency": first_lat, "stall_cycles": stall, "rows_checked": len(exp)}


def run(link, dut, rng: random.Random, args, cfg: dict | None = None) -> dict:
    m = Mat(dut)
    errors: list[str] = []
    # 1. single matrices
    singles = m.corners(rng) + [(m.rand(rng), m.rand(rng)) for _ in range(max(args.random // 2, 1))]
    lats = set()
    rows = 0
    for a, b in singles:
        r = mat_burst(link, dut, m, [(a, b)], errors)
        lats.add(r["burst_cycles"] - 1)
        rows += r["rows_checked"]
    lat = max(lats)
    print(f"  single matrices: {len(singles)} checked, latency(s) {sorted(lats)} cycles")
    # 2. streams of matrices
    depth = 1 << dut.vec_aw
    per_burst = depth // m.n
    bursts = []
    for _ in range(args.bursts):
        mats = [(m.rand(rng), m.rand(rng)) for _ in range(per_burst)]
        bursts.append(mat_burst(link, dut, m, mats, errors))
        rows += bursts[-1]["rows_checked"]
    b0 = bursts[0]
    ii = (b0["burst_cycles"] - (lat + 1)) / (b0["matrices"] - 1)
    print(f"  bursts: {len(bursts)} x {per_burst} matrices, BURST_CYC={b0['burst_cycles']} "
          f"FIRST_LAT={b0['first_latency']} STALL={b0['stall_cycles']}")
    cfg = cfg or {}
    exp_l = int(cfg.get("EXPECT_L", 3 * m.n + 2))
    exp_ii = int(cfg.get("EXPECT_II", m.n))
    stall_bad = exp_ii == m.n and any(b["stall_cycles"] for b in bursts)
    if lats != {exp_l} or abs(ii - exp_ii) > 1e-9 or stall_bad:
        errors.append(f"timing: latency {sorted(lats)} / matrix II {ii} / stalls "
                      f"{[b['stall_cycles'] for b in bursts]} != expected {exp_l} / {exp_ii}")
    n_mats = len(singles) + sum(b["matrices"] for b in bursts)
    period_ns = 1e9 / dut.clk_hz
    return {"status": "PASS" if not errors else "FAIL", "vectors_checked": rows,
            "matrices_checked": n_mats, "elements_checked": rows * m.n,
            "errors": len(errors), "error_samples": errors[:10],
            "latency_cycles": lat, "latency_ns": lat * period_ns, "ii_cycles": ii,
            "expected_cycles": exp_l, "ops_per_cycle": b0["matrices"] / b0["burst_cycles"],
            "throughput_mops": dut.clk_hz / ii / 1e6, "bursts": bursts}
