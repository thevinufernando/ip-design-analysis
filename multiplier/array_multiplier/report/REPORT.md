# Array (Carry-Save) Multiplier — Evaluation Report

**Project:** `multiplier/array_multiplier` · **Device:** Cyclone IV E EP4CE22F17C6N (DE0-Nano) ·
**Tools:** Quartus Prime Lite 25.1std, Questa Altera Starter 2025.2 · **Data:** `../results/` ·
**Compared with:** [combinational shift-and-add](../../shift_and_add_core/report/REPORT.md) ·
[sequential shift-and-add](../../sequential_multiplier/report/REPORT.md)

## 1. Summary

The parallel array multiplier replaces the ripple-carry rows of the combinational shift-and-add
design with **carry-save rows**: every full adder passes its carry to the next row instead of
along its own row, and a single carry-propagate adder (CPA) merges the result at the end. It is
correct in every configuration tested (196 simulation configurations, 31,598 hardware results,
0 errors).

| Finding | Evidence |
|---|---|
| **1.5–2× higher worst-case Fmax than the shift-and-add array** | 32×32: 41.5 vs 20.7 MHz; 64×64: 20.2 vs 9.8 MHz |
| **1.2–1.6× faster measured on the FPGA** for W×W (1.1–1.8× for mixed widths) | 64×64: 46.6 vs 75.2 ns error-free window |
| **…for 1.2–1.5× the logic elements**: ≈3W² instead of ≈2W² | 64×64: 12,149 vs 8,215 LEs; 128×128 does not fit (≈48,800 LEs) |
| **Carry-save removes the long tail of slow input transitions** | 64×64: slowest transition only 4 ns after the 90 % point (shift-and-add: 23 ns) |
| **Per row ≈0.75 ns instead of ≈1.55 ns** (worst case, slow 85 °C) | No carry ripples along a row; the critical path crosses one full adder per row |
| **The FPGA carry chain is the right final adder** | LUT ripple CPA: 12–23 % lower Fmax, 53 % longer measured worst case at 32×32 |
| **Signed operation is free** (Baugh-Wooley) | 32×32: ±1 % LEs, ≤ 1.7 % Fmax for all four sign combinations |
| **Operand swap is worth up to 4.4× in speed** for a few percent more area | 8×128: 64.4 vs 14.7 MHz, 2,935 vs 2,714 LEs |

## 2. Design under test

`rtl/array_mult_core.sv` (core), `rtl/array_mult.sv` (operand-swap wrapper),
`rtl/array_multiplier.sv` (analysis top). Parameters: `WA`, `WB` (8…128), `A_SIGNED`, `B_SIGNED`,
`FINAL_ADDER`, `AUTO_SWAP`.

```
partial products  pp_j = (m AND q_j) << j          one row per multiplier bit q_j
                                                      (m: multiplicand, WM bits; q: WQ bits)
   row 0 + correction constant ---------> S0, C0
   row 1 -> [FA FA FA ... FA] ----------> S1, C1      FA: sum -> same column, same row output
   ...                                                    carry -> next column, NEXT row
   row WQ-1 -> [FA ... FA] -------------> S, C
                     |
   final carry-propagate adder:  p = S + C          FINAL_ADDER 0: FPGA carry chain ('+')
                                                    FINAL_ADDER 1: ripple of LUT full adders
```

- **Carry-save rows.** In the shift-and-add array every row is a ripple-carry adder, so the worst
  case lets a carry run along a whole row before the next row can use it. In the carry-save array
  each row costs exactly one full-adder delay whatever its width; only the final CPA propagates
  carries. Critical path ≈ (WQ − 1) full adders + one (WM+WQ)-bit addition.
- **Signed operands — modified Baugh-Wooley.** A partial-product bit has negative weight when
  exactly one of its two bits is the sign bit of a signed operand. Using −x·2^k = (NOT x)·2^k − 2^k,
  those bits are inverted and all the −2^k terms are summed into one constant, computed at
  elaboration by a constant function and fed in as an extra row. This covers U×U, S×S, S×U and U×S
  for any widths with no extra adders.
- **Operand swap.** The number of rows is the multiplier width, so with `AUTO_SWAP = 1` the
  narrower operand becomes the multiplier (fewer rows, wider CPA).

## 3. Method

The same three-stage evaluation as the combinational shift-and-add design, so the results are
directly comparable:

| Stage | What is measured | How |
|---|---|---|
| Simulation (Questa) | Functional correctness | Self-checking testbench vs `*` golden model; exhaustive 8×8, corner pairs + random otherwise |
| Analysis compile (Quartus) | Cost and worst-case timing of the core | Core between input/output registers, data ports virtual; LEs from the fitter, Fmax and critical path from the Timing Analyzer (three corners) |
| Board bench (DE0-Nano, 50 MHz) | Correctness, latency and throughput on silicon | `comb_handshake` gives the core `COMB_CYCLES` clock periods (multicycle path, chosen as ⌈1.15 × critical path / 20 ns⌉); FPGA cycle counters measure L and II |
| Delay probe (DE0-Nano) | Real propagation delay | Launch clock + runtime phase-shifted capture clock (156 ps steps); smallest error-free capture window; logic-free reference path for the clock-to-output/setup offset; STA prediction taken from the same placed design |

The probe configurations use exactly the sizes measured for the shift-and-add design
(8×8 … 64×64, 32×8, 8×64 with and without swap, 128×16), plus the LUT-ripple CPA variant.

## 4. Verification coverage

| Level | Configurations | Checked results | Errors |
|---|---|---|---|
| Simulation, all width pairs | 100 (25 pairs × 4 sign combinations) | 557,920 (8×8 exhaustive) | 0 |
| Simulation, variants | 96 (both final adders × swap on/off × 4 sign combinations) | 103,776 | 0 |
| Board bench | 14 (W×W 8–64 u/s, LUT-ripple CPA, 5 mixed incl. S×U and U×S) | 31,598 | 0 |
| Delay-probe builds | 10 (functional check at a 157.5 ns window) | 2,560 | 0 |

Three deliberately broken versions confirmed that the testbench catches each critical part:
Baugh-Wooley constant removed (3,081/3,081 errors), carry not shifted to the next column, and the
ripple CPA's carry dropped.

## 5. Cost

![Logic elements vs operand width](figures/area_vs_width.svg)

**Table 1 — W×W post-fit LEs (unsigned, carry-chain CPA; analysis revision).**

| W | Array LEs | Carry-chain LEs (CPA) | Shift-and-add array | Array / shift-and-add | Device use |
|---|---|---|---|---|---|
| 8 | 163 | 7 | 132 | 1.23× | 0.7 % |
| 16 | 701 | 15 | 511 | 1.37× | 3.1 % |
| 32 | 2,966 | 31 | 2,054 | 1.44× | 13.3 % |
| 64 | 12,149 | 63 | 8,215 | 1.48× | 54.4 % |
| 128 | 48,815 (estimate) | 127 | 33,023 (estimate) | 1.48× | **219 % — no fit** |

- **≈3 LEs per full-adder cell (≈3W² in total) instead of ≈2.** A carry-save cell needs the
  partial-product AND, a sum function and a carry (majority) function. The LE count is consistent
  with Quartus keeping the AND as its own LUT (it feeds both functions), i.e. three LUTs per cell,
  none of them in the fast carry chain:
  only the final CPA (W−1 LEs) uses arithmetic mode. The shift-and-add array gets each row adder's
  carry logic for free inside the carry chain, so it needs only ≈2 LEs per cell.
- **The final adder hardly matters for area**: the LUT-ripple CPA adds 0.6–2.2 % LEs.
- **The 128×128 array needs 2.2× the device** — 1.5× more than the shift-and-add array, which
  already did not fit.
- **Signed (Baugh-Wooley) is free**: 32×32 costs 2,950–3,000 LEs for the four sign combinations vs
  2,966 unsigned (−0.5 … +1.1 %). The inverted bits merge into the AND LUTs; the constant only
  changes a few cells of the first row.

## 6. Worst-case timing

![Fmax vs operand width](figures/fmax_vs_width.svg)

**Table 2 — W×W timing (unsigned; register to register; slow 85 °C unless noted).**

| W | Array Fmax | fast 0 °C | Data path | Shift-and-add Fmax | Array / shift-and-add | LUT-ripple CPA Fmax |
|---|---|---|---|---|---|---|
| 8 | 115.9 MHz | 201.5 MHz | 8.6 ns | 75.0 MHz | 1.55× | 95.5 MHz (−18 %) |
| 16 | 61.5 MHz | 105.4 MHz | 16.2 ns | 41.9 MHz | 1.47× | 54.0 MHz (−12 %) |
| 32 | 41.5 MHz | 72.0 MHz | 24.4 ns | 20.7 MHz | 2.01× | 31.7 MHz (−23 %) |
| 64 | 20.2 MHz | 35.0 MHz | 49.7 ns | 9.8 MHz | 2.06× | 15.5 MHz (−23 %) |

- **Each row costs ≈0.75 ns** in the slow corner (64×64: 49.7 ns for 63 rows plus the CPA) against
  ≈1.55 ns per stage for the shift-and-add array: a carry-save row is one LUT level, a ripple row is
  a LUT level plus its carry chain. The advantage grows with W, from 1.5× at 8 bits to 2× at 32–64.
- **Delay is still linear in W** — the array has no logarithmic depth; that is what a tree
  multiplier adds.
- **The FPGA carry chain is the right CPA.** A ripple of LUT full adders adds one LUT level per bit
  (32×32: 65 instead of 33 logic levels) and costs 12–23 % Fmax.
- **Operand swap (mixed widths).**

  | WA×WB | Rows = WB (no swap) | Rows = narrower (swap) | Speed-up | LEs |
  |---|---|---|---|---|
  | 8×64 | 29.1 MHz | 81.3 MHz | 2.8× | 1,346 → 1,445 (+7 %) |
  | 8×128 | 14.7 MHz | 64.4 MHz | 4.4× | 2,714 → 2,935 (+8 %) |
  | 32×128 | 12.1 MHz | 34.0 MHz | 2.8× | 12,023 → 12,055 (+0.3 %) |

  Unlike the shift-and-add array (where swap also saved area), swap makes the array slightly
  *larger*: the number of cells is the same, but the final CPA becomes as wide as the product
  (63 instead of 7 carry-chain LEs at 8×64). The speed gain dwarfs it.
- **128×16** (16 rows, 144-bit CPA): 6,001 LEs at 51.5 MHz, vs 3,993 LEs at 32.6 MHz for the
  shift-and-add array.

## 7. On-board performance (50 MHz)

**Table 3 — measured on the DE0-Nano** (209 single operations + 8 bursts of 256 per configuration,
every result checked).

| Configuration | COMB_CYCLES | Latency = II | Throughput | Shift-and-add (same size) | Board LEs |
|---|---|---|---|---|---|
| 8×8 (u, s), 16×16 (u, s), 32×8, 8×128 | 1 | 2 cyc = 40 ns | 25.0 Mops/s | 16×16, 8×128: 3 cyc | 1,501–5,055 |
| 32×32 (u, s, LUT-ripple CPA), 32×16 s×u, 16×64 u×s, 128×16 s×s | 2 | 3 cyc = 60 ns | 16.7 Mops/s | 32×32: 4 cyc | 2,906–8,012 |
| 64×64 (u, s) | 3 | 4 cyc = 80 ns | 12.5 Mops/s | 7 cyc (7.1 Mops/s) | 13,948–13,987 |

- Measured cycle counts equal the design formula in every run: L = II = COMB_CYCLES + 1 and
  BURST_CYC = (N−1)·II + L + 1 (e.g. 64×64: 255·4 + 4 + 1 = 1,025).
- At the fixed 50 MHz clock the array saves one cycle at 16 and 32 bits and three cycles at 64 bits
  (64×64: 12.5 instead of 7.1 Mops/s).
- The board configurations include ≈1.3–2.0 k LEs of test bench and JTAG link.

## 8. Measured propagation delay

![Measured delay vs STA](figures/delay_vs_sta.svg)

**Table 4 — delay-probe results (room temperature, one board).** STA columns are the Timing
Analyzer's predicted window for the *same placement*.

| Configuration | Measured window | Logic delay | 50 % / 90 % settled¹ | STA fast 0 °C | STA slow 0 °C | STA slow 85 °C | Measured / slow 85 °C | Measured / fast 0 °C |
|---|---|---|---|---|---|---|---|---|
| 8×8 | 6.88 ns | 5.78 | 4.84 / 5.63 | 5.65 | 8.75 | 9.78 | 70 % | 1.22 |
| 16×16 | 12.50 ns | 11.41 | 10.16 / 11.09 | 11.00 | 16.59 | 18.62 | 67 % | 1.14 |
| 32×32 u | 23.44 ns | 22.34 | 20.00 / 21.41 | 21.76 | 32.87 | 36.64 | 64 % | 1.08 |
| 32×32 s | 25.63 ns | 24.84 | 21.09 / 22.50 | 24.62 | 36.97 | 41.36 | 62 % | 1.04 |
| 32×32 LUT-ripple CPA | 35.78 ns | 35.00 | 20.00 / 22.50 | 32.23 | 49.23 | 55.21 | 65 % | 1.11 |
| 64×64 | 46.56 ns | 46.09 | 40.00 / 42.50 | 41.65 | 63.29 | 70.64 | 66 % | 1.12 |
| 32×8 | 7.81 ns | 6.88 | 6.41 / 6.88 | 7.01 | 10.65 | 11.94 | 65 % | 1.12 |
| 8×64, swap | 9.69 ns | 8.44 | 7.81 / 8.59 | 9.18 | 13.67 | 15.32 | 63 % | 1.06 |
| 8×64, no swap | 40.16 ns | 39.38 | 10.00 / 12.50 | 33.31 | 50.89 | 57.08 | 70 % | 1.21 |
| 128×16 | 19.69 ns | 18.59 | 15.00 / 15.16 | 18.68 | 27.74 | 31.26 | 63 % | 1.05 |

¹ Window after which at most 50 % / 10 % of the input transitions still fail (2.5 ns resolution
outside the fine-sweep region).

- **Silicon is 30–38 % faster than the slow 85 °C sign-off**, consistent with the shift-and-add
  measurements (29–45 %). Every array configuration measured slightly *above* the fast 0 °C
  prediction (1.04–1.22×), so the fast corner is not a bound here either.
- **The reference paths match STA** (e.g. 8×64: 1.25 ns measured, 0.97–1.68 ns predicted for the
  same path; 64×64: 0.47 ns, at the fast-corner value of 0.49 ns), confirming the measurement offset.
- The signed 32×32 build measured 9 % slower than the unsigned one, but the Timing Analyzer
  predicts 13 % for these two particular placements while the analysis builds of all four sign
  combinations agree within 1.7 % — a placement difference, not an architectural one.

### 8.1 Array vs shift-and-add on the same board

![Measured array vs shift-and-add](figures/measured_vs_shift_add.svg)

The array is faster in every configuration, and the gain grows with the number of rows: 1.2× at
8–16 rows, 1.5× at 32, 1.6× at 64 and 1.8× for the 64-row no-swap case. Where the rows are short
anyway (8×64 with swap: 8 rows), the two designs are close (1.11×).

### 8.2 Data-dependent delay

![Settling curves](figures/settling_curves.svg)

- **Carry-save almost removes the slow tail.** In the shift-and-add 64×64 array, 90 % of the
  input transitions settle by 52.5 ns but the slowest needs 75.2 ns (a 23 ns tail caused by rare
  long carry ripples along a row). In the array 64×64 the same figures are 42.5 ns and 46.6 ns —
  a 4 ns tail. Without row ripples, every transition has to cross the same number of rows, so the
  worst case is close to the typical case.
- **The tail comes back with a slow CPA.** With the LUT-ripple CPA, the median transition at 32×32
  settles at the same 20 ns as with the carry chain, but ≈3 % of transitions need up to 35.8 ns —
  exactly those that produce a long carry in the final adder.
- The 8×64 no-swap array still has a tail (50 % settled at 10.0 ns, worst case 40.2 ns): its
  64-row column of carry-save adders is only fully exercised by rare operands.

## 9. Comparison with the other multipliers

**Table 5 — W×W unsigned, worst case (slow 85 °C).** Time per product = 1/Fmax for the
combinational designs and cycles/Fmax for the sequential one.

| W | Design | LEs | Time per product | Area–delay product (k LE·ns) | Throughput / kLE (Mops/s) |
|---|---|---|---|---|---|
| 32 | shift-and-add array | 2,054 | 48.4 ns | 99.5 | 10.1 |
| 32 | **array (carry-save)** | 2,966 | **24.1 ns** | 71.5 | 14.0 |
| 32 | sequential v2 | **115** | 150.2 ns | **17.3** | **57.9** |
| 64 | shift-and-add array | 8,215 | 101.7 ns | 835.7 | 1.20 |
| 64 | **array (carry-save)** | 12,149 | **49.5 ns** | 600.9 | 1.66 |
| 64 | sequential v2 | **212** | 441.7 ns | **93.6** | **10.7** |

- **The array is the fastest multiplier built so far** and improves the area–delay product of the
  shift-and-add array by 28 % at both widths: the speed gain (2×) outweighs the area cost (1.45×).
- Its efficiency is still 4–6.5× below the sequential v2: a fully parallel array pays W² cells for
  one product per (linear) delay. Area–delay still grows as W³ (×8 per doubling of W).
- A tree multiplier (Wallace/Dadda) keeps the carry-save idea but reduces the partial products in
  a logarithmic number of levels instead of W rows — the next design to evaluate.

## 10. Conclusions

1. **Carry-save rows make the array 1.5–2× faster than the shift-and-add array in worst-case
   timing and 1.1–1.8× faster on the FPGA**, for 1.2–1.5× the area (≈3W² LEs).
2. **The FPGA's dedicated carry chain is the right final adder**: a textbook LUT-ripple CPA costs
   12–23 % of the clock and brings back the slow tail of long carries.
3. **Carry-save makes the delay nearly data-independent**: the worst transition is only ≈10 %
   slower than the 90th percentile at 64×64 (shift-and-add: ≈43 %).
4. **Baugh-Wooley gives signed and mixed-signedness multiplication at no measurable cost.**
5. **The narrower operand must set the number of rows**: up to 4.4× faster (STA), 4.1× measured,
   for 0–8 % more area.
6. Area remains quadratic: 64×64 already takes 54 % of the device and 128×128 does not fit.

## 11. Limitations

- Hardware delays are from **one board at room temperature**; the STA corners bound die and
  temperature variation.
- Delays are measured over random operand transitions (≈1,024 per fine point), so the measured
  window is a lower bound on the true worst case.
- The delay probe measures the probe build's placement; comparisons with STA in Section 8 use the
  same build, comparisons with the shift-and-add design use equivalent (not identical) builds.
- The 64×128-class mixed configurations were not compiled (long compile times, trend known);
  128×128 results are synthesis estimates.
- The USB-Blaster link stalled during three hardware runs (reported as "timed out"); each
  configuration passed when re-run, and the test tools now retry once automatically. No result
  was affected — a stall stops the run before results are recorded.

## 12. Data sources and reproduction

| Result | File |
|---|---|
| Simulation summary | `../results/sim_summary.csv` |
| Cost/timing sweep (19 configurations) | `../results/quartus_sweep.csv` |
| Board builds (cost, slack, probe STA windows) | `../results/board_builds.csv` |
| Board latency/throughput | `../results/board_results.csv`, `../results/board/*.json` |
| Measured delays and settling curves | `../results/delay_results.csv`, `../results/delay/*.json` |
| Shift-and-add / sequential comparison data | `../../shift_and_add_core/results/`, `../../sequential_multiplier/results/` |

```bash
python common/scripts/run_questa.py multiplier/array_multiplier/sim
python common/scripts/quartus_sweep.py multiplier/array_multiplier
python common/scripts/build_board.py multiplier/array_multiplier
python common/host/bench.py multiplier/array_multiplier
python common/host/delay_sweep.py multiplier/array_multiplier
python multiplier/array_multiplier/report/make_figures.py      # regenerate the figures
```
