#!/usr/bin/env python3
"""
tree_schedule.py - reference model of the Wallace and Dadda reduction schedules
used by rtl/tree_mult_core.sv (the RTL computes the same tables with constant
functions at elaboration time).

For a WM x WQ multiplication the partial products form a "dot diagram": column
c holds every bit m_i & q_j with i + j = c, plus the Baugh-Wooley correction
constant's 1-bits for signed operands.  A reduction stage compresses the
columns with full adders (3 bits -> sum in c + carry in c+1) and half adders
(2 bits -> sum in c + carry in c+1) until every column has at most 2 bits; a
final carry-propagate adder then adds the two remaining rows.

  Wallace (greedy):  in every stage each column gets floor(h/3) full adders
                     and one half adder if 2 bits remain.
  Dadda   (lazy):    stage targets d = ..., 13, 9, 6, 4, 3, 2; each column is
                     reduced only as far as needed to reach the target,
                     counting the carries arriving from the column to its right.

  python multiplier/tree_multiplier/scripts/tree_schedule.py 8 8 [--signed]
  python multiplier/tree_multiplier/scripts/tree_schedule.py --table
"""
from __future__ import annotations

import argparse

DADDA_SEQ = [2, 3, 4, 6, 9, 13, 19, 28, 42, 63, 94, 141, 211]


def bw_constant(wm: int, wq: int, ms: bool, qs: bool) -> int:
    """Baugh-Wooley correction constant (same as array_mult_core)."""
    pw = wm + wq
    c = 0
    for j in range(wq):
        for i in range(wm):
            if (ms and i == wm - 1) != (qs and j == wq - 1):
                c -= 1 << (i + j)
    return c % (1 << pw)


def initial_heights(wm: int, wq: int, const: int) -> list[int]:
    pw = wm + wq
    h = [0] * pw
    for c in range(pw):
        h[c] = sum(1 for j in range(wq) if 0 <= c - j < wm)
        h[c] += (const >> c) & 1
    return h


def schedule(wm: int, wq: int, tree: str, ms=False, qs=False):
    """Return a list of stages; each stage = (heights, n_fa, n_ha) per column."""
    pw = wm + wq
    h = initial_heights(wm, wq, bw_constant(wm, wq, ms, qs))
    stages = []
    targets = [d for d in DADDA_SEQ if d < max(h)][::-1] if tree == "dadda" else None
    while max(h) > 2:
        fa, ha = [0] * pw, [0] * pw
        if tree == "wallace":
            for c in range(pw):
                fa[c] = h[c] // 3
                ha[c] = 1 if h[c] % 3 == 2 else 0
        else:
            d = targets[len(stages)]
            for c in range(pw):
                cin = fa[c - 1] + ha[c - 1] if c > 0 else 0
                excess = h[c] + cin - d
                if excess > 0:
                    fa[c], ha[c] = excess // 2, excess % 2
                assert 3 * fa[c] + 2 * ha[c] <= h[c], (tree, wm, wq, len(stages), c)
        stages.append((h[:], fa, ha))
        nh = [h[c] - 2 * fa[c] - ha[c] + (fa[c - 1] + ha[c - 1] if c > 0 else 0) for c in range(pw)]
        if tree == "dadda":
            assert max(nh) <= targets[len(stages) - 1]
        h = nh
    stages.append((h[:], [0] * pw, [0] * pw))   # final heights (<= 2)
    return stages


def stats(wm, wq, tree, ms=False, qs=False) -> dict:
    st = schedule(wm, wq, tree, ms, qs)
    final = st[-1][0]
    first2 = next(c for c in range(len(final)) if final[c] == 2) if 2 in final else len(final)
    return {"stages": len(st) - 1, "fa": sum(sum(s[1]) for s in st), "ha": sum(sum(s[2]) for s in st),
            "max_h": max(st[0][0]), "cpa_bits": len(final) - first2}


def main():
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("wm", type=int, nargs="?")
    ap.add_argument("wq", type=int, nargs="?")
    ap.add_argument("--signed", action="store_true")
    ap.add_argument("--table", action="store_true", help="summary table for 8..128")
    a = ap.parse_args()
    if a.table or a.wm is None:
        print(f"{'W x W':>9} | {'stages':>6} | {'Wallace FA':>10} {'HA':>5} {'CPA':>4} | {'Dadda FA':>8} {'HA':>5} {'CPA':>4}")
        for w in (8, 16, 32, 64, 128):
            sw, sd = stats(w, w, "wallace"), stats(w, w, "dadda")
            print(f"{w:>4} x {w:<3} | {sw['stages']:>3}/{sd['stages']:<2} | {sw['fa']:>10} {sw['ha']:>5} {sw['cpa_bits']:>4} | "
                  f"{sd['fa']:>8} {sd['ha']:>5} {sd['cpa_bits']:>4}")
        return
    for tree in ("wallace", "dadda"):
        s = stats(a.wm, a.wq, tree, a.signed, a.signed)
        print(tree, s)
        for k, (h, fa, ha) in enumerate(schedule(a.wm, a.wq, tree, a.signed, a.signed)):
            print(f"  stage {k}: heights {list(reversed(h))}")


if __name__ == "__main__":
    main()
