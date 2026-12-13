# Combinational Shift-and-Add Multipliers — Evaluation Report

**Project:** `multiplier/shift_and_add_core` · **Device:** Cyclone IV E EP4CE22F17C6N (DE0-Nano) ·
**Tools:** Quartus Prime Lite 25.1std, Questa Altera Starter 2025.2 · **Data:** `../results/`

## 1. Summary

The fully unrolled shift-and-add multiplier is functionally correct for every configuration
tested (≈1.0 M simulated vectors, ≈30 k hardware results, 0 errors). Its cost and speed follow
simple, predictable laws:

| Finding | Evidence |
|---|---|
| **Area ≈ 2·W_A·W_B logic elements** — half adders (carry chain), half partial-product AND gates | W×W: 132 → 8,215 LEs for W = 8 → 64; matches 2W² within 3 % |
| **Delay ∝ number of multiplier bits** (one ripple-carry adder stage per bit) | Logic levels = W exactly; ≈1.5 ns/stage (STA slow 85 °C), ≈0.9–1.2 ns/stage measured |
| **128×128 does not fit** the device | 33,023 LEs estimated = 148 % of 22,320 |
| **Real silicon is 29–45 % faster than worst-case STA** at room temperature | Measured window = 55–71 % of the slow 85 °C prediction for the same placement |
| **Delay is strongly data-dependent** — the worst case is a rare long carry ripple | 64×64: 90 % of transitions settle by 52.5 ns, the slowest by 75.2 ns |
| **Mixed widths: put the narrower operand on the multiplier side** | 8×64: 6.6× faster on hardware (10.8 vs 71.6 ns) at equal area |
| Signedness and the LSHIFT/RSHIFT description are **free** | ≤ 0.9 % LEs, ≤ 6.4 % Fmax difference (place-and-route noise) |

The quadratic area and linear delay make the area–delay product grow as **W³** — the baseline
against which the following architectures (sequential, Booth, Wallace/Dadda trees, pipelined)
will be compared.

## 2. Designs under test

| Design | RTL | Parameters | Description |
|---|---|---|---|
| Same-width combinational | `rtl/same_width/mult_shift_add_comb.sv` | `WIDTH` 8–128, `SIGNED`, `ARCH` | W adder stages in series. `ARCH=0` LSHIFT: multiplicand shifted left into a 2W-bit sum. `ARCH=1` RSHIFT (array form): each finished low bit retired, (W+1)-bit adders |
| Mixed-width combinational | `rtl/mixed_width/mult_shift_add_mixed{,_core}.sv` | `WA`, `WB`, `A_SIGNED`, `B_SIGNED`, `ARCH`, `AUTO_SWAP` | One adder stage per multiplier bit. `AUTO_SWAP=1` makes the narrower operand the multiplier |

Signed operation is true two's-complement shift-and-add: the multiplicand is sign-extended and the
partial product of the multiplier's MSB is subtracted. No `*` operator is used, so no DSP blocks
are inferred (confirmed: 0 embedded multipliers in every build).

## 3. Method

| Stage | What is measured | How |
|---|---|---|
| Simulation (Questa) | Functional correctness | Self-checking testbenches vs `*` golden model; exhaustive for 8×8, corner pairs + random otherwise |
| Analysis compile (Quartus) | Cost and worst-case timing of the core alone | Core between input/output registers, data ports as virtual pins; LEs from the fitter, Fmax and critical path from the Timing Analyzer in three corners |
| Board bench (DE0-Nano) | Correctness and system-level latency/throughput on silicon | On-chip bench drives the core through a handshake wrapper at 50 MHz; cycle counters on the FPGA measure latency (L) and initiation interval (II); the PC only loads operands and reads counters/results over JTAG, so link delay never enters the measurement |
| Delay probe (DE0-Nano) | Real propagation delay | Launch clock + runtime phase-shifted capture clock (156 ps steps); smallest capture window with 0 errors = measured delay. A logic-free reference path calibrates the clock-to-output/setup offset. STA's prediction is taken from **the same placed design** (`period − slack`) |

Definitions used below: **window** = time from the launching clock edge until every captured
product bit is correct (includes register clock-to-output, routing and setup, like an STA data
path); **logic delay** = window(core) − window(reference path).

## 4. Verification coverage

| Level | Configurations | Vectors / results | Errors |
|---|---|---|---|
| Simulation, same-width | 20 (W ∈ {8…128} × signed × ARCH) | 343,744 (8×8 exhaustive) | 0 |
| Simulation, mixed-width | 196 (25 width pairs × 4 sign combinations + 96 ARCH/swap variants) | 661,696 (8×8 exhaustive) | 0 |
| Board bench | 13 (W×W 8–64 u/s, 5 mixed incl. S×U and U×S) | 28,253 results | 0 |
| Delay-probe builds | 9 (functional check at a 157.5 ns window) | 2,304 results | 0 |

Every board result is compared with a Python big-integer model whose operand widths and
signedness are read **from the board itself**, so a wrong bitstream cannot pass. A negative test
(model told "signed" for an unsigned build) produced 42/50 mismatches, confirming the check is live.

## 5. Cost

![Logic elements vs operand width](figures/area_vs_width.svg)

**Table 1 — W×W post-fit resources (unsigned, RSHIFT; analysis revision).**

| W | LEs | adder LEs (arith. mode) | AND/other LEs | Registers¹ | Device use |
|---|---|---|---|---|---|
| 8 | 132 | 56 | 70 | 32 | 0.6 % |
| 16 | 511 | 240 | 270 | 64 | 2.3 % |
| 32 | 2,054 | 992 | 1,054 | 128 | 9.2 % |
| 64 | 8,215 | 4,032 | 4,158 | 256 | 36.8 % |
| 128 | 33,023 (estimate) | 16,256 | 16,511 | 512 | **148 % — no fit** |

¹ Input/output registers of the measurement wrapper (4W), not part of the combinational core.

- **Area law.** Adder LEs are exactly W(W−1) — one carry-chain cell per adder bit. Almost the same
  number again implements the partial-product ANDs: in arithmetic mode a Cyclone IV LUT cannot
  absorb the AND gate, so each partial-product bit costs a second LE. Total ≈ 2W² (and ≈ 2·W_A·W_B
  for mixed widths: 128×16 = 3,993 LEs vs 4,096 predicted).
- **Architecture variants are equivalent after synthesis.** LSHIFT and RSHIFT differ by ≤ 6 LEs at
  every width: Quartus' constant propagation removes the always-zero bits of the naive 2W-bit
  adders, producing the same array.
- **Signed costs ≤ 0.9 % LEs** (8×8: 133 vs 132; 32×32: 2,063 vs 2,054).
- **Feasibility limit.** A combinational 128×128 needs 1.5× the device. This, not speed, is the
  first reason to move to sequential or tree-based architectures for wide operands.
- **Test infrastructure overhead** (board builds, not part of the design): the bench and JTAG link
  add 1.3–1.8 k LEs and 20–100 Kbit of M9K, growing with operand width; the delay probe adds a
  further 0.5–1.0 k LEs and one PLL.

## 6. Worst-case timing (Timing Analyzer)

**Table 2 — W×W core timing (unsigned, RSHIFT; register to register).**

| W | Fmax slow 85 °C | Fmax slow 0 °C | Fmax fast 0 °C | Data path slow 85 °C | Logic levels | ns / level |
|---|---|---|---|---|---|---|
| 8 | 75.0 MHz | 84.8 MHz | 130.3 MHz | 13.3 ns | 8 | 1.66 |
| 16 | 41.9 MHz | 47.4 MHz | 73.4 MHz | 24.2 ns | 16 | 1.51 |
| 32 | 20.7 MHz | 23.5 MHz | 36.3 MHz | 48.7 ns | 32 | 1.52 |
| 64 | 9.8 MHz | 11.1 MHz | 17.2 MHz | 102.0 ns | 64 | 1.59 |

- **Delay is linear in the multiplier width.** The critical path crosses exactly one LUT level per
  adder stage (levels = W) and runs mostly along the stage-to-stage path; each extra stage adds
  ≈1.5 ns in the slow corner. Fmax therefore halves every time W doubles.
- **The multiplicand width matters far less.** It only lengthens each stage's fast carry chain:
  8×8 → 128×8 (16× wider multiplicand) raises the data path from 13.3 to 18.7 ns (+41 %), whereas
  8×8 → 8×128 without swap raises it to 174.9 ns (13×).
- **Operand swap (mixed widths, STA).**

  | WA×WB | multiplier = WB (no swap) | multiplier = narrower (swap) | speed-up | LEs |
  |---|---|---|---|---|
  | 8×16 | 45.2 MHz | 71.2 MHz | 1.6× | 264 → 261 |
  | 8×64 | 11.4 MHz | 58.3 MHz | 5.1× | 1,087 → 993 |
  | 8×128 | 5.7 MHz | 52.7 MHz | 9.2× | 2,177 → 1,937 |
  | 32×128 | 5.1 MHz | 17.5 MHz | 3.4× | 8,307 → 8,112 |

  Swapping is a pure gain: faster and 1–11 % smaller (fewer stage boundaries).
- **Signedness and ARCH** change Fmax by ≤ 6.4 % in either direction, with no consistent trend —
  place-and-route variation, not an architectural effect.

## 7. On-board performance (system level, 50 MHz)

On the board the core is wrapped in `comb_handshake`: operands are registered, the core is given
`COMB_CYCLES` clock periods (multicycle path, chosen from slow 85 °C STA), and the product is
registered. Latency and initiation interval are counted by the FPGA itself.

**Table 3 — measured on the DE0-Nano.**

| Configuration | COMB_CYCLES | Latency | II | Throughput | Burst of 256 (cycles) | Board LEs |
|---|---|---|---|---|---|---|
| 8×8 (u, s), 32×8 | 1 | 2 cyc = 40 ns | 2 | 25.0 Mops/s | 513 | 1,460–1,904 |
| 16×16 (u, s), 32×16 s×u, 16×64 u×s, 8×128, 128×16 s×s | 2 | 3 cyc = 60 ns | 3 | 16.7 Mops/s | 769 | 1,914–6,143 |
| 32×32 (u, s) | 3 | 4 cyc = 80 ns | 4 | 12.5 Mops/s | 1,025 | 3,532–3,535 |
| 64×64 (u, s) | 6 | 7 cyc = 140 ns | 7 | 7.1 Mops/s | 1,793 | 9,990–9,991 |

- Measured cycle counts equal the design formula **exactly** in every run:
  L = II = COMB_CYCLES + 1 and BURST_CYC = (N−1)·II + L + 1 (e.g. 64×64: 255·7 + 7 + 1 = 1,793).
- System-level speed is quantised by the 20 ns clock and includes the two wrapper registers, so it
  is a conservative, sign-off-safe figure: the 64×64 core is given 120 ns but needs 75 ns on this
  chip (Section 8). Mixed configurations with a narrow multiplier (8×128, 128×16) run as fast as a
  16×16 despite being 2–3× larger.

## 8. Measured propagation delay vs STA

![Measured delay vs STA corners](figures/delay_vs_sta.svg)

**Table 4 — delay-probe results (room temperature, one board).** STA columns are the Timing
Analyzer's predicted window for the *same placement*.

| Configuration | Measured window | Logic delay | 50 % / 90 % settled² | STA fast 0 °C | STA slow 0 °C | STA slow 85 °C | Measured / slow 85 °C | Measured / fast 0 °C |
|---|---|---|---|---|---|---|---|---|
| 8×8 | 8.44 ns | 7.34 | 6.3 / 7.2 | 7.65 | 11.99 | 13.47 | 63 % | 1.10 |
| 16×16 | 15.16 ns | 14.22 | 12.5 / 13.3 | 14.95 | 23.04 | 25.98 | 58 % | 1.01 |
| 32×32 u | 34.53 ns | 30.94 | 27.5 / 30.0 | 31.95 | 49.30 | 55.43 | 62 % | 1.08 |
| 32×32 s | 37.03 ns | 35.78 | 27.5 / 30.0 | 32.82 | 50.02 | 56.58 | 65 % | 1.13 |
| 64×64 | 75.16 ns | 74.53 | 50.0 / 52.5 | 63.09 | 96.54 | 109.48 | 69 % | 1.19 |
| 32×8 | 9.53 ns | 8.91 | 7.7 / 8.4 | 9.75 | 14.72 | 16.60 | 57 % | 0.98 |
| 8×64, swap | 10.78 ns | 9.69 | 8.3 / 8.9 | 11.46 | 17.27 | 19.56 | 55 % | 0.94 |
| 8×64, no swap | 71.56 ns | 70.47 | 17.5 / 25.0 | 58.10 | 90.05 | 101.45 | 71 % | 1.23 |
| 128×16 | 24.22 ns | 23.12 | 17.5 / 20.0 | 23.90 | 36.13 | 40.65 | 60 % | 1.01 |

² Window after which at most 50 % / 10 % of the input transitions still fail (2.5 ns resolution
outside the fine-sweep region).

- **STA is safe and pessimistic by 1.4–1.8×.** The measured window is 55–71 % of the slow 85 °C
  prediction — the expected margin for room temperature and a typical (not slow-corner) die.
- **The fast-corner model is not a bound for long chains.** Short chains measure at the fast
  0 °C prediction (ratio 0.94–1.10), but long ripple chains are 13–23 % slower than it (32×32 s,
  64×64, 8×64 no swap). The per-stage delay on silicon grows with array size (0.89 ns/stage at
  16×16 → 1.16 ns/stage at 64×64), consistent with longer routing in larger placements.
- **Repeatability ±0.3 ns** (two phase steps): 16×16 measured 15.16, 15.47 (2,048 different
  vectors) and 15.16 ns; 64×64 74.84 and 75.16 ns; 8×64 no swap 71.72 and 71.56 ns.
- **The method is self-consistent.** The reference path of the 32×32 u build was placed unusually
  long; the probe measured 3.59 ns, inside the 2.91–4.69 ns STA range for that same path.

### 8.1 Data-dependent delay

![Settling curves](figures/settling_curves.svg)

A ripple-carry array only reaches its worst-case delay when a carry has to travel through every
stage, which few input transitions cause:

- **64×64:** no output is correct before ≈40 ns, 90 % of transitions have settled by 52.5 ns, but
  the slowest needs 75.2 ns — a 23 ns tail caused by 1–2 transitions in 256.
- **8×64 without swap** has the extreme tail: half of the transitions settle by 17.5 ns, the worst
  takes 71.6 ns (4.1×). Its 64 narrow stages only line up a full-length carry for rare operands.
- **Late bits are the high product bits.** Just below the error-free window only the top bits fail
  (16×16: bits 23–31 of 32; 128×16: bits 135–143 of 144) — the end of the carry ripple.

For a combinational design with a fixed clock, the worst case is what counts; the tail also shows
how much a carry-save (tree) structure, which removes the long ripple, could gain.

### 8.2 Operand swap on silicon

| 8×64 | Measured window | 50 % settled | STA slow 85 °C | Board LEs |
|---|---|---|---|---|
| multiplier = 64-bit operand (no swap) | 71.56 ns | 17.5 ns | 101.45 ns | 3,424 |
| multiplier = 8-bit operand (swap) | 10.78 ns | 8.3 ns | 19.56 ns | 3,347 |
| **Gain** | **6.6×** | 2.1× | 5.2× | −2 % |

The hardware confirms — and exceeds — the STA prediction: swapping turns a 64-stage chain into an
8-stage one at no cost.

## 9. Baseline figures of merit

Reference values for comparing future architectures (W×W, unsigned, RSHIFT).

| W | LEs | STA data path (slow 85 °C) | Measured window | Area–delay product³ (LE·ns) | Throughput / area⁴ (Mops/s per kLE) |
|---|---|---|---|---|---|
| 8 | 132 | 13.3 ns | 8.4 ns | 1.75 k | 568 |
| 16 | 511 | 24.2 ns | 15.2 ns | 12.3 k | 82 |
| 32 | 2,054 | 48.7 ns | 34.5 ns | 100 k | 10.1 |
| 64 | 8,215 | 102.0 ns | 75.2 ns | 838 k | 1.20 |
| 128 | 33,023 (est.) | — | — | — (does not fit) | — |

³ LEs × STA slow 85 °C data path. ⁴ Fmax (slow 85 °C, one result per cycle) / kLE.

Each doubling of W multiplies the area–delay product by ≈8 (W³) and divides throughput per area by
≈8. These are the numbers a sequential design (less area, more cycles) and a carry-save tree
(similar area, logarithmic delay) must beat.

## 10. Conclusions

1. The unrolled shift-and-add multiplier is correct and fully predictable: **area ≈ 2·W_A·W_B LEs,
   delay ≈ 1.5 ns (worst case) per multiplier bit.**
2. It is practical up to 64×64 on this device (37 % of the LEs, ≈10 MHz worst case);
   **128×128 is infeasible** without a different architecture.
3. On real silicon the design is 29–45 % faster than the worst-case sign-off, but the delay
   is dominated by rare long carry ripples — exactly the weakness that tree multipliers address.
4. For unequal widths, **the narrower operand must drive the adder chain**: up to 9.2× faster in
   STA and 6.6× faster on hardware at no area cost.
5. Signed support and the choice between the textbook (LSHIFT) and array (RSHIFT) description
   have no measurable cost after synthesis.

## 11. Limitations

- Hardware delays come from **one board at room temperature**; die-to-die and temperature
  variation are not covered (STA corners bound them).
- The delay probe measures the probe build's placement, which differs from the analysis build;
  comparisons in Section 8 therefore use STA of the same probe build.
- Delays are measured over random operand transitions (≈1,024 per fine point); a rarer, slower
  transition could exist, so the measured window is a lower bound on the true worst case.
- 50 %/90 % settling points have 2.5 ns resolution outside the fine-sweep region.
- 128-bit same-width results are synthesis estimates only; the largest mixed builds (64×128,
  128×64) were compiled for cost/timing but not tested on the board.

## 12. Data sources and reproduction

| Result | File |
|---|---|
| Simulation summary | `../results/sim_summary.csv` |
| W×W cost/timing sweep | `../results/quartus_sweep.csv` |
| Mixed-width cost/timing sweep | `../results/quartus_sweep_mixed.csv` |
| Board builds (cost, slack, probe STA windows) | `../results/board_builds.csv` |
| Board latency/throughput | `../results/board_results.csv`, `../results/board/*.json` |
| Measured delays and settling curves | `../results/delay_results.csv`, `../results/delay/*.json` |

```bash
python common/scripts/run_questa.py multiplier/shift_and_add_core/sim
python common/scripts/quartus_sweep.py multiplier/shift_and_add_core --set WIDTH=8,16,32,64
python common/scripts/build_board.py multiplier/shift_and_add_core
python common/host/bench.py multiplier/shift_and_add_core
python common/host/delay_sweep.py multiplier/shift_and_add_core
python multiplier/shift_and_add_core/report/make_figures.py     # regenerate the figures
```
