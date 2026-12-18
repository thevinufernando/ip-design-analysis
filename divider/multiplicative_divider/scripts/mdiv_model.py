#!/usr/bin/env python3
"""mdiv_model.py - bit-accurate model of the multiplicative dividers
(Newton-Raphson and Goldschmidt), the reference for the RTL.

    python divider/multiplicative_divider/scripts/mdiv_model.py --check
    python divider/multiplicative_divider/scripts/mdiv_model.py --corrections

Unsigned core, integer operands n (WN bits) and d (WD bits):

  1. normalize   s = leading zeros of d,  dn = d << s  (MSB set)
                 D = dn / 2^WD in [0.5, 1), kept with F = WN + G fraction bits,
                 rounded UP when F < WD (so 1/D is never overestimated)
  2. table       X0 ~ 1/D from the P bits of D below its leading one
                 (2^P entries, midpoint reciprocal, TB = P + 2 fraction bits)
  3. refine      Newton-Raphson:  X <- X * (2 - D*X)          (2 dependent products)
                 Goldschmidt:     N <- N*Fi, D <- D*Fi, Fi = 2 - D  (2 independent products)
                 every product truncated back to F fraction bits
  4. quotient    q' = (n/2^WN) / D * 2^(WN + s - WD), truncated
  5. correct     r = n - q'*d;  while r < 0: q'--, r += d;  while r >= d: q'++, r -= d
                 -> exact q, r for every input (variable number of correction steps)
  d = 0: RISC-V result q = all ones, r = n mod 2^WD (bypass, as in the other dividers)

Fixed-point integers: a value v with F fraction bits is stored as round-down(v * 2^F).
"""
from __future__ import annotations

import argparse
import functools
import random
from collections import Counter

G_DEFAULT = 4          # guard bits beyond the quotient width
P_DEFAULT = 8          # table index bits (2^P entries)


def iterations(wn: int, p: int = P_DEFAULT) -> int:
    """Refinement steps: the table gives about P+1 correct bits, every step
    doubles them; stop when they cover the quotient (WN bits) plus one."""
    bits, it = p + 1, 0
    while bits < wn + 1:
        bits, it = 2 * bits - 1, it + 1
    return it


@functools.lru_cache(maxsize=None)
def table(p: int = P_DEFAULT) -> tuple[int, ...]:
    """X0[idx] = round(2^TB / Dmid), Dmid = midpoint of [0.5 + idx/2^(P+1), 0.5 + (idx+1)/2^(P+1))
    -> 2^(TB+P+2) / (2^(P+1) + 2*idx + 1), TB = P + 2 fraction bits (integer arithmetic only,
    as the RTL computes it at elaboration time)."""
    tb = p + 2
    return tuple((2 ** (tb + p + 3) // (2 ** (p + 1) + 2 * i + 1) + 1) // 2 for i in range(2 ** p))


def mult_width(wn: int, wd: int, g: int = G_DEFAULT) -> int:
    """Width of the (square) multiplier the RTL instantiates, rounded up to a
    multiple of 4 (the radix-16 sequential multiplier needs it)."""
    f = wn + g
    return (max(f + 2, wn + 1, wd) + 3) // 4 * 4


def divide(n: int, d: int, wn: int, wd: int, algo: str, g: int = G_DEFAULT, p: int = P_DEFAULT,
           it: int | None = None, trace: dict | None = None):
    """Return (q, r, corrections, products) exactly as the RTL computes them."""
    if d == 0:
        return (1 << wn) - 1, n & ((1 << wd) - 1), 0, 0
    f = wn + g
    one, two = 1 << f, 2 << f
    s = wd - d.bit_length()
    dn = d << s
    if f >= wd:
        df = dn << (f - wd)
    else:                                   # round D up: 1/D never overestimated
        lost = dn & ((1 << (wd - f)) - 1)
        df = (dn >> (wd - f)) + (1 if lost else 0)
    # table index: P bits of dn below its leading one
    idx = (dn >> (wd - 1 - p)) & ((1 << p) - 1) if wd - 1 >= p else (dn << (p - (wd - 1))) & ((1 << p) - 1)
    tb = p + 2
    x = table(p)[idx] << (f - tb) if f >= tb else table(p)[idx] >> (tb - f)
    nf = n << g                              # n / 2^WN with F fraction bits
    if it is None:
        it = iterations(wn, p)
    prods = 0
    mw = mult_width(wn, wd, g)

    def mul(a_, b_):
        nonlocal prods
        assert a_ < (1 << mw) and b_ < (1 << mw), "operand wider than the multiplier"
        prods += 1
        return a_ * b_

    if algo == "nr":
        for _ in range(it):
            t = mul(df, x) >> f
            e = two - t
            x = mul(x, e) >> f
        qp = mul(nf, x) >> (2 * f - wn - s + wd)
    elif algo == "gs":
        nn = mul(nf, x) >> f
        dd = mul(df, x) >> f
        for _ in range(it):
            fi = two - dd
            nn = mul(nn, fi) >> f
            dd = mul(dd, fi) >> f
        qp = nn >> (f - wn - s + wd)
    else:
        raise ValueError(algo)
    del one
    # correction
    r = n - mul(qp, d)
    k = 0
    while r < 0:
        qp, r, k = qp - 1, r + d, k + 1
    while r >= d:
        qp, r, k = qp + 1, r - d, k + 1
    if trace is not None:
        trace.update(s=s, idx=idx, iters=it)
    return qp, r, k, prods


def golden(n, d, wn, wd):
    if d == 0:
        return (1 << wn) - 1, n & ((1 << wd) - 1)
    return n // d, n % d


def operands(rng, wn, wd, count):
    """corner + random operands with random bit lengths (as the testbenches)"""
    def op(w):
        v = rng.getrandbits(w)
        if rng.getrandbits(1):
            v >>= w - rng.randint(1, w)
        return v
    corners = lambda w: [0, 1, 2, 3, (1 << w) - 1, 1 << (w - 1), (1 << (w - 1)) - 1, (1 << (w - 1)) + 1]
    pairs = [(a, b) for a in corners(wn) for b in corners(wd)]
    pairs += [(op(wn), op(wd)) for _ in range(count)]
    return pairs


def check(widths, count, seed=1):
    rng = random.Random(seed)
    ok = True
    for wn, wd in widths:
        for algo in ("nr", "gs"):
            stats = Counter()
            pairs = ([(a, b) for a in range(1 << wn) for b in range(1 << wd)]
                     if wn + wd <= 16 else operands(rng, wn, wd, count))
            for a, b in pairs:
                q, r, k, _ = divide(a, b, wn, wd, algo)
                if (q, r) != golden(a, b, wn, wd):
                    print(f"MISMATCH {algo} {wn}/{wd}: {a} / {b} -> {q}, {r}")
                    ok = False
                    break
                stats[k] += 1
            print(f"{algo} {wn:>3}/{wd:<3} it={iterations(wn)} MW={mult_width(wn, wd)} "
                  f"vectors={len(pairs):>6} corrections {dict(sorted(stats.items()))}")
    return ok


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--check", action="store_true", help="verify against // and %% (exhaustive 8/8)")
    ap.add_argument("--count", type=int, default=20000)
    args = ap.parse_args()
    widths = [(8, 8), (16, 16), (32, 32), (64, 64), (128, 128), (8, 128), (128, 8), (32, 16), (16, 64)]
    raise SystemExit(0 if check(widths, args.count) else 1)
