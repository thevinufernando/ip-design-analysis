# Sequential Dividers (Restoring, Non-restoring, Radix 2^k) — Evaluation Report

**Project:** `divider/sequential_divider` · **Device:** Cyclone IV E EP4CE22F17C6N (DE0-Nano) ·
**Tools:** Quartus Prime Lite 25.1std, Questa Altera Starter 2025.2 · **Data:** `../results/` ·
**Compared with:** [combinational shift-and-subtract divider](../../shift_and_substract_core/report/REPORT.md) ·
[sequential multipliers](../../../multiplier/sequential_multiplier/report/REPORT.md)

## 1. Summary

Three sequential dividers were built and evaluated: restoring (v1), non-restoring (v2) and a
radix-2^k design that retires k quotient bits per cycle with k chained non-restoring steps (v3,
k = 1, 2, 4, 8). All are correct in every configuration tested (108 simulation configurations,
1,022,064 checks, 17,535 hardware results, 0 errors), including the RISC-V special cases, and their
measured cycle counts match the design equations exactly.

| Finding | Evidence |
|---|---|
| **Sequential dividers are 4–9× smaller than the combinational divider at 32–64 bit** and run at 87–277 MHz instead of 3–62 MHz | 32 / 32: 260 LEs at 200.8 MHz (restoring) vs 1,126 LEs at 9.46 MHz |
| **On this FPGA, restoring beats non-restoring** — smaller and faster at every width | 32 / 32: 260 vs 316 LEs, 200.8 vs 160.7 MHz; the restore multiplexer is free (register synchronous load) |
| **Restoring has the best area × time from 16 bit up** | 32 / 32: 42.7 k LE·ns vs 66.9 k (non-restoring), 69–146 k (radix), 119 k (combinational) |
| **Radix 2^k cuts cycles, not time**: at each design's own Fmax a division takes about as long | 32 / 32: 164 ns (restoring) vs 168 ns (k = 4) vs 193 ns (k = 8), for 2–3× the area |
| **On a fixed 50 MHz clock radix does pay off** | 32 / 32 on the board: 33 cycles (restoring) vs 10 cycles (k = 4) = 660 vs 200 ns |
| **Dividend width sets the cycles, divisor width sets the clock** — there is no operand swap for division | 128 / 16: 130 cycles at 200 MHz; 16 / 128: 18 cycles at 79 MHz |
| **Signed costs few LEs but up to 23 % Fmax** | Negation adders pack into the data-register LEs (+22 to +52 LEs at 32 / 32); non-restoring's divisor-zero test sits behind the \|b\| negation |

## 2. Designs under test

| VARIANT | Design | RTL | Cycles per division (L = II) | Datapath per cycle |
|---|---|---|---|---|
| 1 | Restoring | `rtl/v1_restoring/seq_div_restoring.sv` | WN + 1 | One (WD+1)-bit subtractor; keep the difference or "restore" the old remainder |
| 2 | Non-restoring | `rtl/v2_nonrestoring/seq_div_nonrestoring.sv` | WN + 2 | One add/subtract unit (add D when the remainder is negative, subtract otherwise); one extra cycle corrects a negative final remainder with a separate adder |
| 3 | Radix 2^k | `rtl/v3_radix/seq_div_radix.sv` | ⌈WN / k⌉ + 2 | k non-restoring steps chained in one cycle (`BITS_PER_CYCLE` = k = 1, 2, 4, 8) + the correction adder |

All three use the same registers: a partial remainder `R`, a combined dividend/quotient shift
register `Q` (each cycle the next dividend bits leave its top and the new quotient bits enter its
bottom) and a divisor register `D`, plus a counter and a "last iteration" flag computed one cycle
early, with the standard valid/ready handshake.

The family top `rtl/seq_div.sv` selects the variant and adds signed operation by sign-magnitude
with the RISC-V / C rules of the combinational divider: |a| and |b| are loaded on accept, the result
signs are registered at that moment, and the outputs are the core's registers negated when needed.
Signed operation therefore adds no cycles. Divide by zero gives q = all ones and r = dividend (low WD
bits); MIN / −1 gives q = MIN, r = 0. In the non-restoring designs a registered "divisor is zero"
flag forces the quotient bits to 1, because with d = 0 a dividend bit can reach the remainder's sign
bit when WN > WD.

**Analysis top.** `rtl/sequential_divider.sv` places `seq_div` between data registers (as the
combinational divider's analysis top does), so the signed wrapper's negations are register to
register and appear in Fmax. These 2·(WN + WD) data registers are included in every LE count below.

## 3. Method

| Stage | What is measured | How |
|---|---|---|
| Simulation (Questa) | Function, exact latency and initiation interval, handshake | Self-checking testbench: single operations (latency), back-to-back stream (II), random gaps and backpressure (results in order, outputs stable while not accepted), reset in mid-operation. Golden model: SystemVerilog `/` and `%` on 130-bit signed values plus the RISC-V special cases. 8 / 8 exhaustive; otherwise 81 corner pairs + 2,000 random pairs with random bit lengths (and signs) |
| Analysis compile (Quartus) | Cost and worst-case timing | Analysis top, all ports virtual; LEs from the fitter, Fmax from the scripted Timing Analyzer run (slow 85 °C) |
| Board bench (DE0-Nano) | Correctness and cycle counts on silicon | The divider drives the shared on-chip bench directly through its handshake at 50 MHz; FPGA cycle counters measure L, II and bursts of 256 back-to-back divisions; every result is checked against a Python model of the RISC-V division rules |

**Time per division** is L / Fmax (all cycles from accept to result, including the load and
correction cycles, at the design's own worst-case clock). **Area–delay product** = LEs × time per
division. **Throughput per area** = Fmax / L per 1,000 LEs.

## 4. Verification coverage

| Level | Configurations | Checks / results | Errors |
|---|---|---|---|
| Simulation, restoring and non-restoring | 36 (2 variants × 9 width pairs WN, WD ∈ {8, 32, 128} × signed/unsigned) | — | 0 |
| Simulation, radix 2^k | 72 (k = 1, 2, 4, 8 × WN ∈ {8, 64, 128} × WD ∈ {8, 32, 128} × signed/unsigned) | — | 0 |
| **Simulation total** | **108** | **1,022,064** (8 / 8 exhaustive, all 65,536 pairs) | **0** |
| Board bench | 15 (all three variants, 8–128 bit, signed/unsigned, mixed widths) | 17,535 results | 0 |

Two defects were caught during development and are worth recording:

- **A width trap in the radix steps.** The carry-in was first written as `(W)'(~sign)`. A size cast
  makes its operand context-determined, so the 1-bit sign was widened to W bits *before* the
  inversion and the carry-in became −1 instead of +1. Every radix configuration failed in the first
  simulation; the steps now use a separate 1-bit signal.
- **Non-restoring divide by zero.** Without the "divisor is zero" flag, a 64 / 16 test fails on 72
  divide-by-zero results (confirmed by simulating the design with the flag removed).

## 5. Cost

![Logic elements vs operand width](figures/area_vs_width.svg)

**Table 1 — W / W post-fit LEs (unsigned; analysis revision, incl. 4W data registers).** Registers
in brackets.

| W | Restoring | Non-restoring | Radix k = 2 | Radix k = 4 | Radix k = 8 | Combinational |
|---|---|---|---|---|---|---|
| 8 | **73** (63) | 89 (66) | 117 (65) | 141 (63) | 212 (64) | 86 (32) |
| 16 | **131** (120) | 160 (123) | 192 (122) | 257 (121) | 397 (119) | 316 (64) |
| 32 | **260** (233) | 316 (236) | 369 (235) | 513 (234) | 760 (233) | 1,126 (128) |
| 64 | **496** (458) | 580 (461) | 716 (460) | 954 (459) | 1,474 (458) | 4,311 (256) |
| 128 | **1,018** (907) | 1,174 (910) | 1,385 (909) | 1,876 (908) | 2,934 (907) | 17,022 (synthesis est.) |

- **Registers dominate.** About 7W registers (4W data registers of the analysis top, 3W for `R`,
  `Q`, `D`, plus control) against about 8W LEs in total for the restoring divider: its whole
  datapath is one (W+1)-bit subtractor (37 arithmetic-mode LEs at 32 / 32).
- **Adders are counted exactly by the arithmetic-mode LEs**: non-restoring needs two (iteration +
  correction: 69 at 32 / 32), radix k needs k + 1 (k = 2, 4, 8: 98, 164, 296 at 32 / 32).
- **Each extra radix step costs ≈ 2W LEs** (an adder plus the logic around it): 32 / 32 grows from
  316 (k = 1) to 760 LEs (k = 8).
- **Radix k = 1 is the non-restoring divider**: identical LEs and Fmax (316 LEs, 160.67 MHz).
- **The combinational divider grows ≈ W²** and is 4.3× (32 bit) to 8.7× (64 bit) larger than the
  restoring divider; at 128 / 128 its fit could not be completed.

## 6. Worst-case timing

![Fmax vs operand width](figures/fmax_vs_width.svg)

**Table 2 — Fmax, slow 85 °C corner (MHz).**

| W | Restoring | Non-restoring | Radix k = 2 | Radix k = 4 | Radix k = 8 | Combinational |
|---|---|---|---|---|---|---|
| 8 | **276.7** | 194.4 | 135.0 | 83.1 | 51.3 | 61.6 |
| 16 | **235.0** | 204.4 | 128.3 | 74.9 | 41.3 | 24.9 |
| 32 | **200.8** | 160.7 | 96.1 | 59.7 | 31.2 | 9.46 |
| 64 | **137.6** | 129.3 | 71.5 | 40.3 | 20.5 | 3.32 |
| 128 | **86.5** | 81.6 | 49.1 | 24.3 | 12.3 | — |

- **One iteration per cycle**: the critical path is a single subtractor (restoring: 2 logic
  levels, from the dividend bit through the carry chain into the remainder register) or a single
  add/subtract unit (non-restoring: 4 levels). Fmax falls with W only because the carry chain gets
  longer (restoring: 3.5 ns at 8 bit, 11.5 ns at 128 bit).
- **Radix 2^k multiplies the path by about k**: at 32 / 32 the data path grows from 6.2 ns (k = 1)
  to 10.3, 16.7 and 32.0 ns (k = 2, 4, 8), about 4 ns per extra chained step, because each step's
  add/subtract choice waits for the sign at the end of the previous step's carry chain.
- **50 MHz on the board** rules out k = 8 at every width (8 / 8 reaches 51.3 MHz in the analysis
  compile but missed 50 MHz in its board build), k = 4 beyond 32 bit and k = 2 at 128 bit.

## 7. Restoring vs non-restoring on an FPGA

The textbook argument for non-restoring division is that it removes the multiplexer that
"restores" the remainder after a failed subtraction. On Cyclone IV the result is the opposite:

| 32 / 32, unsigned | Restoring | Non-restoring |
|---|---|---|
| LEs (arithmetic-mode) | **260** (37) | 316 (69) |
| Fmax | **200.8 MHz** | 160.7 MHz |
| Critical path | 4.9 ns, 2 levels | 6.2 ns, 4 levels |
| Cycles per division | **33** | 34 |
| Time per division | **164 ns** | 212 ns |

- **The restore multiplexer is free.** Every Cyclone IV logic-element register has a synchronous
  load input, with one select signal shared by its block of logic elements. "Keep the difference or
  keep the old remainder" is exactly such a choice, with one select for every bit: the subtractor's
  borrow. Quartus maps it onto the registers, so restoring costs one subtractor and nothing else.
- **Non-restoring pays elsewhere**: a second adder for the final correction, a three-way choice
  into the remainder register (load, iteration, correction) and one more cycle.
- The non-restoring idea still matters as the building block of the radix design, where k steps
  must be chained without waiting for a multiplexer between them, and in custom silicon, where
  multiplexers are not free.

## 8. Latency, throughput and the radix design space

![Area vs time per division](figures/area_latency_tradeoff.svg)

**Table 3 — time per division at Fmax (ns, = L / Fmax) and area–delay product (k LE·ns).**

| W | Restoring | Non-restoring | Radix k = 2 | Radix k = 4 | Radix k = 8 | Combinational |
|---|---|---|---|---|---|---|
| 8 | 32.5 ns · 2.4 k | 51.4 · 4.6 | 44.4 · 5.2 | 48.1 · 6.8 | 58.5 · 12.4 | **16.2 · 1.4** |
| 16 | 72.4 · **9.5** | 88.1 · 14.1 | 77.9 · 15.0 | 80.1 · 20.6 | 96.9 · 38.5 | **40.2** · 12.7 |
| 32 | 164.4 · **42.7** | 211.6 · 66.9 | 187.3 · 69.1 | 167.6 · 86.0 | 192.6 · 146.3 | **105.7** · 119.0 |
| 64 | 472.5 · **234.4** | 510.3 · 296.0 | 475.3 · 340.3 | 447.1 · 426.5 | 488.8 · 720.4 | **301.2** · 1,298.5 |
| 128 | 1,490.6 · **1,517.5** | 1,592.6 · 1,869.7 | **1,343.1** · 1,860.2 | 1,399.8 · 2,625.9 | 1,468.2 · 4,307.7 | — |

- **More bits per cycle does not make a division faster at the design's own clock.** k steps per
  cycle divide the cycle count by k but multiply the clock period by almost k: from 16 bit on the
  times of all sequential variants lie within ±15 % of each other (±29 % at 8 bit), while the area
  grows up to 3×.
- **Restoring has the lowest area–delay product from 16 bit up**; at 8 bit the small combinational
  divider is better still.
- **The radix designs win only on a fixed clock**, which is how they are used on the board: at
  50 MHz the cycle count is what counts (Section 12).

## 9. Sequential vs combinational

![Throughput per area vs width](figures/efficiency_vs_width.svg)

**Table 4 — restoring (best sequential) against the combinational divider (W / W, unsigned).**

| W | Restoring LEs | Combinational LEs | Area ratio | Restoring time | Combinational time | Time ratio | Restoring throughput / kLE | Combinational throughput / kLE |
|---|---|---|---|---|---|---|---|---|
| 8 | 73 | 86 | 1.2× | 32.5 ns | 16.2 ns | 2.0× slower | 421 | **716** |
| 16 | 131 | 316 | 2.4× | 72.4 ns | 40.2 ns | 1.8× slower | **106** | 79 |
| 32 | 260 | 1,126 | 4.3× | 164.4 ns | 105.7 ns | 1.6× slower | **23.4** | 8.4 |
| 64 | 496 | 4,311 | 8.7× | 472.5 ns | 301.2 ns | 1.6× slower | **4.27** | 0.77 |
| 128 | 1,018 | 17,022 (est.) | ≈ 17× | 1,490.6 ns | — | — | **0.66** | — |

Throughput per area in million divisions / s per 1,000 LEs at Fmax.

The sequential restoring divider is only 1.6–2.0× slower per division than the fully unrolled
array, because the array's stages cannot overlap (each waits for the previous borrow), while it is
up to 9× smaller. From 16 bit on it delivers more divisions per second per logic element, and
3–6× more at 32–64 bit. (For comparison, the sequential multiplier v2 needs 115 LEs at 219.7 MHz
for 32 × 32 without data registers; the restoring divider's iteration is just as cheap.)

## 10. Signed operation

**Table 5 — 32 / 32, signed vs unsigned (analysis revision).**

| Design | LEs unsigned → signed | Arithmetic-mode LEs | Fmax unsigned → signed | Critical path when signed |
|---|---|---|---|---|
| Restoring | 260 → 282 (+8.5 %) | 37 → 161 | 200.8 → 173.8 MHz (−13.4 %) | Iteration path (5.7 ns, 1 level, longer routing) |
| Non-restoring | 316 → 368 (+16.5 %) | 69 → 193 | 160.7 → 123.7 MHz (−23.0 %) | b register → \|b\| negation → divisor-zero test (8.0 ns, 8 levels) |
| Radix k = 4 | 513 → 548 (+6.8 %) | 164 → 288 | 59.7 → 56.2 MHz (−5.7 %) | Iteration path |

- **The four negations (|a|, |b|, ±q, ±r) add ≈ 124 adder cells** in every variant, but the LE count
  rises by only 22–52: the adders pack into logic elements that previously held only the analysis
  top's data registers.
- **Non-restoring loses most Fmax** because its divisor-zero flag is computed from |b|, behind the
  negation adder. Testing the raw divisor instead (b = 0 exactly when |b| = 0) would remove that
  path; it was not changed after testing and is noted as an improvement.
- Signed operation adds **no cycles**: the negations happen on the operands at accept and on the
  outputs.

## 11. Mixed widths

**Table 6 — unequal operand widths (analysis compile, unsigned).**

| Dividend / divisor | Design | LEs | Fmax | Cycles | Time per division |
|---|---|---|---|---|---|
| 128 / 16 | Non-restoring | 505 | 200.2 MHz | 130 | 649 ns |
| 16 / 128 | Non-restoring | 818 | 78.8 MHz | 18 | 228 ns |
| 128 / 128 | Non-restoring | 1,174 | 81.6 MHz | 130 | 1,593 ns |
| 64 / 16 | Radix k = 4 | 411 | 73.2 MHz | 18 | 246 ns |

- **The dividend width sets the number of cycles; the divisor width sets the clock** (the adder is
  WD + 1 bits wide). A wide dividend with a narrow divisor runs at full speed for many cycles; a
  narrow dividend with a wide divisor needs few cycles at a slow clock.
- Unlike multiplication, division is not commutative: there is **no operand swap** to choose the
  cheaper orientation.

## 12. On-board results (50 MHz)

**Table 7 — measured on the DE0-Nano.** Every configuration: 145 single operations (81 corner pairs
+ 64 random) and 4 bursts of 256 back-to-back divisions, 1,169 results, 0 errors.

| Configuration | Latency L | II | Burst of 256 (cycles) | Throughput | Board LEs | Worst slack |
|---|---|---|---|---|---|---|
| Restoring 8 / 8 u | 9 cyc = 180 ns | 9 | 2,305 | 5.56 M div/s | 1,356 | 0.146 ns |
| Restoring 32 / 32 s | 33 cyc = 660 ns | 33 | 8,449 | 1.52 M div/s | 1,684 | 0.154 ns |
| Restoring 64 / 64 u | 65 cyc = 1.30 µs | 65 | 16,641 | 0.77 M div/s | 1,919 | 0.172 ns |
| Restoring 128 / 128 u | 129 cyc = 2.58 µs | 129 | 33,025 | 0.39 M div/s | 2,697 | 0.146 ns |
| Non-restoring 8 / 8 s | 10 cyc = 200 ns | 10 | 2,561 | 5.00 M div/s | 1,410 | 0.106 ns |
| Non-restoring 32 / 32 u | 34 cyc = 680 ns | 34 | 8,705 | 1.47 M div/s | 1,634 | 0.109 ns |
| Non-restoring 64 / 64 s | 66 cyc = 1.32 µs | 66 | 16,897 | 0.76 M div/s | 2,320 | 0.183 ns |
| Non-restoring 128 / 128 u | 130 cyc = 2.60 µs | 130 | 33,281 | 0.38 M div/s | 2,992 | 0.118 ns |
| Non-restoring 128 / 16 u | 130 cyc = 2.60 µs | 130 | 33,281 | 0.38 M div/s | 2,239 | 0.147 ns |
| Non-restoring 16 / 128 u | 18 cyc = 360 ns | 18 | 4,609 | 2.78 M div/s | 2,687 | 0.123 ns |
| Radix k = 2, 32 / 32 u | 18 cyc = 360 ns | 18 | 4,609 | 2.78 M div/s | 1,702 | 0.110 ns |
| Radix k = 2, 64 / 64 s | 34 cyc = 680 ns | 34 | 8,705 | 1.47 M div/s | 2,443 | 0.166 ns |
| Radix k = 4, 16 / 16 u | 6 cyc = 120 ns | 6 | 1,537 | 8.33 M div/s | 1,565 | 0.147 ns |
| Radix k = 4, 32 / 32 s | 10 cyc = 200 ns | 10 | 2,561 | 5.00 M div/s | 1,964 | 0.127 ns |
| Radix k = 4, 64 / 16 u | 18 cyc = 360 ns | 18 | 4,609 | 2.78 M div/s | 1,850 | 0.149 ns |

- Measured cycle counts equal the design equations **exactly** in every run: L = II as listed and
  BURST_CYC = (N−1)·II + L + 1 (e.g. restoring 128 / 128: 255·129 + 129 + 1 = 33,025).
- On the fixed board clock, radix 2^k is the way to shorten a division: 32 / 32 drops from 33
  cycles (660 ns) to 18 (k = 2) and 10 (k = 4, 200 ns).
- The radix k = 8, 8 / 8 build missed 50 MHz on the board (worst slack −0.464 ns; 51.3 MHz in the
  analysis compile) and was not tested.

## 13. Figures of merit — comparison baseline

Reference values for later dividers (W / W, unsigned, restoring = best sequential area–delay).

| W | LEs | Fmax | Cycles | Time per division | Area–delay | Throughput / area |
|---|---|---|---|---|---|---|
| 8 | 73 | 276.7 MHz | 9 | 32.5 ns | 2.4 k LE·ns | 421 M div/s per kLE |
| 16 | 131 | 235.0 MHz | 17 | 72.4 ns | 9.5 k | 106 |
| 32 | 260 | 200.8 MHz | 33 | 164.4 ns | 42.7 k | 23.4 |
| 64 | 496 | 137.6 MHz | 65 | 472.5 ns | 234 k | 4.27 |
| 128 | 1,018 | 86.5 MHz | 129 | 1,490.6 ns | 1.52 M | 0.66 |

A faster divider has to beat ≈ 5 ns per quotient bit (restoring, 32 bit: 164 ns for 32 bits) without
growing the area by more than it gains: the target for SRT and other redundant-remainder dividers, which remove the
carry chain from the iteration.

## 14. Conclusions

1. A sequential divider reuses one stage of the combinational array: at 32–64 bit **4–9× less area
   and a 20–40× faster clock**, for a division only 1.6× slower (2.0× at 8 bit); from 16 bit on it
   is the most efficient divider built so far.
2. **Restoring is the best sequential divider on this FPGA**: the restore multiplexer maps onto the
   registers' synchronous load, so it is smaller and faster than non-restoring at every width.
3. **Radix 2^k reduces cycles, not time**: k chained steps lengthen the clock period almost k-fold.
   It is the right choice only when the clock is fixed (as on the 50 MHz board), and it is limited
   by that clock (k = 4 up to 32 bit, k = 2 up to 64 bit).
4. **Dividend width sets the cycles and divisor width the clock**; there is no operand swap.
5. Signed operation adds no cycles and few LEs, but it can cost Fmax when a test depends on a
   negated operand (non-restoring: −23 %).

## 15. Limitations

- All timing is worst-case STA (slow 85 °C); sequential designs were not delay-probed (the probe
  measures combinational paths).
- Signed costs were compiled at 32 / 32 only; mixed widths at four configurations.
- Board tests use 1,169 results per configuration; correctness over the full space rests on
  simulation (exhaustive at 8 / 8).
- LE counts include the analysis top's data registers (4W at W / W); the sequential multiplier
  report counts its designs without them.
- The non-restoring divisor-zero improvement (Section 10) was identified but not implemented.

## 16. Data sources and reproduction

| Result | File |
|---|---|
| Simulation summary | `../results/sim_summary.csv` |
| Cost/timing sweep (32 configurations) | `../results/quartus_sweep.csv` |
| Board builds (cost, slack) | `../results/board_builds.csv` |
| Board latency/throughput | `../results/board_results.csv`, `../results/board/*.json` |
| Combinational divider reference | `../../shift_and_substract_core/results/quartus_sweep.csv` |

```bash
python common/scripts/run_questa.py divider/sequential_divider/sim
/d/Quartus_Prime_Lite/quartus/bin64/quartus_sh -t divider/sequential_divider/scripts/setup_project.tcl
python common/scripts/quartus_sweep.py divider/sequential_divider          # fast_sta set in sweep.json
python common/scripts/build_board.py divider/sequential_divider
python common/host/bench.py divider/sequential_divider
python divider/sequential_divider/report/make_figures.py                  # regenerate the figures
```
