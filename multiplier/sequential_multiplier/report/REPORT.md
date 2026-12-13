# Sequential Shift-and-Add Multipliers — Evaluation Report

**Project:** `multiplier/sequential_multiplier` · **Device:** Cyclone IV E EP4CE22F17C6N (DE0-Nano) ·
**Tools:** Quartus Prime Lite 25.1std, Questa Altera Starter 2025.2 · **Data:** `../results/` ·
**Compared with:** [combinational shift-and-add report](../../shift_and_add_core/report/REPORT.md)

## 1. Summary

Three sequential versions of the shift-and-add multiplier were built and evaluated: the textbook
design (v1), the single-adder design (v2) and a radix-2^k design that retires k multiplier bits per
cycle (v3, k = 1, 2, 4, 8). All are correct in every configuration tested (220 simulation
configurations, 36,112 hardware results, 0 errors) and their measured cycle counts match the
design equations exactly.

| Finding | Evidence |
|---|---|
| **Sequential designs are 18–39× smaller than the combinational array at 32–64 bits** and make 128×128 possible | 32×32: 115 LEs (v2) vs 2,054; 128×128: 405 LEs vs ≈33,000 (does not fit) |
| **v2 dominates v1**: smaller at every width, faster from 32 bits on | 27–39 % fewer LEs; 128×128 Fmax 96 vs 61 MHz |
| **v2's cost is set by its registers**, not its logic | LEs ≈ 3W + 10 — three W-bit registers plus control |
| **Radix 2^k trades area for latency with diminishing returns** | 32×32, k = 1→8: 150 → 82 ns per product for 115 → 575 LEs |
| **Best area × time is v2 (k = 1) up to 64 bits, k = 2 at 128 bits** | 128×128 area–delay product: k = 2 499 vs k = 1 543 k LE·ns |
| **Sequential is 3–4× slower per product but 5–9× more efficient** than the combinational array | 64×64: 442 vs 102 ns, 10.7 vs 1.2 Mops/s per kLE |
| **How add/subtract is written decides the signed overhead** | First RTL: +30 % LEs, −32 % Fmax for signed v2; final RTL: +1 LE, −6 % |
| **Operand swap is a trade-off here, not free** | v2 8×128: 9 cycles at 280 LEs vs 129 cycles at 166 LEs |

## 2. Designs under test

All three share one top level, `rtl/sequential_multiplier.sv`, with parameters `WA`, `WB`
(8…128), `A_SIGNED`, `B_SIGNED`, `VARIANT`, `BITS_PER_CYCLE` and `AUTO_SWAP`, and the project's
standard handshake. With `AUTO_SWAP = 1` the narrower operand becomes the multiplier, whose width
W_Q sets the number of iterations.

| Variant | RTL | Datapath per cycle | Registers | Cycles (L = II) |
|---|---|---|---|---|
| v1 textbook | `rtl/v1_textbook/` | product += multiplicand (if multiplier bit = 1); multiplicand ≪ 1; multiplier ≫ 1 | multiplicand 2W, product 2W, multiplier W | W_Q + 1 |
| v2 single adder | `rtl/v2_single_adder/` | {hi, lo} = {hi ± (lo[0] ? multiplicand : 0), lo} ≫ 1 | multiplicand W, hi W, lo W (multiplier → product) | W_Q + 1 |
| v3 radix 2^k | `rtl/v3_radix/` | k chained v2 steps, k bits retired | as v2 | W_Q / k + 1 |

```
v1:  [multiplicand 2W] --<<1                      v2:  [multiplicand W] (fixed)
            |                                                  |
     [ 2W-bit adder ] <-- multiplier[0]                 [ (W+1)-bit adder ] <-- lo[0]
            |                                                  |
     [ product   2W ]                                   [ hi W | lo W ] -->>1
```

The "+1" cycle is the load of the operand registers on the accepting clock edge. v3 with k = 1 is
structurally identical to v2, and k = W would be the fully combinational array — the radix
parameter spans the whole design space between the two earlier reports.

## 3. Method

| Stage | What is measured | How |
|---|---|---|
| Simulation (Questa) | Functional correctness, exact latency and initiation interval, handshake behaviour | Self-checking testbench: scoreboard vs `*` golden model; latency L and interval II checked against an independent formula; random backpressure (output must hold); reset in mid-operation |
| Analysis compile (Quartus) | Cost and worst-case timing | `sequential_multiplier` alone, all ports except `clk` virtual; LEs from the fitter, Fmax from the Timing Analyzer (three corners) |
| Board bench (DE0-Nano) | Correctness and cycle counts on silicon | Design connected directly to the on-chip bench at 50 MHz; FPGA cycle counters measure L and II; results checked against a Python big-integer model |

Derived metrics: **time per product** = cycles / Fmax (slow 85 °C), the latency of one
multiplication at the highest safe clock; **throughput** = Fmax / cycles (one unit, not
pipelined); **area–delay product (ADP)** = LEs × time per product.

Unlike the combinational designs, the delay probe was not used: every path in a sequential design
is a normal single-cycle register-to-register path, so its speed is fully described by Fmax.

## 4. Verification coverage

| Level | Configurations | Checked results | Errors |
|---|---|---|---|
| Simulation, v1 and v2 | 72 (2 variants × 9 width pairs × 4 sign combinations) | 681,376 | 0 |
| Simulation, radix 2^k | 144 (k = 1, 2, 4, 8 × 9 width pairs × 4 sign combinations) | 1,362,752 | 0 |
| Simulation, operand swap disabled | 4 | 9,652 | 0 |
| Board bench | 16 (all three variants, 8–128 bit, signed/unsigned/mixed, swap on/off) | 36,112 | 0 |

Width pairs cover 8, 16/32, 64 and 128 bits in both operand positions; 8×8 is exhaustive. Three
deliberately broken versions were run to confirm the testbench catches each bug class: wrong signed
subtract, one iteration too many, and a result dropped under backpressure — all were detected.

## 5. Cost

![Logic elements vs operand width](figures/area_vs_width.svg)

**Table 1 — W×W post-fit LEs (unsigned).** Registers in brackets.

| W | v1 | v2 (= k 1) | k = 2 | k = 4 | k = 8 | combinational array |
|---|---|---|---|---|---|---|
| 8 | 55 (47) | 40 (31) | 56 | 90 | 157 | 132 |
| 16 | 98 (88) | 66 (56) | 97 | 162 | 292 | 511 |
| 32 | 178 (169) | 115 (105) | 179 | 308 | 575 | 2,054 |
| 64 | 339 (330) | 212 (202) | 340 | 596 | 1,111 | 8,215 |
| 128 | 669 (651) | 405 (395) | 662 | 1,179 | 2,206 | ≈33,000 — no fit |

- **Sequential cost is linear in W; the array's is quadratic.** v2 grows from 40 to 405 LEs over
  8→128 bits (×10 for ×16 width); the combinational array grows ×250.
- **v2 is register-bound: LEs ≈ 3W + 10.** Its three W-bit registers (multiplicand, hi, lo) plus
  the counter and FSM account for almost every LE; the (W+1)-bit adder and its AND gates are packed
  into the same LEs as the registers (LUT and flip-flop of one LE).
- **v1 ≈ 5W + 10**: its multiplicand and product registers are 2W bits each, for a 2W-bit adder of
  which at most W+1 bits do useful work in any cycle. v2 removes exactly this waste: **27–39 % fewer
  LEs** (more at larger W) at the same cycle count.
- **Each extra radix stage costs ≈ 2(W+1) LEs** (an adder plus its partial-product ANDs, no longer
  hidden behind registers): 32×32 grows 115 → 179 → 308 → 575 for k = 1, 2, 4, 8. The same model at
  k = W gives 3W + 2(W−1)(W+1) ≈ 2W² — the combinational array, as measured.
- k = 2 costs the same as v1 (179 vs 178 at 32×32) but needs half the cycles.

## 6. Worst-case timing

![Fmax vs operand width](figures/fmax_vs_width.svg)

**Table 2 — Fmax, slow 85 °C corner (MHz).**

| W | v1 | v2 (= k 1) | k = 2 | k = 4 | k = 8 | combinational |
|---|---|---|---|---|---|---|
| 8 | 337.9 | 317.9 | 226.1 | 125.9 | 74.6 | 75.0 |
| 16 | 260.1 | 256.8 | 198.6 | 121.5 | 70.4 | 41.9 |
| 32 | 163.0 | 219.7 | 153.1 | 96.0 | 60.9 | 20.7 |
| 64 | 109.6 | 147.2 | 108.2 | 80.4 | 59.9 | 9.8 |
| 128 | 60.7 | 96.2 | 86.3 | 65.7 | 48.5 | — |

- **v1 and v2 are limited by the length of one carry chain.** v1's chain is 2W bits, v2's W+1:
  at 128 bits the critical data paths are 16.4 ns and 10.3 ns, so v2 runs 58 % faster. At 8–16 bits the
  adder is short and control logic dominates, and v1 is marginally faster.
- **Radix k adds one LUT level per stage** (logic levels = k + 1): at 32×32 the data path grows
  4.5 → 6.4 → 10.3 → 16.4 ns for k = 1, 2, 4, 8, i.e. ≈1.5–2.0 ns per extra stage. Doubling k halves
  the cycles but lengthens the period, which is why returns diminish.
- **Everything except radix-8 at 128 bits meets the 50 MHz board clock** in the worst case — that
  one board build indeed failed timing (slack −0.97 ns) and was not tested on hardware.

## 7. Latency, throughput and the radix design space

![Area vs latency](figures/area_latency_tradeoff.svg)

**Table 3 — time per product at Fmax (ns) and area–delay product (k LE·ns).**

| W | | v1 | v2 | k = 2 | k = 4 | k = 8 | combinational |
|---|---|---|---|---|---|---|---|
| 32 | time | 202.5 | 150.2 | 111.0 | 93.7 | 82.1 | 48.4 |
| | ADP | 36.0 | **17.3** | 19.9 | 28.9 | 47.2 | 99.5 |
| 64 | time | 592.8 | 441.7 | 304.9 | 211.3 | 150.4 | 101.7 |
| | ADP | 201.0 | **93.6** | 103.7 | 126.0 | 167.1 | 835.7 |
| 128 | time | 2,123.8 | 1,340.3 | 753.3 | 502.5 | 350.3 | — |
| | ADP | 1,420.8 | 542.8 | **498.7** | 592.5 | 772.8 | — |

- **v1 is never on the Pareto front**: v2 is both smaller and faster at 32 and 128 bits, so the
  textbook design has no reason to be used except as a teaching step.
- **The radix designs form the front between v2 and the combinational array.** Each step to the
  right buys latency with area: at 32×32, going from k = 1 to k = 8 makes a product 1.8× faster for
  5× the LEs.
- **The optimum for area × time is small k.** v2 has the lowest ADP up to 64 bits; at 128 bits k = 2
  wins, because a 129-bit carry chain is already long and a second stage adds relatively little
  delay (Fmax 96 → 86 MHz while the cycles halve).
- **If latency matters most**, the combinational array is fastest where it fits (1.5–1.7× faster
  than radix-8), and radix-8 is the fastest option at 128 bits (350 ns).

## 8. Sequential vs combinational

![Efficiency vs operand width](figures/efficiency_vs_width.svg)

**Table 4 — v2 (best sequential) against the combinational array.**

| W | LEs (v2 / array) | time per product (v2 / array) | throughput per kLE (v2 / array) | ADP gain |
|---|---|---|---|---|
| 8 | 40 / 132 (3.3× smaller) | 28.3 / 13.3 ns | 883 / 568 Mops/s | 1.6× |
| 16 | 66 / 511 (7.7×) | 66.2 / 23.9 ns | 229 / 82 | 2.8× |
| 32 | 115 / 2,054 (18×) | 150.2 / 48.4 ns | 57.9 / 10.1 | 5.8× |
| 64 | 212 / 8,215 (39×) | 441.7 / 101.7 ns | 10.7 / 1.2 | 8.9× |
| 128 | 405 / no fit | 1,340 ns / — | 1.85 / — | — |

The array is 2–4× faster per product, but the sequential design does the same work in 3–39× less
area, so its efficiency (products per second per logic element) is 1.6–9× higher and the gap widens
with W: the array's ADP grows as W³, the sequential design's close to W² (×4–6 per doubling of W). For any multiplier that is not
on a latency-critical path, the sequential v2 is the better use of the device.

## 9. Signed operation and the add/subtract formulation

Two's-complement multiplication subtracts the partial product of the multiplier's sign bit in the
last iteration, so the sequential adder must be able to add *and* subtract. How that is written in
RTL turned out to matter more than the algorithm:

**Table 5 — 32×32 signed v2 under three RTL formulations (same function).**

| RTL formulation | LEs | Fmax | vs unsigned (115 LEs, 220 MHz) |
|---|---|---|---|
| `sub ? x − y : x + y` | 150 | 148.4 MHz | +30 % LEs, −32 % Fmax |
| `x + (y ^ {W{sub}}) + sub` | 117 | 180.5 MHz | +2 %, −18 % |
| … and `sub` from a register (last-iteration flag computed one cycle early) | **116** | **207.5 MHz** | **+1 %, −6 %** |

- The conditional form makes synthesis build an adder, a subtractor and a multiplexer. Writing the
  subtraction as "invert and add 1" gives one adder with a carry-in; the inversion (XOR) merges into
  the LUT that already forms the partial product, so it costs nothing.
- Decoding `sub` from the iteration counter put a compare in front of every adder bit; taking it from
  a flip-flop removed that logic level.
- **v1 cannot hide the XOR** (+65 LEs = +37 % when signed, Fmax −4 %): its adder input is the
  multiplicand register itself, with no partial-product LUT to merge into, so each of its 2W adder bits
  needs an extra LUT. The radix designs behave like v2 (k = 4, 32×32: 308 LEs signed and unsigned).

## 10. Operand swap

Multiplication is commutative, so either operand can drive the iterations. In the combinational
array, putting the narrower operand on the multiplier side was free. In a sequential design it
changes **both** the cycle count (multiplier width) and the adder width (multiplicand width):

**Table 6 — 8×128 (analysis compile, slow 85 °C).**

| Design | Multiplier | Cycles | Fmax | Time per product | LEs |
|---|---|---|---|---|---|
| v1 | 8-bit (swap) | 9 | 104.8 MHz | 85.9 ns | 295 |
| v1 | 128-bit | 129 | 103.8 MHz | 1,243 ns | 420 |
| v2 | 8-bit (swap) | 9 | 96.8 MHz | 93.0 ns | 280 |
| v2 | 128-bit | 129 | 330.8 MHz | 390.0 ns | 166 |
| k = 8 | 8-bit (swap) | 2 | 48.9 MHz | 40.9 ns | 2,082 |
| k = 8 | 128-bit | 17 | 73.6 MHz | 231.0 ns | 281 |

- **v1: swap wins on both counts** (14× faster *and* 30 % smaller), because v1's register sizes
  depend on the multiplier width.
- **v2 / radix: swap is a trade-off.** It cuts the time per product 4–6×, but a 128-bit multiplicand
  needs a 129-bit adder instead of a 9-bit one (v2: +69 % LEs; k = 8: 7.4× the LEs). Without swap,
  v2 8×128 runs at 331 MHz with only 166 LEs.
- On the board, v2 8×64 measured 9 cycles with swap and 65 without, exactly as designed.

## 11. On-board results (50 MHz)

**Table 7 — measured on the DE0-Nano.** Every configuration: 209 single operations (81 corner pairs
+ 128 random) and 8 bursts of 256 back-to-back operations, all results checked.

| Configuration | Latency = II (cycles) | Latency at 50 MHz | Throughput | Board LEs |
|---|---|---|---|---|
| v1 8×8 u, v2 8×8 s | 9 | 180 ns | 5.56 Mops/s | 1,352–1,368 |
| v1 32×32 s, v2 32×32 u | 33 | 660 ns | 1.52 Mops/s | 1,539–1,637 |
| v1 64×64 u, v2 64×64 s | 65 | 1.30 µs | 0.77 Mops/s | 1,913–1,991 |
| v1 128×128 u, v2 128×128 u | 129 | 2.58 µs | 0.39 Mops/s | 2,689–2,827 |
| v2 128×16 s×u (swap: 16 iterations) | 17 | 340 ns | 2.94 Mops/s | 2,373 |
| v2 8×64 u×s, swap / no swap | 9 / 65 | 180 ns / 1.30 µs | 5.56 / 0.77 Mops/s | 1,761 / 1,660 |
| k = 2 32×32 u | 17 | 340 ns | 2.94 Mops/s | 1,612 |
| k = 4 32×32 s | 9 | 180 ns | 5.56 Mops/s | 1,748 |
| k = 8 32×32 u | 5 | 100 ns | 10.0 Mops/s | 1,984 |
| k = 8 64×64 s | 9 | 180 ns | 5.56 Mops/s | 2,803 |
| k = 4 128×128 u | 33 | 660 ns | 1.52 Mops/s | 3,475 |
| k = 8 128×128 u | — | — | — (fails timing at 50 MHz) | 4,516 |

- **Cycle counts match the design equation exactly** in all 16 configurations: L = II = W_Q/k + 1,
  and every 256-operation burst took (N−1)·II + L + 1 cycles (e.g. 128×128: 255·129 + 129 + 1 =
  33,025). Each design also reports its expected latency through the bench, and the two agree.
- Board LEs include ≈1.3–2.3 k LEs of test bench and JTAG link (growing with operand width); the
  multipliers themselves are the analysis-compile figures in Table 1.
- At the fixed 50 MHz board clock the faster variants are clock-limited: v2 32×32 could run at
  220 MHz (150 ns per product) instead of the 660 ns measured here.

## 12. Figures of merit — comparison baseline

W×W, unsigned, slow 85 °C. Best value per row in bold.

| W | Design | LEs | Fmax (MHz) | Cycles | Time per product | ADP (k LE·ns) | Throughput / kLE |
|---|---|---|---|---|---|---|---|
| 32 | combinational array | 2,054 | 20.7 | 1 | **48.4 ns** | 99.5 | 10.1 |
| 32 | v1 | 178 | 163.0 | 33 | 202.5 ns | 36.0 | 27.7 |
| 32 | v2 | **115** | 219.7 | 33 | 150.2 ns | **17.3** | **57.9** |
| 32 | radix k = 8 | 575 | 60.9 | 5 | 82.1 ns | 47.2 | 21.2 |
| 64 | combinational array | 8,215 | 9.8 | 1 | **101.7 ns** | 835.7 | 1.2 |
| 64 | v2 | **212** | 147.2 | 65 | 441.7 ns | **93.6** | **10.7** |
| 64 | radix k = 8 | 1,111 | 59.9 | 9 | 150.4 ns | 167.1 | 6.0 |
| 128 | v2 | **405** | 96.2 | 129 | 1,340 ns | 542.8 | 1.85 |
| 128 | radix k = 2 | 662 | 86.3 | 65 | 753.3 ns | **498.7** | **2.01** |
| 128 | radix k = 8 | 2,206 | 48.5 | 17 | **350.3 ns** | 772.8 | 1.29 |

These are the values the next architectures (Booth recoding, carry-save trees, pipelining, DSP
blocks) are measured against.

## 13. Conclusions

1. **v2 (single adder) is the reference sequential multiplier**: smallest (≈3W + 10 LEs), fastest
   clock, lowest area–delay product up to 64 bits and highest efficiency — v1 is strictly worse.
2. **Sequential designs move the multiplier from quadratic to linear cost**, which makes 128×128
   practical (405 LEs, 1.8 % of the device) and is 5–9× more efficient than the combinational array
   from 32 bits on.
3. **Radix 2^k is the latency knob**: it covers the space between v2 and the array, with diminishing
   returns (period grows ≈1.5–2 ns per stage); k = 2 is the efficiency optimum at 128 bits, larger k
   only when latency is the goal.
4. **RTL formulation is a design decision**: writing add/subtract as one adder with carry-in and
   registering the control removed a 30 % area / 35 % frequency penalty for signed operands.
5. **Operand swap must be decided per architecture**: free in the array and in v1, a latency-vs-area
   trade-off in v2 and the radix designs.

## 14. Limitations

- Time per product and throughput are derived from worst-case STA (slow 85 °C); the board only
  confirms the cycle counts at a fixed 50 MHz clock — real silicon would run faster (the
  combinational report measured 29–45 % margin at room temperature).
- Throughput figures are for one non-pipelined unit; a design accepting a new operation every cycle
  (pipelined array) is a later architecture.
- The analysis sweep covers W×W unsigned for all variants; signed and swapped cases were compiled at
  selected widths only (32×32 and 8×128).
- Radix-8 128×128 does not meet 50 MHz and was not tested on the board.

## 15. Data sources and reproduction

| Result | File |
|---|---|
| Simulation summary | `../results/sim_summary.csv` |
| Cost/timing sweep (39 configurations) | `../results/quartus_sweep.csv` |
| Board builds (cost, slack) | `../results/board_builds.csv` |
| Board latency/throughput | `../results/board_results.csv`, `../results/board/*.json` |
| Combinational comparison data | `../../shift_and_add_core/results/quartus_sweep.csv` |

```bash
python common/scripts/run_questa.py multiplier/sequential_multiplier/sim
python common/scripts/quartus_sweep.py multiplier/sequential_multiplier
python common/scripts/build_board.py multiplier/sequential_multiplier
python common/host/bench.py multiplier/sequential_multiplier
python multiplier/sequential_multiplier/report/make_figures.py      # regenerate the figures
```
