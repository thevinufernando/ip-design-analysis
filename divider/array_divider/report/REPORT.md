# Pipelined Restoring Array Divider — Evaluation Report

**Project:** `divider/array_divider` · **Device:** Cyclone IV E EP4CE22F17C6N (DE0-Nano) ·
**Tools:** Quartus Prime Lite 25.1std, Questa Altera Starter 2025.2 · **Data:** `../results/` ·
**Compared with:** [combinational shift-and-subtract divider](../../shift_and_substract_core/report/REPORT.md) ·
[sequential dividers](../../sequential_divider/report/REPORT.md)

## 1. Summary

The pipelined array divider cuts the combinational restoring array into pipeline stages, so that a
new division can start every clock cycle while earlier ones are still in flight. It is correct in
every configuration tested (75 simulation configurations, 688,615 checks, 17,535 hardware results,
0 errors), and on the board it delivers exactly one division per clock.

| Finding | Evidence |
|---|---|
| **One division per clock, at a high clock**: the fastest divider built so far by far | 32 / 32: 136.6 M divisions/s at Fmax (one row per stage) vs 9.46 (combinational) and 6.08 (sequential restoring) |
| **The throughput gain grows with width** | vs combinational: 3.7× (8 bit) to 32× (64 bit); vs sequential: 7.4× to 50× |
| **…for a moderate area cost** | 1.6–2.8× the combinational divider's LEs, 3.3–14× the sequential divider's |
| **Best throughput per area of all dividers at every width** | 32 / 32: 70 M div/s per 1,000 LEs vs 8.4 (combinational) and 23.4 (sequential) |
| **Latency gets longer, not shorter** | 32 / 32: 34 cycles = 249 ns at Fmax vs 106 ns combinational: pipelining buys throughput only |
| **Rows per stage trades registers for clock speed** | 32 / 32, k = 1 → 8: registers 1,645 → 325, Fmax 136.6 → 27.1 MHz; LEs flatten at k ≥ 4 |
| **Quartus moves part of the pipeline into RAM** (automatic shift-register recognition) | 32 / 32: 1,940 LEs + 1,257 memory bits instead of 3,060 LEs (−37 %); 64 / 64: −43 % |
| **On the board: 50 M divisions/s for every configuration**, 8 / 8 to 128 / 16 | 256 divisions in 255 + L + 1 cycles, zero stall cycles |
| **128-bit dividends need ≥ 4 rows per stage** to fit | One row per stage would need 20 k (16-bit divisor) to ≈ 50 k (128-bit divisor) register bits |

## 2. Design under test

| Module | RTL | Parameters | Role |
|---|---|---|---|
| `div_pipe_array` | `rtl/div_pipe_array.sv` | `WN`, `WD`, `SIGNED`, `ROWS_PER_STAGE` (k = 1, 2, 4, 8) | Pipelined divider with valid/ready handshake |
| `array_divider` | `rtl/array_divider.sv` | as above | Analysis top: operand registers + divider |
| `array_divider_board_top` | `board/array_divider_board_top.sv` | as above | DE0-Nano bench, direct handshake (no multicycle wrapper) |

**Pipeline.**

| Stage | Contents | Registers carried to the next stage |
|---|---|---|
| Operand | \|a\|, \|b\| (sign-magnitude), divisor bit length, result signs | dividend, divisor, bit length, 2 signs |
| Row stages 1 … ⌈WN/k⌉ | k restoring rows each (shift, trial subtract, keep or restore) | partial remainder, dividend/quotient shift register, divisor, bit length, signs |
| Result | sign correction of q and r | q, r |

Latency L = ⌈WN/k⌉ + 2 cycles; initiation interval II = 1 cycle. The whole pipeline advances when
its last stage is empty or its result is taken (`adv = !out_valid | out_ready`), so a stalled output
freezes every stage and no result is lost.

**Trimmed rows with a travelling bit length.** As in the combinational core, row t holds at most
t + 1 significant bits, so its subtractor is only t + 1 bits wide, and the divisor can only fit if
its upper bits are zero. In the combinational core that test came from one chain of gates over the
divisor; in a pipeline every stage holds a different division, so the chain would have to be
repeated per stage (or WD extra bits carried per stage). Instead the divisor's **bit length** (8 bits
at most) is computed once in the operand stage and carried along: a trimmed row only checks
"length ≤ t + 1", a comparison with a constant.

**Signed operation and RISC-V rules** follow the other dividers: quotient truncated toward zero,
remainder with the dividend's sign, b = 0 → q = all ones and r = dividend (low WD bits), MIN / −1 →
q = MIN, r = 0. The quotient-sign rule tests the raw divisor for zero, not |b|, so the test does not
wait for the negation (the lesson from the sequential non-restoring divider).

**Design note — a non-pipelined non-restoring (CAS) array was built first and discarded.** A
textbook array of controlled add/subtract cells (each row adds or subtracts according to the sign
of the row above, no restore multiplexer) needed 2,223 LEs at 7.60 MHz for 32 / 32, no better than
the restoring array (2,112 LEs textbook, 1,126 trimmed, 9.46 MHz). On Cyclone IV the XOR on each
cell's divisor input cannot share the adder's LUT (in arithmetic mode a LUT has only two data inputs
plus the carry-in), so a CAS bit costs two logic elements, just like the restoring array's
subtractor plus multiplexer. Gate-level cells without the carry chain reached only 1.55 MHz. That
design was removed in favour of this pipelined one; its results are not part of `../results/`.

## 3. Method

| Stage | What is measured | How |
|---|---|---|
| Simulation (Questa) | Function, exact latency, II = 1, handshake | Self-checking testbench: single operations (latency), back-to-back stream (II), random gaps and output backpressure (results in order with several divisions in flight, outputs stable while not taken), reset in mid-operation. Golden model: SystemVerilog `/` and `%` on 130-bit signed values plus the RISC-V special cases; 8 / 8 exhaustive, otherwise 81 corner pairs + 2,000 random pairs with random bit lengths (and signs) |
| Analysis compile (Quartus) | Cost and worst-case timing | Analysis top (operand registers + divider; q and r are the result stage's registers), all ports virtual; scripted timing analysis (slow 85 °C) |
| Board bench (DE0-Nano) | Correctness, latency, throughput | The divider drives the shared on-chip bench directly at 50 MHz; FPGA cycle counters measure L and bursts of 256 back-to-back divisions; every result is checked against a Python model of the RISC-V division rules |

**Throughput** of a pipelined (or combinational) design at its own clock is Fmax (one division per
cycle); for the sequential restoring divider it is Fmax / (W + 1). **Latency** at Fmax is L / Fmax.

## 4. Verification coverage

| Level | Configurations | Checks / results | Errors |
|---|---|---|---|
| Simulation | 75 (k = 1, 2, 4, 8 × WN, WD ∈ {8, 32, 128} × signed/unsigned, + 3 mixed: 16 / 64, 64 / 16, 16 / 16) | 688,615 (8 / 8 exhaustive) | 0 |
| Mutation check (deliberately broken copies) | 2 (no bit-length test in the trimmed rows; valid bits advancing during an output stall) | — | 1,767 and 325 detected |
| Board bench | 15 (k = 1, 2, 4, 8, 8–128 bit, signed/unsigned, mixed widths) | 17,535 results | 0 |

## 5. Cost

![Logic elements vs operand width](figures/area_vs_width.svg)

**Table 1 — W / W post-fit cost (unsigned; analysis revision): LEs / registers / memory bits.**

| W | k = 1 | k = 2 | k = 4 | k = 8 |
|---|---|---|---|---|
| 8 | 244 / 238 / 0 | 171 / 142 / 0 | 137 / 94 / 0 | 119 / 70 / 0 |
| 16 | 676 / 607 / 193 | 462 / 340 / 84 | 387 / 195 / 58 | 398 / 180 / 0 |
| 32 | 1,940 / 1,645 / 1,257 | 1,320 / 852 / 610 | 1,245 / 460 / 298 | 1,244 / 325 / 142 |
| 64 | 6,844 / 5,264 / 5,752 | 5,195 / 2,707 / 2,786 | 4,514 / 1,427 / 1,330 | 4,492 / 852 / 602 |

- **Registers are the price of pipelining.** Every stage carries a copy of each in-flight division's
  data, about WN + 2·WD bits per stage; with one row per stage the register count approaches the
  combinational array's logic. The row logic itself is the trimmed restoring array (32 / 32
  combinational: 1,126 LEs).
- **k = 4 and k = 8 cost about the same LEs**: fewer pipeline registers, but the registers they
  remove were largely packed into logic elements that also hold row logic, so the LE count stops
  falling.
- **128-bit dividends** need k ≥ 4: 128 / 16 at k = 4 takes 4,292 LEs + 3,770 memory bits, 128 / 32
  at k = 8 7,616 LEs; one row per stage would need 128 stages × (WN + 2·WD) ≈ 20 k (16-bit divisor)
  to ≈ 50 k (128-bit divisor) register bits. 128 / 128 was not compiled.

### 5.1 Pipeline registers in RAM

Quartus' automatic shift-register recognition (on by default) noticed that the dividend/quotient
bits travel through many stages as plain register chains and moved them into M9K memory as
RAM-based shift registers (`altshift_taps`). Turning the option off for comparison:

| k = 1 | Default (shift registers in RAM) | Recognition off (all registers) | Saving |
|---|---|---|---|
| 32 / 32 | 1,940 LEs + 1,257 memory bits · 136.6 MHz | 3,060 LEs, 2,930 registers · 140.8 MHz | −37 % LEs |
| 64 / 64 | 6,844 LEs + 5,752 memory bits · 106.8 MHz | 12,046 LEs, 11,042 registers · 94.7 MHz | −43 % LEs |

All figures in this report use the default (as Quartus builds the design); the LE counts should be
read together with the memory bits.

## 6. Worst-case timing

**Table 2 — Fmax, slow 85 °C (MHz) = throughput in million divisions per second.**

| W | k = 1 | k = 2 | k = 4 | k = 8 | Combinational | Sequential restoring (div/s) |
|---|---|---|---|---|---|---|
| 8 | **228.0** | 140.9 | 76.2 | 61.1 | 61.6 | 276.7 MHz (30.7 M) |
| 16 | **174.1** | 109.0 | 64.1 | 38.1 | 24.9 | 235.0 MHz (13.8 M) |
| 32 | **136.6** | 79.6 | 53.0 | 27.1 | 9.46 | 200.8 MHz (6.08 M) |
| 64 | **106.8** | 66.1 | 38.2 | 19.0 | 3.32 | 137.6 MHz (2.12 M) |

![Throughput vs operand width](figures/throughput_vs_width.svg)

- **With one row per stage the critical path is a single restoring row**: 3 logic levels at every
  width (4.3 ns at 8 bit, 9.0 ns at 64 bit), the subtractor's carry chain growing with the divisor
  width, as in the sequential restoring divider.
- **k rows per stage lengthen the path almost k-fold** (32 / 32: 7.0, 12.2, 18.5, 36.9 ns for
  k = 1, 2, 4, 8): the rows inside a stage are in series, as in the combinational array.
- **A very wide divisor moves the critical path into the operand stage**: the 128-bit bit-length
  encoder limits 8 / 128 and 16 / 128 (k = 1) to 106 and 98 MHz (11–12 logic levels).

## 7. Latency vs throughput

**Table 3 — latency L (cycles) and time to the first result at Fmax (ns).**

| W | k = 1 | k = 2 | k = 4 | k = 8 | Combinational (1 cycle) | Sequential restoring |
|---|---|---|---|---|---|---|
| 8 | 10 · 43.9 | 6 · 42.6 | 4 · 52.5 | 3 · 49.1 | 16.2 | 32.5 |
| 16 | 18 · 103.4 | 10 · 91.7 | 6 · 93.6 | 4 · 104.9 | 40.2 | 72.4 |
| 32 | 34 · 248.9 | 18 · 226.2 | 10 · 188.7 | 6 · 221.8 | 105.7 | 164.4 |
| 64 | 66 · 617.7 | 34 · 514.4 | 18 · 471.7 | 10 · 526.9 | 301.2 | 472.5 |

Pipelining does not make an individual division faster: every stage adds a register's
clock-to-output and setup time and rounds the stage delay up to a full clock period, plus the operand
and result stages. One division takes 1.6–2.7× longer than in the combinational array. What
pipelining buys is the rate: one new result every clock cycle.

## 8. Rows per stage

![Area, registers and Fmax vs rows per stage](figures/stage_depth.svg)

| 32 / 32 | k = 1 | k = 2 | k = 4 | k = 8 |
|---|---|---|---|---|
| LEs (+ memory bits) | 1,940 (+1,257) | 1,320 (+610) | 1,245 (+298) | 1,244 (+142) |
| Registers | 1,645 | 852 | 460 | 325 |
| Fmax = M divisions/s | 136.6 | 79.6 | 53.0 | 27.1 |
| Throughput per 1,000 LEs | **70.4** | 60.3 | 42.6 | 21.7 |

- **k = 1 gives the most throughput per area** at every width: halving the register count by
  moving to k = 2 only saves about a third of the LEs but costs 40 % of the clock.
- **k = 4 has the lowest latency in time** at 32 and 64 bit (189 / 472 ns): fewer register stages,
  while the clock has not yet slowed down by the full factor.
- **Larger k is the way to fit wide dividends** (128-bit) and to meet a fixed clock at low cost.

## 9. Comparison with the other dividers

![Throughput per area vs operand width](figures/efficiency_vs_width.svg)

**Table 4 — pipelined (k = 1) against the combinational and sequential restoring dividers
(W / W, unsigned).**

| W | Pipelined LEs | Throughput | × combinational | × sequential | Area × combinational | Area × sequential | Throughput / kLE (pipelined · combinational · sequential) |
|---|---|---|---|---|---|---|---|
| 8 | 244 | 228.0 M/s | 3.7× | 7.4× | 2.8× | 3.3× | **934** · 716 · 421 |
| 16 | 676 | 174.1 M/s | 7.0× | 12.6× | 2.1× | 5.2× | **257** · 79 · 106 |
| 32 | 1,940 | 136.6 M/s | 14.4× | 22.5× | 1.7× | 7.5× | **70.4** · 8.4 · 23.4 |
| 64 | 6,844 | 106.8 M/s | 32.2× | 50.5× | 1.6× | 13.8× | **15.6** · 0.77 · 4.27 |

The pipelined divider is the most efficient divider built so far at every width, and the margin
grows with W: the combinational array's clock falls with the number of rows (≈ 1/W), the pipelined
divider's only with the width of one row. Where single-division latency or minimum area matters,
the combinational (16–301 ns per division) and sequential (73–496 LEs) dividers remain the better
choices.

## 10. Signed operation and mixed widths

| Configuration | LEs (+ memory bits) | Fmax | Note |
|---|---|---|---|
| 32 / 32, k = 1, unsigned → signed | 1,940 → 2,053 (+5.8 %) | 136.6 → 116.4 MHz (−14.8 %) | Signed critical path: \|b\| negation → bit-length encoder in the operand stage (14 levels) |
| 32 / 32, k = 4, unsigned → signed | 1,245 → 1,358 (+9.1 %) | 53.0 → 55.0 MHz | Row stages remain critical |
| 64 / 16, k = 1 | 3,122 (+3,858) | 153.4 MHz | Narrow divisor: short rows, high clock, 66 cycles |
| 16 / 128, k = 1 | 945 (+207) | 97.9 MHz | Wide divisor: 128-bit bit-length encoder limits the clock |
| 128 / 16, k = 4 / k = 8 | 4,292 (+3,770) / 4,332 (+1,728) | 64.2 / 37.8 MHz | 128-bit dividend only with k ≥ 4 |

- **Signed costs no cycles and few LEs, but the operand stage gets slower** when the bit length is
  computed from the negated divisor. The length of |b| can also be computed directly from b, in
  parallel with the negation: WD minus the number of leading sign bits, plus one when b is a
  negative power of two. That would remove the negation from the path; it was not changed after
  testing.
- As in the other dividers, the dividend width sets the number of rows (latency, registers) and the
  divisor width the length of each row (clock).

## 11. On-board results (50 MHz)

**Table 5 — measured on the DE0-Nano.** Every configuration: 145 single operations (81 corner pairs
+ 64 random) and 4 bursts of 256 back-to-back divisions, 1,169 results, 0 errors.

| Configuration | k | Latency L | Burst of 256 (cycles) | Throughput | Board LEs | Memory bits | Worst slack |
|---|---|---|---|---|---|---|---|
| 8 / 8 u | 1 | 10 cyc = 200 ns | 266 | 50.0 M div/s | 1,481 | 20,480 | 0.161 ns |
| 8 / 8 u | 8 | 3 cyc = 60 ns | 259 | 50.0 M div/s | 1,385 | 20,480 | 0.143 ns |
| 16 / 16 s | 1 | 18 cyc = 360 ns | 274 | 50.0 M div/s | 2,061 | 24,732 | 0.107 ns |
| 16 / 16 u | 4 | 6 cyc = 120 ns | 262 | 50.0 M div/s | 1,684 | 24,634 | 0.161 ns |
| 32 / 32 u | 1 | 34 cyc = 680 ns | 290 | 50.0 M div/s | 3,327 | 34,025 | 0.146 ns |
| 32 / 32 s | 1 | 34 cyc = 680 ns | 290 | 50.0 M div/s | 3,428 | 33,998 | 0.153 ns |
| 32 / 32 u | 2 | 18 cyc = 360 ns | 274 | 50.0 M div/s | 2,732 | 33,378 | 0.109 ns |
| 32 / 32 s | 4 | 10 cyc = 200 ns | 266 | 50.0 M div/s | 2,704 | 32,991 | 0.106 ns |
| 64 / 64 u | 1 | 66 cyc = 1.32 µs | 322 | 50.0 M div/s | 8,516 | 71,288 | 0.107 ns |
| 64 / 64 u | 2 | 34 cyc = 680 ns | 290 | 50.0 M div/s | 6,809 | 68,322 | 0.098 ns |
| 64 / 16 s | 2 | 34 cyc = 680 ns | 290 | 50.0 M div/s | 3,985 | 55,055 | 0.135 ns |
| 64 / 16 u | 1 | 66 cyc = 1.32 µs | 322 | 50.0 M div/s | 4,662 | 57,106 | 0.143 ns |
| 128 / 16 u | 4 | 34 cyc = 680 ns | 290 | 50.0 M div/s | 6,211 | 106,170 | 0.110 ns |
| 16 / 128 u | 1 | 18 cyc = 360 ns | 274 | 50.0 M div/s | 2,632 | 73,935 | 0.154 ns |
| 8 / 128 u | 1 | 10 cyc = 200 ns | 266 | 50.0 M div/s | 2,133 | 69,632 | 0.106 ns |

- **One division per clock on silicon**: every burst of 256 divisions took exactly 255 + L + 1
  cycles with zero stall cycles (the bench's FIRST_LAT equals L), so II = 1 for every configuration.
- On the same 50 MHz clock the combinational divider reached 6.25 M div/s at 32 / 32 (8 cycles per
  division) and the sequential restoring divider 1.52 M div/s (33 cycles).
- Board memory bits include the bench's vector RAMs (20–102 kbit) plus the pipeline's RAM-based shift
  registers.

## 12. Figures of merit — comparison baseline

W / W, unsigned, one row per stage.

| W | LEs (+ memory bits) | Fmax = M div/s | Latency | Throughput / area |
|---|---|---|---|---|
| 8 | 244 | 228.0 | 10 cycles = 43.9 ns | 934 M div/s per kLE |
| 16 | 676 (+193) | 174.1 | 18 cycles = 103 ns | 257 |
| 32 | 1,940 (+1,257) | 136.6 | 34 cycles = 249 ns | 70.4 |
| 64 | 6,844 (+5,752) | 106.8 | 66 cycles = 618 ns | 15.6 |

## 13. Conclusions

1. **Pipelining turns the slowest divider into the fastest**: one division per clock at
   107–228 MHz, 4–32× the combinational array's throughput and 7–50× the sequential divider's, for
   1.6–2.8× and 3.3–14× their area.
2. **It is the most area-efficient divider built so far at every width**, and the advantage grows
   with width (15.6 vs 4.3 vs 0.8 M div/s per kLE at 64 bit).
3. **Pipelining buys throughput, not latency**: a single division takes 1.6–2.7× longer than in the
   combinational array.
4. **Rows per stage is a register-vs-clock trade**: k = 1 is the best throughput per area; larger k
   fits wide (128-bit) dividends and gives the lowest latency in time (k = 4).
5. **Quartus implements long pipelines partly in RAM** (37–43 % fewer LEs at 32–64 bit), which must
   be counted with the memory bits.
6. Carrying the divisor's bit length down the pipeline keeps the trimmed rows cheap; testing the raw
   divisor for zero keeps the sign rule off the negation path.

## 14. Limitations

- All timing is worst-case STA (slow 85 °C); the pipelined paths were not delay-probed.
- 128-bit dividends were compiled only with k = 4 and 8; 128 / 128 was not compiled. Signed costs at
  32 / 32 and 64 / 16 only.
- LE counts depend on Quartus' automatic RAM-based shift registers (Section 5.1); the all-register
  comparison exists for 32 / 32 and 64 / 64 at k = 1 only.
- Board tests use 1,169 results per configuration; correctness over the full space rests on
  simulation (exhaustive at 8 / 8).
- The operand-stage improvement for signed configurations (Section 10) was identified but not
  implemented.

## 15. Data sources and reproduction

| Result | File |
|---|---|
| Simulation summary | `../results/sim_summary.csv` |
| Cost/timing sweep (25 configurations) | `../results/quartus_sweep.csv` |
| Shift-register-recognition-off comparison | `../results/quartus_sweep_no_shiftreg_ram.csv` |
| Board builds (cost, slack) | `../results/board_builds.csv` |
| Board latency/throughput | `../results/board_results.csv`, `../results/board/*.json` |
| Combinational / sequential references | `../../shift_and_substract_core/results/`, `../../sequential_divider/results/` |

```bash
python common/scripts/run_questa.py divider/array_divider/sim
/d/Quartus_Prime_Lite/quartus/bin64/quartus_sh -t divider/array_divider/scripts/setup_project.tcl
python common/scripts/quartus_sweep.py divider/array_divider          # fast_sta set in sweep.json
python common/scripts/build_board.py divider/array_divider
python common/host/bench.py divider/array_divider
python divider/array_divider/report/make_figures.py                  # regenerate the figures
```
