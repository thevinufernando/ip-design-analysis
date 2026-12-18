# Multiplicative Dividers (Newton–Raphson, Goldschmidt) — Evaluation Report

**Project:** `divider/multiplicative_divider` · **Device:** Cyclone IV E EP4CE22F17C6N (DE0-Nano) ·
**Tools:** Quartus Prime Lite 25.1std, Questa Altera Starter 2025.2 · **Data:** `../results/` ·
**Compared with:** [combinational shift-and-subtract divider](../../shift_and_substract_core/report/REPORT.md) ·
[sequential dividers](../../sequential_divider/report/REPORT.md) ·
[pipelined array divider](../../array_divider/report/REPORT.md) ·
**Reused multipliers:** [Dadda tree](../../../multiplier/tree_multiplier/report/REPORT.md) ·
[sequential radix-16](../../../multiplier/sequential_multiplier/report/REPORT.md)

## 1. Summary

The multiplicative dividers compute a quotient by multiplying, not by subtracting. They first
approximate the reciprocal of the divisor. Each iteration doubles the number of correct bits, so the
number of iterations grows only with log₂ W. Two algorithms were built: Newton–Raphson, which shares
one multiplier, and Goldschmidt, which uses two multipliers in parallel. Each can use either of two
multipliers from the multiplier phase, the Dadda tree or the sequential radix-16 multiplier. The
result is exact in every configuration tested: 88 simulation configurations, 955,716 checks,
17,535 hardware results, 0 errors.

| Finding | Evidence |
|---|---|
| **The cycle count grows only with log₂ W** | Newton–Raphson with the Dadda tree: 14 / 20 / 26 / 32 cycles for 8 / 16 / 32 / 64 bit, against W + 1 = 9 / 17 / 33 / 65 for the sequential restoring divider |
| **…but on LUT fabric they are the slowest dividers per division and the largest** | 32 / 32: best 278 ns at 9,162 LEs (Goldschmidt, trees) vs 164 ns at 260 LEs (sequential restoring) and 106 ns at 1,126 LEs (combinational) |
| **The gap closes as W grows, but not within this device** | Tree Newton–Raphson vs sequential restoring time per division: 3.9× at 8 bit, 2.3× at 32, 1.2× at 64. A 128-bit tree does not fit |
| **Goldschmidt saves cycles for area** | 15–39 % fewer cycles than Newton–Raphson (from 16 bit up, more with more iterations) for +52–76 % LEs with trees, or +23–26 % with the sequential multiplier |
| **The multiplier choice sets speed and cost** | 32 / 32: trees take 3.0–3.3× fewer cycles but 3.1–4.5× the LEs. The sequential multiplier is the only way to 128 bit (6,061 / 7,620 LEs) |
| **The table estimate never overshoots; at most one correction step** | Python model: 6.3 M exhaustive divisions + random up to 128 / 128, exact, 0 overshoots. Corrections in 1–5.5 % of random divisions |
| **Latency depends on the data** | Three values per configuration on the board: 1 cycle (b = 0), L − 1 (estimate exact), L (one correction) |
| **No DSP blocks, no memory** | The 256-entry reciprocal table sits in LUTs. The project rule (no `*` in DUT RTL) excludes the 66 hard multipliers that would make this method competitive |

## 2. Design under test

| Module | RTL | Parameters | Role |
|---|---|---|---|
| `mdiv` | `rtl/mdiv.sv` | `WN`, `WD`, `SIGNED`, `ALGO` (0 Newton–Raphson, 1 Goldschmidt), `MULT_ARCH` (0 Dadda tree, 1 sequential radix-16) | Family top, sign-magnitude wrapper, valid/ready handshake |
| `mdiv_nr` | `rtl/mdiv_nr.sv` | `WN`, `WD`, `MULT_ARCH` | Newton–Raphson core: one multiplier unit, state machine |
| `mdiv_gs` | `rtl/mdiv_gs.sv` | `WN`, `WD`, `MULT_ARCH` | Goldschmidt core: two multiplier units started together |
| `mdiv_mul_unit` | `rtl/mdiv_mul_unit.sv` | `MW`, `MULT_ARCH` | MW × MW unsigned multiplier behind a start/done interface |
| (reused) | `multiplier/tree_multiplier/rtl/tree_mult*.sv`, `multiplier/sequential_multiplier/rtl/**` | | Dadda tree (`TREE = 1`); radix-16 sequential (`VARIANT 3`, 4 bits per cycle) |
| `multiplicative_divider` | `rtl/multiplicative_divider.sv` | as `mdiv` | Analysis top: data registers in and out |
| board top | `board/multiplicative_divider_board_top.sv` | as `mdiv` | DE0-Nano bench, direct handshake |

**Algorithm (unsigned core).** F = WN + 4 fraction bits (4 guard bits).

| Step | Newton–Raphson | Goldschmidt |
|---|---|---|
| 1. Normalise | count the divisor's leading zeros s, shift: D = d · 2^s / 2^WD ∈ [0.5, 1) | same |
| 2. Table | X₀ ≈ 1/D from the 8 bits of D below its leading one: 256 entries, reciprocal of each interval's midpoint, 11 bits, computed by a constant function at elaboration (≈ 9 correct bits) | same |
| 3. Iterate (IT times) | X ← X · (2 − D·X): **two dependent multiplications** | N ← N·F, D ← D·F with F = 2 − D, after N = n·X₀, D = D·X₀: **two independent multiplications, run in parallel** |
| 4. Quotient estimate | q' = n · X, scaled by the shift s | q' = N, scaled by s |
| 5. Correction | r = n − q'·d (one more multiplication); while r ≥ d: q' + 1, r − d (and down while r < 0) | same |

Each iteration doubles the correct bits (b → 2b − 1), starting from 9. IT = 0 / 1 / 2 / 3 / 4
iterations reach WN + 1 bits for WN = 8 / 16 / 32 / 64 / 128. The multiplier is square,
MW = max(F + 2, WN + 1, WD) rounded up to a multiple of 4 (the radix-16 multiplier needs it): 16, 24,
40, 72 and 136 bits for W / W = 8 … 128.

**Cycle count.** Worst case L = 7 + M · c + 1:
- M is the number of multiplication rounds: Newton–Raphson 2·IT + 2, Goldschmidt IT + 2 (a parallel
  pair counts once).
- c is the cycles per multiplication: 3 for the tree, MW/4 + 3 for the sequential multiplier.
- The 7 are the fixed steps: accept, leading-zero count, normalise, table look-up, quotient scaling,
  remainder, final check.
- The last cycle is the one correction step; without it L − 1.

The formula matches every simulated and board-measured latency. A division by zero is handled at
accept and finishes in 1 cycle.

**Why the estimate never overshoots.** Every product is truncated, and both iterations approach 1/D
from below. q' is therefore never above the true quotient. The Python model confirms 0 overshoots in
6.3 M exhaustive and all random divisions. The RTL keeps the downward correction branch for safety,
but it never runs.

**Signed operation and RISC-V rules** follow the other dividers: a sign-magnitude wrapper (|a|, |b|,
conditional negation of q and r) around the unsigned core. The quotient truncates toward zero and the
remainder has the dividend's sign. b = 0 gives q = all ones and r = dividend (low WD bits);
MIN / −1 gives q = MIN and r = 0. The wrapper adds no cycles.

## 3. Method

| Stage | What is measured | How |
|---|---|---|
| Bit-accurate model (Python) | Guard bits, table, iteration count, correction steps | `scripts/mdiv_model.py`, the same arithmetic as the RTL. Exhaustive 8 / 8, 10 / 10, 12 / 8 and 8 / 12 (6.3 M divisions); random pairs up to 128 / 128 and mixed (`--check`) |
| Simulation (Questa) | Function, latency range, handshake | Self-checking testbench, based on the sequential dividers': single operations, back-to-back stream, random input gaps and output backpressure, reset mid-operation. Golden: SystemVerilog `/` and `%` plus the RISC-V special cases. 8 / 8 exhaustive, otherwise 81 corner pairs + 2,000 random (500 at 128 bit). Records min…max latency. A watchdog fails the run if an input waits more than 2 × MAX_LAT cycles |
| Analysis compile (Quartus) | Cost, worst-case timing | Analysis top with data registers, all ports virtual, scripted timing analysis (slow 85 °C) |
| Board bench (DE0-Nano) | Correctness, latency, throughput | The divider drives the shared bench directly at 50 MHz. FPGA cycle counters measure every latency and bursts of 256 divisions. Every result is checked against a Python model of the RISC-V rules |

**Time per division** = worst-case L / Fmax. These dividers handle one division at a time, so
throughput is its inverse.

## 4. Verification coverage

| Level | Configurations | Checks / results | Errors |
|---|---|---|---|
| Python model | 8 / 8 … 128 / 128, mixed, both algorithms | 6.3 M exhaustive + random pairs | 0 |
| Simulation | 88: ALGO × MULT_ARCH × WN, WD ∈ {8, 32, 64} × signed/unsigned (72), + 128-bit set with the sequential multiplier: ALGO × WN, WD ∈ {8, 128} × signed/unsigned (16) | 955,716 (8 / 8 exhaustive) | 0 |
| Mutation check (deliberately broken copies) | 2: correction step removed; Goldschmidt factor taken from the wrong product | — | 52 of 1,412 wrong; watchdog (the division never ends) |
| Board bench | 15 (both algorithms and multipliers, 8–128 bit, signed/unsigned, mixed widths) | 17,535 results | 0 |

## 5. Cost

![Logic elements vs operand width](figures/area_vs_width.svg)

**Table 1 — W / W post-fit cost (unsigned; analysis revision): LEs / registers.** 0 memory bits and
0 DSP blocks in every configuration.

| W | Newton–Raphson, tree | Goldschmidt, 2 trees | Newton–Raphson, sequential | Goldschmidt, 2 sequential |
|---|---|---|---|---|
| 8 | 940 / 197 | 1,428 / 258 | 588 / 218 | 738 / 299 |
| 16 | 2,059 / 326 | 3,359 / 419 | 991 / 356 | 1,230 / 478 |
| 32 | 5,214 / 583 | 9,162 / 740 | 1,663 / 630 | 2,052 / 833 |
| 64 | 15,854 / 1,096 | ≈ 29 k, does not fit (not compiled) | 3,148 / 1,176 | 3,924 / 1,540 |
| 128 | does not fit (not compiled) | does not fit | 6,061 / 2,266 | 7,620 / 2,951 |

- **With the tree, the multiplier is most of the divider.** Goldschmidt differs from Newton–Raphson
  by one more multiplier, so the difference estimates one tree:
  - 32 / 32: 9,162 − 5,214 ≈ 3.9 k LEs for a 40 × 40 Dadda tree. The rest of the divider is
    ≈ 1.3 k LEs.
  - The trees grow about as MW², so at 64 / 64 one 72 × 72 tree is ≈ 13–14 k LEs. That puts
    Goldschmidt with two trees at ≈ 29 k, more than the device's 22,320.
- **With the sequential multiplier, the divider's own datapath dominates.**
  - A 40-bit radix-16 multiplier is only ≈ 0.4 k LEs (32 / 32: 2,052 − 1,663).
  - The remaining ≈ 1.3 k LEs are the divider's own logic. That includes the registers for n, d, X, the
    estimate and the remainder, the leading-zero counter and shifters, the 256 × 11-bit table in
    LUTs, and the remainder and correction adders.
  - This fixed part alone is 5× the whole sequential restoring divider (260 LEs).
- **Width matters twice.** Wider operands need a wider multiplier (MW ≈ W + 6) and, every time the
  width doubles, one more iteration.

## 6. Worst-case timing

**Table 2 — Fmax, slow 85 °C (MHz).**

| W | Newton–Raphson, tree | Goldschmidt, 2 trees | Newton–Raphson, sequential | Goldschmidt, 2 sequential |
|---|---|---|---|---|
| 8 | 111.9 | 109.2 | 116.1 | 110.0 |
| 16 | 88.6 | 85.5 | 112.7 | 111.3 |
| 32 | 67.4 | 71.9 | 96.5 | 91.3 |
| 64 | 56.7 | — | 83.5 | 79.3 |
| 128 | — | — | 62.8 | 59.5 |

- **The multiplier is almost always the critical path.**
  - With the tree, the path runs from the multiplier's operand registers through the Dadda tree and
    its final adder to the product register (9–10 logic levels at 32–64 bit). The clock follows the
    stand-alone tree: the 32 / 32 divider (40 × 40 tree) runs at 67.4 MHz against 71.6 MHz for a
    32 × 32 tree; at 64 / 64 (72 × 72) it is 56.7 against 58.0 MHz.
  - With the sequential multiplier, the path is the radix-16 step inside it (5 levels). The
    stand-alone 32 × 32 radix-16 multiplier runs at 96.0 MHz.
- **The exceptions are the divider's own wide logic:**
  - 16 / 16, Newton–Raphson, sequential: the quotient-scaling shifter (from the shift amount to the
    estimate).
  - 8 / 128: the 128-bit leading-zero count (74.4 MHz, 19 levels).
  - 32 / 32 signed, Goldschmidt, sequential: a path from the divisor register into the quotient
    estimate, without a slowdown (96.3 MHz).

## 7. Latency

![Worst-case cycles per division vs operand width](figures/latency_vs_width.svg)

**Table 3 — worst-case latency L (cycles) · time per division at Fmax (ns).** The 16-bit sequential
values come from the cycle formula of Section 2; every other value was simulated, and the board
measured 15 configurations.

| W | IT | MW | Newton–Raphson, tree | Goldschmidt, 2 trees | Newton–Raphson, sequential | Goldschmidt, 2 sequential |
|---|---|---|---|---|---|---|
| 8 | 0 | 16 | 14 · 125 | 14 · 128 | 22 · 189 | 22 · 200 |
| 16 | 1 | 24 | 20 · 226 | 17 · 199 | 44 · 390 | 35 · 315 |
| 32 | 2 | 40 | 26 · 386 | 20 · 278 | 86 · 891 | 60 · 657 |
| 64 | 3 | 72 | 32 · 564 | 23 · — | 176 · 2,109 | 113 · 1,426 |
| 128 | 4 | 136 | — | — | 378 · 6,018 | 230 · 3,864 |

![Worst-case time per division vs operand width](figures/time_vs_width.svg)

- **With the tree, each doubling of W adds only 3–6 cycles** (one iteration = 2 multiplications for
  Newton–Raphson, 1 round for Goldschmidt, 3 cycles each). The clock falls with the tree's depth, so
  the time per division still grows: ×1.8, ×1.7 and ×1.5 per doubling for Newton–Raphson.
- **With the sequential multiplier, each multiplication takes MW/4 + 3 cycles.** The cycle count then
  grows faster than W: M · W/4 with M = 2·IT + 2 (Newton–Raphson) or IT + 2 (Goldschmidt).
- **Correction is rare.** The extra cycle occurred in 1–5.5 % of random divisions in the model
  (5.5 % at 16 / 16, 1.0 % at 128 / 128; 2.2 % exhaustive at 8 / 8), fewer at wider widths.

## 8. Newton–Raphson vs Goldschmidt

| | Tree, 32 / 32 | Tree, 16 / 16 | Sequential, 32 / 32 | Sequential, 64 / 64 | Sequential, 128 / 128 |
|---|---|---|---|---|---|
| Cycles (NR → GS) | 26 → 20 (−23 %) | 20 → 17 (−15 %) | 86 → 60 (−30 %) | 176 → 113 (−36 %) | 378 → 230 (−39 %) |
| Time per division | 386 → 278 ns (−28 %) | 226 → 199 ns (−12 %) | 891 → 657 ns (−26 %) | 2,109 → 1,426 ns (−32 %) | 6,018 → 3,864 ns (−36 %) |
| LEs | +76 % | +63 % | +23 % | +25 % | +26 % |
| Area × time (LE·µs) | 2,012 → 2,550 | 465 → 668 | 1,483 → **1,349** | 6,638 → **5,594** | 36,476 → **29,441** |

- **Goldschmidt removes the serial dependency.** A Newton–Raphson iteration needs D·X before it can
  compute X·(2 − D·X). Goldschmidt's N·F and D·F both use the same F, so two multipliers finish an
  iteration in one multiplication time. The saving grows with the number of iterations. At 8 bit
  (IT = 0) both do the same two multiplications, in 14 / 22 cycles.
- **Whether it pays depends on the multiplier.**
  - A second sequential multiplier is cheap (≈ 0.15–1.6 k LEs from 8 to 128 bit), so Goldschmidt has the better area ×
    time with the sequential multiplier at every width from 32 bit up.
  - A second tree almost doubles the area, so Newton–Raphson is the more efficient choice with trees.

## 9. Dadda tree vs sequential multiplier

| 32 / 32 | Newton–Raphson | Goldschmidt |
|---|---|---|
| Cycles (tree vs sequential) | 26 vs 86 (3.3×) | 20 vs 60 (3.0×) |
| Fmax | 67.4 vs 96.5 MHz | 71.9 vs 91.3 MHz |
| Time per division | 386 vs 891 ns (2.3×) | 278 vs 657 ns (2.4×) |
| LEs | 5,214 vs 1,663 (3.1×) | 9,162 vs 2,052 (4.5×) |

- **The tree finishes a multiplication in 3 cycles instead of MW/4 + 3** (13 at 32 bit, 37 at 128).
  The clock is 21–30 % lower.
- **Only the sequential multiplier reaches 128 bit.**
  - A 136 × 136 tree would need ≈ 50 k LEs, by the MW² growth (64 × 64 alone: 11,069 LEs).
  - At 64 bit the tree Newton–Raphson already uses 15,854 LEs, 71 % of the device.

## 10. Comparison with the other dividers

![Area vs time per division at 32 and 64 bit](figures/area_time_32_64.svg)

**Table 4 — worst-case time per division (ns at Fmax) and LEs, W / W unsigned.** Best
multiplicative divider by time at each width.

| W | Best multiplicative | Combinational | Sequential restoring | Pipelined array, k = 1 (latency) |
|---|---|---|---|---|
| 8 | 125 ns · 940 LEs (NR tree) | 16.2 ns · 86 | 32.5 ns · 73 | 43.9 ns · 244 |
| 16 | 199 ns · 3,359 (GS trees) | 40.2 · 316 | 72.4 · 131 | 103.4 · 676 |
| 32 | 278 ns · 9,162 (GS trees) | 105.7 · 1,126 | 164.4 · 260 | 248.9 · 1,940 |
| 64 | 564 ns · 15,854 (NR tree) | 301.2 · 4,311 | 472.5 · 496 | 617.7 · 6,844 |
| 128 | 3,864 ns · 7,620 (GS sequential) | not compiled | 1,490.6 · 1,018 | — |

- **On this device the multiplicative dividers lose on time and on area at every width.**
  - At 32 / 32 they take 1.7× (Goldschmidt with trees) to 5.4× (Newton–Raphson, sequential) the
    sequential restoring divider's time, at 6–35× its LEs.
  - Area × time is 1,349–2,550 LE·µs against 43 for the sequential restoring divider and 119 for the
    combinational one.
  - The pipelined array divider delivers one result per clock (136.6 M div/s at 32 / 32). The fastest
    multiplicative divider manages 3.6 M div/s.
- **The trend is right, but the crossover lies beyond this device.**
  - Against the sequential restoring divider, Newton–Raphson with a tree goes from 3.9× slower at
    8 bit to 3.1×, 2.3× and 1.2× at 16, 32 and 64 bit. The cycle count grows with log₂ W, the
    restoring divider's with W.
  - The tree needed to go further no longer fits (64 / 64 already uses 71 % of the LEs).
  - With the sequential multiplier the ratio only falls from 5.8× to 4.0× (Newton–Raphson) and 6.2×
    to 2.6× (Goldschmidt) at 8 → 128 bit. Each sequential multiplication costs W/4 cycles, and there
    are several per division.
- **At the board's fixed 50 MHz clock the cycle advantage is visible.** The tree versions need
  fewer cycles than the restoring divider (about half at 64 bit):
  - 64 / 64: Newton–Raphson 32 cycles = 640 ns, against 65 cycles = 1.30 µs.
  - 32 / 32: Goldschmidt 20 cycles = 400 ns, against 660 ns.

  The combinational divider is still faster there (32 / 32 at 160 ns, 64 / 64 at 400 ns).
- **Why processors still use this method:** it needs a fast multiplier, not a fast subtractor.
  - With hard multiplier blocks (excluded here by the project's no-`*` rule), the 40 × 40 and
    72 × 72 products would take a few DSP blocks instead of 4–13 k LEs, and run at a higher clock.
  - In a CPU the multiplier already exists for MUL, so the divider costs only its ≈ 1.3 k LE control
    and datapath.

## 11. Signed operation and mixed widths

| Configuration | LEs | Fmax | Cycles | Note |
|---|---|---|---|---|
| 32 / 32 NR tree, unsigned → signed | 5,214 → 5,308 (+1.8 %) | 67.4 → 69.3 MHz | 26 → 26 | Path stays in the tree |
| 32 / 32 GS sequential, unsigned → signed | 2,052 → 2,135 (+4.0 %) | 91.3 → 96.3 MHz | 60 → 60 | Path moves to the divisor → estimate logic |
| 8 / 128, NR sequential | 3,288 | 74.4 MHz | 78 | Wide divisor: MW = 128; 128-bit leading-zero count is critical |
| 128 / 8, NR sequential | 3,864 | 63.2 MHz | 378 | Wide dividend: 4 iterations, MW = 136 (same cycles as 128 / 128) |
| 128 / 128, NR sequential (reference) | 6,061 | 62.8 MHz | 378 | |

- **Signed costs 2–4 % LEs and no cycles.** The sign handling sits around the core: |a| and |b| on
  entry, the conditional negation of q and r on exit.
- **The dividend width sets the work** (fraction bits F = WN + 4, the iteration count, the multiplier
  width). The divisor width only matters through the multiplier width and the normalisation logic.
  A narrow dividend with a wide divisor (8 / 128) still needs a 128-bit multiplier, because q'·d must
  be computed for the remainder.

## 12. On-board results (50 MHz)

**Table 5 — measured on the DE0-Nano.** Every configuration: 145 single operations (81 corner pairs
+ 64 random) and 4 bursts of 256 divisions, 1,169 results, 0 errors.

| Configuration | Latency (cycles: no / one correction; b = 0: 1) | Burst of 256: cycles per division | Throughput | Board LEs | Memory bits | Worst slack |
|---|---|---|---|---|---|---|
| 8 / 8 s, NR tree | 13 / 14 | 12.2 | 4.09 M div/s | 2,253 | 20,480 | 0.158 ns |
| 8 / 8 u, GS sequential | 21 / 22 | 19.5 | 2.57 M div/s | 2,044 | 20,480 | 0.150 ns |
| 16 / 16 u, NR tree | 19 / 20 | 18.1 | 2.77 M div/s | 3,388 | 24,576 | 0.166 ns |
| 16 / 16 s, GS trees | 16 / 17 | 15.4 | 3.25 M div/s | 4,754 | 24,576 | 0.107 ns |
| 32 / 32 u, NR tree | 25 / 26 | 23.8 | 2.10 M div/s | 6,573 | 32,768 | 0.115 ns |
| 32 / 32 u, GS trees | 19 / 20 | 18.1 | 2.76 M div/s | 10,548 | 32,768 | 0.152 ns |
| 32 / 32 s, NR sequential | 85 / 86 | 81.5 | 0.61 M div/s | 3,145 | 32,768 | 0.180 ns |
| 32 / 32 u, GS sequential | 59 / 60 | 55.9 | 0.89 M div/s | 3,421 | 32,768 | 0.128 ns |
| 64 / 64 u, NR tree | 31 / 32 | 29.8 | 1.68 M div/s | 17,310 | 65,536 | 0.159 ns |
| 64 / 64 s, NR sequential | 175 / 176 | 167.6 | 0.30 M div/s | 4,834 | 65,536 | 0.178 ns |
| 64 / 64 u, GS sequential | 112 / 113 | 107.3 | 0.47 M div/s | 5,371 | 65,536 | 0.186 ns |
| 128 / 128 u, NR sequential | 377 / 378 | 362.4 | 0.14 M div/s | 7,893 | 131,072 | 0.159 ns |
| 128 / 128 s, GS sequential | 229 / 230 | 219.3 | 0.23 M div/s | 9,902 | 131,072 | 0.102 ns |
| 8 / 128 u, NR sequential | 77 / 78 | 73.8 | 0.68 M div/s | 5,131 | 100,352 | 0.173 ns |
| 128 / 8 u, NR sequential | 377 / 378 | 353.7 | 0.14 M div/s | 5,717 | 100,352 | 0.153 ns |

- **The measured latencies are exactly the three expected values** (1, L − 1, L), and the worst case
  equals the simulated one in every configuration.
- **Burst averages are below L − 1** because each burst contains divisions by zero, which take 1 cycle.
  The first burst includes the 81 corner pairs (9 with b = 0), and random divisors include zeros,
  more often when they are narrow.
- The 64 / 64 tree design uses 17,310 of 22,320 LEs (78 %) together with the bench.
- Board memory bits are the bench's vector RAMs. The dividers themselves use none.

## 13. Figures of merit — comparison baseline

W / W, unsigned. Goldschmidt with the sequential multiplier has the best area × time among the
multiplicative dividers from 32 bit up; Newton–Raphson with the tree has the best time where
Goldschmidt with trees does not fit.

| W | Design | LEs | Fmax | Worst-case latency | Time per division | Area × time |
|---|---|---|---|---|---|---|
| 8 | NR sequential | 588 | 116.1 MHz | 22 cycles | 189 ns | 111 LE·µs |
| 16 | NR sequential (GS sequential ties: 1,230 LEs, 315 ns, 387) | 991 | 112.7 MHz | 44 cycles | 390 ns | 387 |
| 32 | GS sequential | 2,052 | 91.3 MHz | 60 cycles | 657 ns | 1,349 |
| 32 | GS trees (fastest) | 9,162 | 71.9 MHz | 20 cycles | 278 ns | 2,550 |
| 64 | GS sequential | 3,924 | 79.3 MHz | 113 cycles | 1,426 ns | 5,594 |
| 64 | NR tree (fastest) | 15,854 | 56.7 MHz | 32 cycles | 564 ns | 8,948 |
| 128 | GS sequential | 7,620 | 59.5 MHz | 230 cycles | 3,864 ns | 29,441 |

## 14. Conclusions

1. **Newton–Raphson and Goldschmidt division work exactly with a small table, a few iterations and at
   most one correction step.**
   - The table has 256 entries (≈ 9 correct bits); the number of iterations grows with log₂ of the
     width.
   - Four guard bits keep the estimate within one of the quotient, never above it.
2. **Their cycle count grows only with log₂ W:** 14–32 cycles from 8 to 64 bit with a tree
   multiplier, about half the sequential restoring divider's cycles at 32–64 bit.
3. **Built from LUTs, they are the largest and slowest dividers of the project.** Each division needs
   2–11 full-width multiplications, and a fabric multiplier costs ≈ MW² logic (tree) or ≈ MW/4
   cycles (sequential). The method's advantage over the sequential restoring divider shrinks with
   width (3.9× → 1.2× slower from 8 to 64 bit) but does not reach a crossover before the tree
   multiplier stops fitting.
4. **Goldschmidt trades area for 15–39 % fewer cycles** by running the two products of an iteration
   in parallel. This is a good trade with the sequential multiplier (best area × time from 32 bit up)
   and a poor one with trees (a second tree almost doubles the area).
5. **The multiplier, not the division algorithm, decides speed and cost.** Trees are 2.3–2.4×
   faster per division and 3–4.5× larger. Only the sequential multiplier reaches 128 bit.
6. Reusing the multiplier-phase RTL unchanged behind a start/done unit made both multiplier choices a
   single parameter.

## 15. Limitations

- **No hard multipliers.** The project rule forbids `*` in DUT RTL. With the device's 66 18 × 18
  blocks the conclusions on cost and speed would change; that case was not measured.
- **Not compiled:**
  - Goldschmidt with trees at 64 / 64 (≈ 29 k LEs estimated) and any tree at 128 bit; 64-bit
    Goldschmidt with trees was simulated only (23 cycles).
  - Signed costs at 32 / 32 only.
- **Formula-only latencies:** the 16-bit sequential-multiplier latencies (44 / 35 cycles) come from
  the formula, which matches every simulated and measured configuration.
- **Table and correction not optimised:**
  - The table size (P = 8) was not varied. Saving one iteration needs ≈ 17 correct bits from the
    table: P = 16, 64 Ki entries of ≈ 18 bits (1.2 Mbit), twice the device's 608 kbit of M9K
    memory. Smaller tables in between save no iteration.
  - The downward correction branch is never used and could be removed.
- **Not delay-probed:** all timing is worst-case STA (slow 85 °C).
- **Board coverage:** board tests use 1,169 results per configuration. Correctness over the full space
  rests on simulation (exhaustive at 8 / 8) and on the exhaustive model runs.

## 16. Data sources and reproduction

| Result | File |
|---|---|
| Bit-accurate model and its checks | `../scripts/mdiv_model.py` |
| Simulation summary | `../results/sim_summary.csv` |
| Cost/timing sweep (21 configurations) | `../results/quartus_sweep.csv`, `../results/reports/` |
| Board builds (cost, slack) | `../results/board_builds.csv` |
| Board latency/throughput | `../results/board_results.csv`, `../results/board/*.json` |
| Other dividers | `../../shift_and_substract_core/results/`, `../../sequential_divider/results/`, `../../array_divider/results/` |
| Stand-alone multipliers | `../../../multiplier/tree_multiplier/results/`, `../../../multiplier/sequential_multiplier/results/` |

```bash
python divider/multiplicative_divider/scripts/mdiv_model.py --check   # model self-check
python common/scripts/run_questa.py divider/multiplicative_divider/sim
/d/Quartus_Prime_Lite/quartus/bin64/quartus_sh -t divider/multiplicative_divider/scripts/setup_project.tcl
python common/scripts/quartus_sweep.py divider/multiplicative_divider       # fast_sta set in sweep.json
python common/scripts/build_board.py divider/multiplicative_divider
python common/host/bench.py divider/multiplicative_divider
python divider/multiplicative_divider/report/make_figures.py               # regenerate the figures
```
