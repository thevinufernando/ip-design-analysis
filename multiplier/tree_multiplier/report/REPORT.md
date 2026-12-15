# Wallace and Dadda Tree Multipliers — Evaluation Report

**Project:** `multiplier/tree_multiplier` · **Device:** Cyclone IV E EP4CE22F17C6N (DE0-Nano) ·
**Tools:** Quartus Prime Lite 25.1std, Questa Altera Starter 2025.2 · **Data:** `../results/` ·
**Compared with:** [shift-and-add](../../shift_and_add_core/report/REPORT.md) ·
[sequential](../../sequential_multiplier/report/REPORT.md) ·
[array](../../array_multiplier/report/REPORT.md)

## 1. Summary

The tree multipliers keep the array multiplier's partial products and carry-save adders but
arrange the adders as a **tree**: all partial-product bits are compressed column by column in a
logarithmic number of stages instead of W rows in series. Both classic schedules were built in one
parameterized design — **Wallace** (reduce as much as possible in every stage) and **Dadda**
(reduce only as much as needed). Both are correct in every configuration tested (200 simulation
configurations, 31,598 hardware results, 0 errors).

| Finding | Evidence |
|---|---|
| **The fastest multipliers built so far**, and the gap grows with W | 64×64 measured: Dadda 16.7 ns, Wallace 18.8 ns, array 46.6 ns, shift-and-add 75.2 ns |
| **Logarithmic depth**: 4, 6, 8, 10, 11 stages for W = 8 … 128 (array: W−1 rows) | Logic levels 6–11 for 8…64 bits (array: 8–81) |
| **…at the array's cost or slightly less** | 64×64: 11,069 (Dadda) / 11,494 (Wallace) vs 12,149 LEs; still ≈1.3–1.4× the shift-and-add array at 32–64 bits |
| **Dadda is smaller than Wallace and usually faster** | 4–14 % fewer LEs, 4–8 % higher Fmax; 4–9× fewer half adders, 8–36 % longer final adder |
| **Delay is almost data-independent** | 64×64 Dadda: slowest transition 1.6 ns after the 90 % point (array 4.1 ns, shift-and-add 22.7 ns) |
| **A 64×64 multiply fits in one 20 ns cycle on the board** (Dadda) | Every Dadda configuration: latency 2 cycles = 25 Mops/s at 50 MHz |
| **Area–delay product ≈3× better than the array at 64×64**, still 2× above the sequential v2 | 64×64: 191 / 214 vs 601 vs 94 k LE·ns |
| Signed (Baugh-Wooley) costs ≤ 1.1 % LEs and ≤ 1.1 % Fmax | 32×32, all sign combinations |

## 2. Design under test

`rtl/tree_mult_core.sv` (core), `rtl/tree_mult.sv` (wrapper), `rtl/tree_multiplier.sv` (analysis
top), `scripts/tree_schedule.py` (Python reference model of the schedules). Parameters: `WA`, `WB`
(8…128), `A_SIGNED`, `B_SIGNED`, `TREE` (0 Wallace, 1 Dadda).

```
1. partial products: dot m_i & q_j in column i+j  (+ Baugh-Wooley inverted dots and constant,
                     exactly as in the array multiplier); column heights rise to min(WA, WB)
2. reduction stages: in every column, full adders (3 dots -> sum here + carry to the next column)
                     and half adders (2 dots -> sum + carry), all adders of a stage in parallel,
                     until every column holds at most 2 dots
3. final adder:      the two remaining rows are added with the FPGA carry chain ('+')
```

- **Wallace (greedy).** In every stage each column gets ⌊h/3⌋ full adders and a half adder if two
  dots remain. Heights shrink by about 1/3 per stage.
- **Dadda (lazy).** The stage targets are the sequence 2, 3, 4, 6, 9, 13, 19, 28, 42, 63, 94, 141
  (each ≈1.5× the previous). In each stage, every column is reduced *only* down to the target,
  taking into account the carries arriving from the column on its right. Adders are therefore
  placed as late as possible.
- **Schedule at elaboration.** Constant functions in the RTL compute, for every stage and column,
  the height and the number of full and half adders (packed tables of 8-bit entries); generate
  loops then instantiate and wire the adders. The RTL schedule was checked against the Python
  model (stage, full-adder and half-adder counts identical for 7 width/tree combinations), and the
  model checks all 200 width × sign × tree combinations for valid schedules.
- **No operand swap.** Unlike the array, a tree's dot diagram has the same column heights
  whichever operand is the multiplier, so swapping changes nothing.
- **Implementation note.** Each next column is built with one statement (shifted slices of the
  pass-through dots, sums and carries OR-ed together). A first version wired it bit by bit with a
  generate block per bit position, which made a 32×32 compile take 18–28 min; the rewrite compiles
  in 30–40 s with an identical netlist (same LEs and Fmax).

**Table 1 — reduction schedule (W×W, unsigned; from the model, identical in the RTL).**

| W | Stages | Wallace FA / HA | Dadda FA / HA | Final adder bits (W / D) | Array rows |
|---|---|---|---|---|---|
| 8 | 4 | 36 / 25 | 35 / 7 | 11 / 15 | 7 |
| 16 | 6 | 196 / 78 | 195 / 15 | 25 / 31 | 15 |
| 32 | 8 | 900 / 216 | 899 / 31 | 55 / 63 | 31 |
| 64 | 10 | 3,844 / 552 | 3,843 / 63 | 117 / 127 | 63 |
| 128 | 11 | 15,876 / 1,136 | 15,875 / 127 | 244 / 255 | 127 |

- **Both trees need the same number of stages**; the depth grows with log(W).
- **The number of full adders is essentially fixed** (Dadda needs exactly one fewer): every full
  adder removes one dot, and the number of dots to remove is fixed by the partial products.
- **The schedules differ in half adders and in the final adder.** Wallace reduces the low columns
  early and uses 4–9× more half adders (they move dots without removing any); Dadda uses about W−1 half
  adders and leaves a longer two-row tail for the final adder.

## 3. Method

The same evaluation as the other combinational multipliers, with identical probe sizes:

| Stage | What is measured | How |
|---|---|---|
| Simulation (Questa) | Functional correctness | Self-checking testbench vs `*` golden model; exhaustive 8×8, corner pairs + random otherwise |
| Analysis compile (Quartus) | Cost and worst-case timing | Core between input/output registers, data ports virtual; LEs from the fitter, Fmax and critical path from the Timing Analyzer |
| Board bench (DE0-Nano, 50 MHz) | Correctness, latency, throughput | `comb_handshake` with `COMB_CYCLES` = ⌈1.15 × critical path / 20 ns⌉; FPGA cycle counters |
| Delay probe (DE0-Nano) | Real propagation delay | Launch clock + runtime phase-shifted capture clock (156 ps steps), logic-free reference path, STA of the same placed design |

## 4. Verification coverage

| Level | Configurations | Checked results | Errors |
|---|---|---|---|
| Simulation, Wallace | 100 (25 width pairs × 4 sign combinations) | 557,920 (8×8 exhaustive) | 0 |
| Simulation, Dadda | 100 | 557,920 (8×8 exhaustive) | 0 |
| Board bench | 14 (7 per tree: 8–64 bit, signed, S×U, U×S, 128×16) | 31,598 | 0 |
| Delay-probe builds | 16 (8 per tree; functional check at 157.5 ns) | 4,096 | 0 |

Five deliberately broken versions confirmed that the testbench catches errors in each part:
half-adder carries dropped (twice, before and after the wiring rewrite), wrong full-adder sum,
pass-through dots dropped, and Baugh-Wooley constant removed.

## 5. Cost

![Logic elements vs operand width](figures/area_vs_width.svg)

**Table 2 — W×W post-fit LEs (unsigned; analysis revision).**

| W | Wallace | Dadda | Dadda vs Wallace | Array | Shift-and-add | Carry-chain LEs (W / D) |
|---|---|---|---|---|---|---|
| 8 | 156 | 135 | −13.5 % | 163 | 132 | 10 / 14 |
| 16 | 689 | 622 | −9.7 % | 701 | 511 | 24 / 30 |
| 32 | 2,862 | 2,682 | −6.3 % | 2,966 | 2,054 | 54 / 62 |
| 64 | 11,494 | 11,069 | −3.7 % | 12,149 | 8,215 | 116 / 126 |

- **A tree costs about as much as the array** (1–17 % less): it contains roughly the same number
  of full adders, only arranged differently, and each full adder takes ≈3 LEs (AND, sum, carry) as
  in the array. Like the array, it is ≈1.3–1.4× the shift-and-add array at 32–64 bits, whose row adders use the
  carry chain for free. A 128×128 tree (≈16,000 full adders) would not fit the device.
- **Dadda is smaller** because it uses 4–9× fewer half adders. Its longer final adder shows in the
  carry-chain LEs (one per final-adder bit, e.g. 126 vs 116 at 64×64) but costs far less than the
  half adders it saves. The relative saving shrinks with W because half adders are a small share
  of the total at large W.
- **Signed is free**: 32×32 S×S costs +0.3 % (Wallace) and +1.1 % (Dadda) LEs; Dadda S×U +0.6 %.

## 6. Worst-case timing

![Fmax vs operand width](figures/fmax_vs_width.svg)

**Table 3 — W×W timing (unsigned; slow 85 °C).**

| W | Wallace Fmax | Dadda Fmax | Logic levels (W / D) | Data path (W / D) | Array Fmax | Shift-and-add Fmax |
|---|---|---|---|---|---|---|
| 8 | 137.3 MHz | 147.4 MHz | 6 / 6 | 7.2 / 6.7 ns | 115.9 MHz | 75.0 MHz |
| 16 | 92.8 MHz | 100.6 MHz | 8 / 7 | 10.7 / 9.9 ns | 61.5 MHz | 41.9 MHz |
| 32 | 69.1 MHz | 71.6 MHz | 10 / 9 | 14.4 / 13.9 ns | 41.5 MHz | 20.7 MHz |
| 64 | 53.9 MHz | 58.0 MHz | 11 / 10 | 18.5 / 17.2 ns | 20.2 MHz | 9.8 MHz |

- **Delay grows logarithmically.** Each doubling of W adds about one to two stages and a longer
  final adder: +3.2 to +4.1 ns per doubling, against ×2 for the array and the shift-and-add design.
  At 64×64 the trees are 2.7–2.9× faster than the array and 5.5–5.9× faster than shift-and-add.
- **Dadda is 4–8 % faster than Wallace** (one fewer logic level from 16 bits on). Its longer final
  adder is cheap on the FPGA's fast carry chain, and fewer adder levels outweigh it.
- **Mixed widths.** The depth depends on the shorter operand only: 128×16 runs at 63.1 / 62.1 MHz
  (Wallace / Dadda, 6 stages) and 8×128 at 70.9 / 72.2 MHz (4 stages), against 51.5 and 64.4 MHz
  for the array with operand swap.
- **Signed** changes Fmax by ≤ 1.1 % (32×32: 68.3 vs 69.1 MHz Wallace, 71.6 vs 71.6 MHz Dadda).

## 7. On-board performance (50 MHz)

**Table 4 — measured on the DE0-Nano** (209 single operations + 8 bursts of 256 per configuration,
every result checked).

| Configuration | COMB_CYCLES | Latency = II | Throughput | Array (same size) | Board LEs |
|---|---|---|---|---|---|
| Wallace and Dadda: 8×8 u, 16×16 s, 32×32 u, 32×16 s×u, 16×64 u×s, 128×16 s×s | 1 | 2 cyc = 40 ns | 25.0 Mops/s | 32×32: 3 cyc | 1,473–7,557 |
| Dadda 64×64 s | 1 | 2 cyc = 40 ns | 25.0 Mops/s | 4 cyc (12.5 Mops/s) | 12,853 |
| Wallace 64×64 s | 2 | 3 cyc = 60 ns | 16.7 Mops/s | 4 cyc | 13,265 |

- All cycle counts equal L = II = COMB_CYCLES + 1, and every burst took (N−1)·II + L + 1 cycles.
- **A 64×64 Dadda multiplication completes within one 20 ns clock period** with sign-off margin
  (critical path 17.2 ns × 1.15 < 20 ns); Wallace 64×64 (18.5 ns) needs two. At 50 MHz the trees
  therefore deliver 2× (Dadda) the throughput of the array at 64×64 and 3.5× that of the
  shift-and-add design.
- The board builds include ≈1.4–2.3 k LEs of test bench and JTAG link.

## 8. Measured propagation delay

![Measured delay, four designs](figures/measured_delay.svg)

**Table 5 — measured error-free window (ns) on the same board, same probe sizes.**

| Size | Shift-and-add | Array | Wallace | Dadda | Best tree vs array | Best tree vs shift-and-add |
|---|---|---|---|---|---|---|
| 8×8 | 8.44 | 6.88 | **5.00** | 5.16 | 1.38× | 1.7× |
| 16×16 | 15.16 | 12.50 | 8.59 | **7.19** | 1.74× | 2.1× |
| 32×32 u | 34.53 | 23.44 | 12.03 | **11.09** | 2.11× | 3.1× |
| 32×32 s | 37.03 | 25.62 | **11.25** | 12.66 | 2.28× | 3.3× |
| 64×64 | 75.16 | 46.56 | 18.75 | **16.72** | 2.78× | 4.5× |
| 32×8 | 9.53 | 7.81 | **6.25** | 6.88 | 1.25× | 1.5× |
| 8×64 | 10.78 | 9.69 | 7.81 | **7.34** | 1.32× | 1.5× |
| 128×16 | 24.22 | 19.69 | 15.16 | **14.38** | 1.37× | 1.7× |

- **The trees are the fastest design at every size**, and their advantage grows with the height of
  the dot diagram: 1.25–1.4× over the array at 8 rows, 2.8× at 64. For narrow operands (8 or 16 rows)
  every architecture is short, so the gain is smaller.
- **Dadda vs Wallace on silicon:** Dadda is faster in 5 of 8 sizes (by up to 2.0 ns at 64×64),
  Wallace in 3 (by 0.2–1.4 ns). The differences are of the size of placement variation; the
  consistent advantage of Dadda is in area and worst-case STA.

![Measured delay vs STA](figures/delay_vs_sta.svg)

- **Silicon vs sign-off.** The measured windows are 61–74 % of the slow 85 °C prediction for the
  same placement and 1.02–1.24× the fast 0 °C prediction — the same pattern as for the array and
  shift-and-add designs, so the timing model behaves consistently across architectures.

### 8.1 Data-dependent delay

![Settling curves](figures/settling_curves.svg)

| 64×64 | 50 % settled | 90 % settled | Slowest (error-free) | Tail (slowest − 90 %) |
|---|---|---|---|---|
| Shift-and-add | 50.0 ns | 52.5 ns | 75.2 ns | 22.7 ns |
| Array | 40.0 ns | 42.5 ns | 46.6 ns | 4.1 ns |
| Wallace | 15.6 ns | 16.1 ns | 18.8 ns | 2.7 ns |
| Dadda | 14.5 ns | 15.2 ns | 16.7 ns | 1.6 ns |

The tree curves fall from ~90 % to 0 % within about 2–3 ns: with a shallow, balanced tree almost
every input transition takes the same time, so the worst case is close to the typical case. The
long carry ripples that dominated the shift-and-add design are gone, and the array's tail (rows in
series) shrinks further.

## 9. Comparison with all multipliers built so far

**Table 6 — W×W unsigned, worst case (slow 85 °C).** Time per product = 1/Fmax (combinational) or
cycles/Fmax (sequential).

| W | Design | LEs | Time per product | Measured on board | Area–delay (k LE·ns) | Throughput / kLE (Mops/s) |
|---|---|---|---|---|---|---|
| 32 | shift-and-add array | 2,054 | 48.4 ns | 34.5 ns | 99.5 | 10.1 |
| 32 | array (carry-save) | 2,966 | 24.1 ns | 23.4 ns | 71.5 | 14.0 |
| 32 | Wallace tree | 2,862 | 14.5 ns | 12.0 ns | 41.4 | 24.1 |
| 32 | **Dadda tree** | 2,682 | **14.0 ns** | **11.1 ns** | 37.5 | 26.7 |
| 32 | sequential v2 | **115** | 150.2 ns | — | **17.3** | **57.9** |
| 64 | shift-and-add array | 8,215 | 101.7 ns | 75.2 ns | 835.7 | 1.20 |
| 64 | array (carry-save) | 12,149 | 49.5 ns | 46.6 ns | 600.9 | 1.66 |
| 64 | Wallace tree | 11,494 | 18.6 ns | 18.8 ns | 213.5 | 4.69 |
| 64 | **Dadda tree** | 11,069 | **17.3 ns** | **16.7 ns** | 191.0 | 5.24 |
| 64 | sequential v2 | **212** | 441.7 ns | — | **93.6** | **10.7** |

- **For latency, the Dadda tree is the best design** at every width that fits: 2.9× faster than
  the array and 5.9× faster than the shift-and-add array at 64×64, for less area than the array.
- **For area–delay, the trees beat the other combinational designs by 1.9–2.7× at 32×32 and
  2.8–4.4× at 64×64** (64×64: 191
  vs 601 and 836 k LE·ns) and the gap grows with W, because delay grows only with log(W). The area
  is still quadratic, so the sequential v2 keeps the best area–delay and throughput per LE —
  about half the trees' area–delay at 32 and 64 bits.
- **Choosing a multiplier on this device:** sequential v2 when area matters most, the Dadda tree
  when latency matters, radix-2^k sequential designs in between; the shift-and-add and carry-save
  arrays are dominated by the trees.

## 10. Conclusions

1. **Tree reduction gives logarithmic depth**: 4–11 stages for 8–128 bits, where the array needs
   W−1 rows. At 64×64 that is 2.7–2.9× the array's Fmax and 2.5–2.8× faster on the FPGA.
2. **The speed costs no area**: a tree has the same full adders as the array, just arranged in
   parallel; both trees are slightly smaller than the array.
3. **Dadda is the better tree on this FPGA**: 4–14 % smaller and 4–8 % faster in STA than Wallace,
   because it uses 4–9× fewer half adders and its longer final adder runs on the fast carry chain.
4. **Delay becomes nearly data-independent**: the slowest transition is within 1.6–2.7 ns of the
   90th percentile at 64×64.
5. **A 64×64 Dadda multiply fits in one 50 MHz clock cycle**, doubling the board throughput of the
   array at that size.
6. Area is still ≈3 LEs per partial-product bit (quadratic): 64×64 uses half the device and
   128×128 does not fit.

## 11. Limitations

- Hardware delays are from **one board at room temperature**; STA corners bound the variation.
- Delays are measured over random operand transitions (≈1,024 per fine point), so the measured
  window is a lower bound on the true worst case.
- 128×128 was not compiled (it would need about 1.5× the device, and its elaboration is very large);
  its adder counts come from the schedule model.
- Wallace was implemented in its greedy column form (half adders wherever two dots remain); the
  row-grouped textbook variant would use a few more full adders and fewer half adders.
- Delay-probe comparisons with the other designs use equivalent, not identical, placements.

## 12. Data sources and reproduction

| Result | File |
|---|---|
| Simulation summary | `../results/sim_summary.csv` |
| Cost/timing sweep (15 configurations) | `../results/quartus_sweep.csv` |
| Board builds (cost, slack, probe STA windows) | `../results/board_builds.csv` |
| Board latency/throughput | `../results/board_results.csv`, `../results/board/*.json` |
| Measured delays and settling curves | `../results/delay_results.csv`, `../results/delay/*.json` |
| Reduction schedule (stages, adder counts) | `python multiplier/tree_multiplier/scripts/tree_schedule.py --table` |
| Comparison data | `../../{shift_and_add_core,array_multiplier,sequential_multiplier}/results/` |

```bash
python common/scripts/run_questa.py multiplier/tree_multiplier/sim
python common/scripts/quartus_sweep.py multiplier/tree_multiplier
python common/scripts/build_board.py multiplier/tree_multiplier
python common/host/bench.py multiplier/tree_multiplier
python common/host/delay_sweep.py multiplier/tree_multiplier
python multiplier/tree_multiplier/report/make_figures.py      # regenerate the figures
```
