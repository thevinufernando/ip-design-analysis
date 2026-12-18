# Combinational Shift-and-Subtract Divider — Evaluation Report

**Project:** `divider/shift_and_substract_core` · **Device:** Cyclone IV E EP4CE22F17C6N (DE0-Nano) ·
**Tools:** Quartus Prime Lite 25.1std, Questa Altera Starter 2025.2 · **Data:** `../results/` ·
**Compared with:** [combinational shift-and-add multiplier](../../../multiplier/shift_and_add_core/report/REPORT.md)

## 1. Summary

The fully unrolled shift-and-subtract (restoring array) divider is functionally correct for every
configuration tested (557,920 simulated vectors, 17,535 hardware results, 0 errors), including the
RISC-V special cases (divide by zero, signed overflow). Its cost and speed follow simple laws:

| Finding | Evidence |
|---|---|
| **Area ≈ 2·WN·WD − WD² LEs** with trimmed first stages (textbook array: 2·WN·WD) | 64 / 64: 4,311 LEs (textbook 8,320); every textbook stage = one subtractor cell + one multiplexer cell per bit |
| **Trimming the first stages halves the area and speeds the divider up — synthesis does not find it** | W / W: −40 to −48 % LEs, +15 to +41 % Fmax; 32 / 32 measured 71.9 ns vs 100.8 ns |
| **Delay ∝ dividend width** (one stage per quotient bit, each waiting for a full borrow ripple) | 8 / 128: 54.6 MHz, 128 / 8: 3.1 MHz; 2.0–5.8 ns per stage (STA), ≈ 2.2 ns per stage measured at 32 / 32 |
| **Half the area of the shift-and-add multiplier, but 1.7–2.1× slower** | 32 / 32: 1,126 vs 2,054 LEs; measured 71.9 vs 34.5 ns |
| **128-bit dividends fit, but run below 3.2 MHz** | 128 / 64: 12,687 LEs (57 % of the device), 1.35 MHz; tested on the board at 46 cycles per division |
| **Real silicon is 30–38 % faster than worst-case STA** | Measured window = 62–70 % of the slow 85 °C prediction for the same placement |
| **Delay is strongly data-dependent; the remainder settles last** | 32 / 32: half the transitions settle by 22.5 ns, the slowest by 71.9 ns; just below the error-free window the failing bits are remainder bits (8 / 8: also the quotient LSB) |
| **Signed costs ≈ 2·(WN + WD) LEs** (four conditional negations) | 32 / 32: +14.7 % LEs, −5.1 % Fmax, +11 % measured delay |

## 2. Design under test

| Module | RTL | Parameters | Role |
|---|---|---|---|
| `div_shift_sub_core` | `rtl/div_shift_sub_core.sv` | `WN`, `WD`, `ARCH` | Unsigned restoring array: `n / d` → `q`, `r` |
| `div_shift_sub` | `rtl/div_shift_sub.sv` | `WN`, `WD`, `SIGNED`, `ARCH` | Signed / unsigned wrapper with the RISC-V / C rules |
| `shift_and_substract_core` | `rtl/shift_and_substract_core.sv` | as above | Analysis top: input registers → divider → output registers |
| `shift_and_substract_board_top` | `board/shift_and_substract_board_top.sv` | + `COMB_CYCLES`, `PROBE` | DE0-Nano bench (result = `{r, q}`) or delay probe |

**Interface.** Dividend `a` (WN bits) and divisor `b` (WD bits), each 8–128 bits independently;
quotient `q` has WN bits and remainder `r` has WD bits. `SIGNED` applies to both operands, as in C
and in RISC-V `DIV`/`DIVU`; mixing a signed and an unsigned operand is not offered (the quotient or
remainder could need an extra bit).

**Algorithm.** Long division, one quotient bit per stage, unrolled into WN stages of logic:

```
rem = 0
for i = WN-1 downto 0:            shift: x = {rem, a[i]}        (bring down the next bit)
    diff = x - d                  subtract (trial)
    q[i] = (diff >= 0)            the borrow IS the quotient bit
    rem  = q[i] ? diff : x        restore: keep x when d did not fit
```

Each stage is a subtractor plus a 2:1 multiplexer, and the subtractor's borrow drives the
multiplexer for every bit of the next partial remainder. A stage therefore cannot start before the
previous stage's borrow has rippled through its whole subtractor: the stages are strictly in
series.

**Architectures.**

| `ARCH` | Name | First stages | Later stages |
|---|---|---|---|
| 0 | Textbook array | Full (WD+1)-bit subtractor | Full (WD+1)-bit subtractor |
| 1 | Trimmed (default) | Stage s holds at most s+1 dividend bits, so it only needs an (s+1)-bit subtractor plus a test that the divisor's upper bits are zero (one prefix chain shared by all stages) | Full (WD+1)-bit subtractor |

Both architectures produce identical results.

**Signed operation and special cases.** Signed division uses sign-magnitude around the unsigned
core: |a| / |b|, then the quotient is negated when the operand signs differ and the remainder takes
the dividend's sign. Each conditional negation is written as `(x ^ {W{neg}}) + neg`, a single adder
with a carry-in. The RISC-V results fall out of this structure:

| Case | Result | How it arises |
|---|---|---|
| Quotient rounding | Truncated toward zero (−7 / 2 = −3, remainder −1) | Sign-magnitude division |
| Divide by zero | q = all ones (−1 signed), r = dividend (its low WD bits when WN > WD) | Every trial subtraction of 0 "fits"; the quotient is not negated when b = 0 (one gate) |
| Signed overflow MIN / −1 | q = MIN, r = 0 | \|MIN\| = 2^(WN−1) still fits as an unsigned WN-bit number |

No `/`, `%` or `*` operator is used in the RTL (0 embedded multipliers in every build).

## 3. Method

| Stage | What is measured | How |
|---|---|---|
| Simulation (Questa) | Functional correctness | Self-checking testbench vs SystemVerilog `/` and `%` on 130-bit signed values plus the RISC-V special cases; exhaustive for 8 / 8, 81 corner pairs (0, 1, 2, −1, MIN, MAX, bit patterns) + 3,000 random pairs otherwise. Half of the random operands get a random bit length (and sign), because two uniform random operands almost always give a quotient of 0 or 1 |
| Analysis compile (Quartus) | Cost and worst-case timing of the divider alone | Divider between input/output registers, data ports as virtual pins; LEs from the fitter, Fmax and critical path from the Timing Analyzer in three corners |
| Board bench (DE0-Nano) | Correctness and system-level latency/throughput on silicon | The shared on-chip bench drives the divider through a handshake wrapper at 50 MHz and counts latency (L) and initiation interval (II); the PC loads operands and reads counters/results over JTAG |
| Delay probe (DE0-Nano) | Real propagation delay | Launch clock + runtime phase-shifted capture clock (156 ps steps); the smallest capture window with 0 errors is the measured delay; a logic-free reference path calibrates the register overhead; STA's prediction is taken from **the same placed design** |

Definitions: **window** = time from the launching clock edge until every captured result bit is
correct (includes register clock-to-output, routing and setup, like an STA data path);
**logic delay** = window(divider) − window(reference path).

For the 128-bit dividends, Quartus' default timing flow took 40 minutes (128 / 16) and exhausted
the PC's memory (128 / 32): its reports list every failing path of a 128-stage chain. The remaining
sweep configurations (including 128 / 32 and 128 / 64) and all board builds were therefore analysed
with the scripted timing analysis only (`--fast-sta`), which gave identical Fmax for all 278
configurations compared with the default flow.

## 4. Verification coverage

| Level | Configurations | Vectors / results | Errors |
|---|---|---|---|
| Simulation | 100 (25 width pairs × signed/unsigned × 2 architectures) | 557,920 (8 / 8 exhaustive, all 65,536 pairs incl. every divide-by-zero and MIN / −1) | 0 |
| Mutation check (deliberately broken copies) | 2 (no divide-by-zero guard on the quotient sign; wrong divisor bits in the trimmed stages) | — | 128 and 448 detected |
| Board bench | 15 (W / W 8–64 u/s, mixed 32/8, 8/32, 64/16, 16/64, 128/16, 128/64, textbook 32/32) | 17,535 results | 0 |
| Delay-probe builds | 8 (functional check at a 157.5 ns window) | 2,048 results | 0 |

Every board result is compared with a Python model of the RISC-V division rules; the DUT class,
operand widths and signedness are read **from the board itself**, so a wrong bitstream cannot pass.
The model was itself checked exhaustively for 8 / 8 (signed and unsigned) against an independent
formula.

## 5. Cost

![Logic elements vs operand width](figures/area_vs_width.svg)

**Table 1 — W / W post-fit logic elements (unsigned; analysis revision).**

| W | Trimmed (ARCH 1) | Textbook (ARCH 0) | Saving | Subtractor cells, textbook | Device use (trimmed) |
|---|---|---|---|---|---|
| 8 | 86 | 143 | −40 % | 71 | 0.4 % |
| 16 | 316 | 544 | −42 % | 271 | 1.4 % |
| 32 | 1,126 | 2,112 | −47 % | 1,055 | 5.0 % |
| 64 | 4,311 | 8,320 | −48 % | 4,159 | 19.3 % |

**Table 2 — Trimmed design, post-fit logic elements for every width pair (unsigned).**

| Dividend WN \ divisor WD | 8 | 16 | 32 | 64 | 128 |
|---|---|---|---|---|---|
| 8 | 86 | 100 | 114 | 149 | 219 |
| 16 | 241 | 316 | 322 | 355 | 423 |
| 32 | 544 | 862 | 1,126 | 1,170 | 1,226 |
| 64 | 1,154 | 1,995 | 3,264 | 4,311 | 4,382 |
| 128 | 2,365 | 4,239 | 7,558 | 12,687 | 17,022¹ |

¹ 128 / 128: synthesis estimate only; the fit (76 % of the device, 128 stages of 129-bit
subtractors) was stopped after 40 minutes.

- **Area law, textbook array.** The subtractor cells are exactly WN·(WD+1) − 1 (one carry-chain
  cell per subtractor bit), and the multiplexers take almost the same number again: a Cyclone IV
  LUT in arithmetic mode cannot also select between two values. Total ≈ 2·WN·WD (64 / 64: 8,320
  vs 8,192), the same area as the shift-and-add multiplier.
- **Area law, trimmed.** For WN ≥ WD the first WD stages shrink from WD+1 to s+1 bits, saving about
  WD²: ≈ 2·WN·WD − WD² (within 3–34 %, closest for large sizes; 128 / 64: 12,687 vs 12,288). For WN < WD every stage is
  trimmed: ≈ WN² plus the divisor's zero test and registers. That is why 8 / 128 needs only 219 LEs.
- **Synthesis does not discover the trimming.** In the textbook array the partial remainder's upper
  bits are constant zero in the first stages, but Quartus keeps the full carry chains: the
  difference is a design decision, not something to leave to the tool.
- **Signed costs ≈ 2·(WN + WD) LEs**: 32 / 32 +166 LEs (+14.7 %), 64 / 16 +124 (+6.2 %), 16 / 64
  +155 (+43.7 %, where the core itself is small). These are the four conditional negations: |a|,
  |b|, ±q and ±r.
- **Feasibility.** Every compiled configuration fits, up to 128 / 64 (57 % of the device). 128 / 128
  would also fit by the synthesis estimate (17,022 LEs, 76 %), but its placement did not finish in
  40 minutes; it was left out, as no larger design would use a combinational 128-bit divider.
- **Test infrastructure overhead** (board builds only): the bench and JTAG link add 1.3–2.5 k LEs
  and 20–115 Kbit of M9K, growing with operand width; the delay probe adds ≈ 0.5–0.7 k LEs and one
  PLL.

## 6. Worst-case timing (Timing Analyzer)

**Table 3 — W / W timing (unsigned, trimmed; register to register).**

| W | Fmax slow 85 °C | Fmax slow 0 °C | Fmax fast 0 °C | Data path slow 85 °C | Logic levels | ns per stage |
|---|---|---|---|---|---|---|
| 8 | 61.6 MHz | 69.0 MHz | 110.6 MHz | 16.2 ns | 16 | 2.02 |
| 16 | 24.9 MHz | 27.9 MHz | 44.0 MHz | 40.1 ns | 35 | 2.51 |
| 32 | 9.46 MHz | 10.6 MHz | 16.6 MHz | 105.6 ns | 72 | 3.30 |
| 64 | 3.32 MHz | 3.74 MHz | 5.77 MHz | 301.1 ns | 148 | 4.71 |
| 128 / 64 | 1.35 MHz | 1.53 MHz | 2.33 MHz | 739.9 ns | 275 | 5.78 |

![Worst-case Fmax vs dividend width](figures/fmax_vs_width.svg)

**Table 4 — Trimmed design, Fmax (slow 85 °C, MHz) for every width pair.**

| Dividend WN \ divisor WD | 8 | 16 | 32 | 64 | 128 |
|---|---|---|---|---|---|
| 8 | 61.6 | 54.6 | 56.7 | 54.9 | 54.6 |
| 16 | 30.8 | 24.9 | 24.4 | 23.8 | 23.5 |
| 32 | 13.4 | 11.1 | 9.46 | 8.99 | 9.13 |
| 64 | 6.26 | 5.04 | 3.91 | 3.32 | 3.23 |
| 128 | 3.11 | 2.49 | 1.83 | 1.35 | not fitted¹ |

- **The dividend width sets the speed.** One stage per quotient bit, strictly in series: Fmax
  halves every time WN doubles. A wider divisor only lengthens each stage's carry chain: going from
  an 8-bit to a 64-bit divisor at WN = 128 raises the stage delay from 2.5 to 5.8 ns.
- **A division stage is slower than a multiplier stage** (2.0–5.8 ns vs ≈ 1.5 ns): the borrow has
  to leave the end of the carry chain and then fan out to the multiplexer of every bit before the
  next stage can start. In the multiplier the rows overlap their carry chains.
- **Trimming also shortens the path**: +15 % (8 / 8) to +41 % (64 / 64) Fmax over the textbook
  array, because the first stages' carry chains are short.
- **Signed** lowers Fmax by 3–13 % (the extra negations before and after the core).

## 7. On-board performance (system level, 50 MHz)

On the board the divider sits in `comb_handshake`: operands are registered, the divider is given
`COMB_CYCLES` clock periods (multicycle path, chosen from the slow 85 °C path plus a 20 % margin),
and `{r, q}` is registered. Latency and initiation interval are counted by the FPGA itself.

**Table 5 — measured on the DE0-Nano (1,169 results each, 0 errors).**

| Configuration | COMB_CYCLES | Latency | II | Throughput | Burst of 256 (cycles) | Board LEs |
|---|---|---|---|---|---|---|
| 8 / 8 u | 1 | 2 cyc = 40 ns | 2 | 25.0 M div/s | 513 | 1,434 |
| 8 / 8 s, 8 / 32 u | 2 | 3 cyc = 60 ns | 3 | 16.7 M div/s | 769 | 1,465–1,477 |
| 16 / 16 (u, s), 16 / 64 s | 3 | 4 cyc = 80 ns | 4 | 12.5 M div/s | 1,025 | 1,710–2,211 |
| 32 / 8 u | 5 | 6 cyc = 120 ns | 6 | 8.33 M div/s | 1,537 | 1,950 |
| 32 / 32 (u, s) | 7 | 8 cyc = 160 ns | 8 | 6.25 M div/s | 2,049 | 2,614–2,777 |
| 32 / 32 textbook | 9 | 10 cyc = 200 ns | 10 | 5.00 M div/s | 2,561 | 3,581 |
| 64 / 16 s | 13 | 14 cyc = 280 ns | 14 | 3.57 M div/s | 3,585 | 3,792 |
| 64 / 64 u | 19 | 20 cyc = 400 ns | 20 | 2.50 M div/s | 5,121 | 6,199 |
| 64 / 64 s | 20 | 21 cyc = 420 ns | 21 | 2.38 M div/s | 5,377 | 6,582 |
| 128 / 16 u | 25 | 26 cyc = 520 ns | 26 | 1.92 M div/s | 6,657 | 6,549 |
| 128 / 64 u | 45 | 46 cyc = 920 ns | 46 | 1.09 M div/s | 11,777 | 15,147 |

- Measured cycle counts equal the design formula **exactly** in every run:
  L = II = COMB_CYCLES + 1 and BURST_CYC = (N−1)·II + L + 1 (e.g. 128 / 64: 255·46 + 46 + 1 = 11,777).
- The system-level figures are conservative: the 32 / 32 divider is given 140 ns but needs 72 ns
  on this chip (Section 8).

## 8. Measured propagation delay vs STA

The probe window is 160 ns, so only dividers with a worst-case path well below that could be
measured (dividends up to 32 bit).

![Measured delay vs STA corners](figures/delay_vs_sta.svg)

**Table 6 — delay-probe results (room temperature, one board).** STA columns are the Timing
Analyzer's predicted window for the *same placement*.

| Configuration | Measured window | Logic delay | 50 % / 90 % settled² | STA fast 0 °C | STA slow 0 °C | STA slow 85 °C | Measured / slow 85 °C | Measured / fast 0 °C |
|---|---|---|---|---|---|---|---|---|
| 8 / 8 | 14.22 ns | 12.97 | 7.5 / 10.5 | 12.54 | 19.99 | 22.23 | 64 % | 1.13 |
| 8 / 32 | 14.84 ns | 13.75 | 3.9 / 7.5 | 13.45 | 21.46 | 24.06 | 62 % | 1.10 |
| 16 / 16 | 28.75 ns | 27.81 | 12.5 / 22.5 | 26.33 | 41.58 | 46.45 | 62 % | 1.09 |
| 16 / 64 | 31.09 ns | 30.31 | 10.0 / 20.0 | 28.69 | 45.08 | 50.42 | 62 % | 1.08 |
| 32 / 8 | 56.41 ns | 55.78 | 35.0 / 47.5 | 48.86 | 77.24 | 86.36 | 65 % | 1.15 |
| 32 / 32 | 71.88 ns | 70.78 | 22.5 / 52.5 | 64.93 | 101.57 | 114.05 | 63 % | 1.11 |
| 32 / 32 signed | 79.69 ns | 78.59 | 25.0 / 55.0 | 67.32 | 105.06 | 118.26 | 67 % | 1.18 |
| 32 / 32 textbook | 100.78 ns | 99.69 | 20.0 / 70.0 | 83.21 | 128.20 | 144.53 | 70 % | 1.21 |

² Window after which at most 50 % / 10 % of the input transitions still fail (2.5 ns resolution
outside the fine-sweep region).

- **STA is safe and pessimistic by 1.4–1.6×.** The measured window is 62–70 % of the slow 85 °C
  prediction, the same margin as for the multipliers (55–73 %).
- **The fast-corner model is never reached**: the silicon is 8–21 % slower than the fast 0 °C
  prediction, most for the longest chains (textbook 32 / 32: 1.21).
- **Measured per-stage delay** ≈ 1.8 ns at 8 / 8 and 16 / 16, 2.2 ns at 32 / 32 (STA 3.3 ns).

### 8.1 Data-dependent delay

![Settling curves](figures/settling_curves.svg)

A restoring stage only produces its worst-case delay when its borrow has to ripple through the
whole subtractor and then change the multiplexers, which few operand pairs cause in every stage:

- **32 / 32:** half the transitions settle by 22.5 ns, 90 % by 52.5 ns, the slowest by 71.9 ns.
- **8 / 32** settles fastest (half by 3.9 ns): every stage is trimmed to at most 8 bits.
- **32 / 8** has the least spread (35.0 / 47.5 / 56.4 ns): with an 8-bit divisor every stage's
  borrow ripple is short, so the delay is set by the 32 stages, which nearly every operand pair
  exercises.
- **The textbook array** settles its typical transitions as fast as the trimmed one (50 % by
  20.0 ns) but has a much longer tail (100.8 ns): its first stages carry full-width chains that a
  rare operand pair exercises end to end.
- **The remainder settles last.** Just below the error-free window the failing bits are remainder
  bits (32 / 32: remainder bit 10; 16 / 16: remainder bits 1–7; 8 / 8: remainder bits 1–7 and the
  quotient LSB): the quotient bits are the stages' borrows, while the remainder comes out of the last
  stage's multiplexers one step later.

### 8.2 Architecture and signedness on silicon

| 32 / 32 | Measured window | STA slow 85 °C (same build) | Analysis LEs |
|---|---|---|---|
| Trimmed, unsigned | 71.9 ns | 114.0 ns | 1,126 |
| Textbook, unsigned | 100.8 ns (+40 %) | 144.5 ns | 2,112 (+88 %) |
| Trimmed, signed | 79.7 ns (+11 %) | 118.3 ns | 1,292 (+15 %) |

The hardware confirms the Timing Analyzer's ranking: trimming is a pure gain, and signed support
costs about one tenth in delay.

## 9. Comparison with the combinational shift-and-add multiplier

Both are fully unrolled arrays of W adder/subtractor stages on the same device (W × W multiplier,
unsigned, RSHIFT; W / W divider, unsigned, trimmed).

| W | Divider LEs | Multiplier LEs | Divider Fmax | Multiplier Fmax | Divider measured | Multiplier measured | Divider area–delay³ | Multiplier area–delay³ |
|---|---|---|---|---|---|---|---|---|
| 8 | 86 | 132 | 61.6 MHz | 75.0 MHz | 14.2 ns | 8.4 ns | 1.39 k | 1.75 k |
| 16 | 316 | 511 | 24.9 MHz | 41.9 MHz | 28.8 ns | 15.2 ns | 12.7 k | 12.3 k |
| 32 | 1,126 | 2,054 | 9.46 MHz | 20.6 MHz | 71.9 ns | 34.5 ns | 119 k | 100 k |
| 64 | 4,311 | 8,215 | 3.32 MHz | 9.8 MHz | — | 75.2 ns | 1.30 M | 838 k |

³ LEs × STA slow 85 °C data path (LE·ns).

- **The divider is about half the size** (trimmed: 52–65 % of the multiplier) but **1.2–3.0×
  slower in STA and 1.7–2.1× slower on silicon**, and the gap grows with W: division stages cannot
  overlap, multiplier rows can.
- **Area–delay products are within 20 % up to 32 bit**; at 64 bit the divider is 1.5× worse. Both
  grow by roughly 8–11× per doubling of W (≈ W³), the baseline the sequential restoring and
  non-restoring dividers have to improve on.

## 10. Conclusions

1. The unrolled shift-and-subtract divider is correct, including all RISC-V special cases, and
   predictable: **area ≈ 2·WN·WD − WD² LEs, delay ≈ 2–6 ns (worst case) per dividend bit.**
2. **Trimming the first stages is essential and must be written explicitly**: it halves the area
   and makes the divider up to 41 % faster, and Quartus does not find it on its own.
3. It fits up to 128 / 64 on this device, but a 64-bit division already needs ≈ 300 ns worst case
   (≈ 3.3 MHz), and 128-bit dividends run below 3.2 MHz: for wide operands the combinational form is
   impractical, which motivates the sequential and faster dividers that follow.
4. On real silicon the divider is 30–38 % faster than the worst-case sign-off; the delay depends
   strongly on the operands, and the remainder is the last output to settle.
5. Compared with the shift-and-add multiplier, division costs about half the logic but twice the
   time per operation, because every stage must wait for the previous stage's borrow decision.

## 11. Limitations

- Hardware delays come from **one board at room temperature**; die-to-die and temperature variation
  are not covered (STA corners bound them).
- The delay probe can only measure paths well below 160 ns: no measured delay for dividends of 64
  bits or more.
- The probe measures the probe build's placement, which differs from the analysis build;
  comparisons in Section 8 therefore use STA of the same probe build.
- Delays are measured over random operand transitions (1,024 per fine point); a rarer, slower
  transition could exist, so the measured window is a lower bound on the true worst case.
- 50 % / 90 % settling points have 2.5 ns resolution outside the fine-sweep region.
- 128 / 128 has a synthesis estimate only (fit stopped after 40 minutes); signed configurations
  were compiled at three width pairs only (32 / 32, 64 / 16, 16 / 64).

## 12. Data sources and reproduction

| Result | File |
|---|---|
| Simulation summary | `../results/sim_summary.csv` |
| Cost/timing sweep (32 configurations) | `../results/quartus_sweep.csv` |
| Board builds (cost, slack, probe STA windows) | `../results/board_builds.csv` |
| Board latency/throughput | `../results/board_results.csv`, `../results/board/*.json` |
| Measured delays and settling curves | `../results/delay_results.csv`, `../results/delay/*.json` |
| Multiplier reference | `../../../multiplier/shift_and_add_core/results/` |

```bash
python common/scripts/run_questa.py divider/shift_and_substract_core/sim
/d/Quartus_Prime_Lite/quartus/bin64/quartus_sh -t divider/shift_and_substract_core/scripts/setup_project.tcl
python common/scripts/quartus_sweep.py divider/shift_and_substract_core          # add --fast-sta for 128-bit dividends
python common/scripts/build_board.py divider/shift_and_substract_core
python common/host/bench.py divider/shift_and_substract_core
python common/host/delay_sweep.py divider/shift_and_substract_core
python divider/shift_and_substract_core/report/make_figures.py                  # regenerate the figures
```
