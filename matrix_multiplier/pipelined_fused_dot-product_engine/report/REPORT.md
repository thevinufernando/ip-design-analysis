# Pipelined Fused Dot-Product Engine (Matrix Multiplier) — Evaluation Report

**Project:** `matrix_multiplier/pipelined_fused_dot-product_engine` · **Device:** Cyclone IV E EP4CE22F17C6N (DE0-Nano) ·
**Tools:** Quartus Prime Lite 25.1std, Questa Altera Starter 2025.2 · **Data:** `../results/` ·
**Compared with:** [2D systolic array (Design A)](../../2d_systolic_array/report/REPORT.md) ·
**Adapted from:** [Dadda tree multiplier](../../../multiplier/tree_multiplier/report/REPORT.md)

## 1. Summary

The fused dot-product engine computes C = A × B one element at a time with a single dot-product unit.
For each element, C[i][j] = Σₖ A[i][k]·B[k][j], the partial products of all N multiplications are
reduced together in one pipelined Dadda tree with a single final adder, and a new element starts every
clock cycle. It is the area-lean counterpart of the systolic array (Design A): N multiply-accumulates
(MACs) per cycle instead of N². It is configurable for N = 3, 5, 7, 8- or 16-bit elements, signed or
unsigned. It is correct in every configuration tested: 20 simulation runs (7,240 matrix products) and
12 board configurations (3,256 products), **0 errors**.

| Finding | Evidence |
|---|---|
| **One element per cycle, one matrix every N² cycles, at a high clock** | 150–210 MHz at 8 bit, 109–179 MHz at 16 bit; 7 × 7: one product every 49 cycles, 3.4 M matrices/s at own Fmax (8 bit) |
| **2–3.3× smaller than the systolic array** | 7 × 7 × 8: 3,094 vs 9,839 LEs; 5 × 5 × 16: 5,679 vs 18,499 LEs |
| **The only design that fits 7 × 7 with 16-bit elements** | 10,222 LEs (46 % of the device; 11,188 on the board with the bench). Systolic: 37,761 LEs |
| **…but N times fewer MACs per cycle**, so 1.6–5.3× lower throughput | 7 × 7 × 8: 1.17 vs 6.17 G MAC/s at own Fmax; 1.02 vs 7.14 M matrices/s on the 50 MHz board |
| **Area efficiency falls with N** (it is constant for the systolic array) | 8 bit: 0.64 → 0.47 → 0.38 G MAC/s per 1,000 LEs (N = 3, 5, 7). The operand buffers grow with N², the tree only with N |
| **Equal or better efficiency than the systolic array only for small or wide problems** | 3 × 3 × 8: equal (0.64); 3 × 3 × 16: 1.41× better; 7 × 7 × 8: 1.65× worse |
| **From 5 × 5 on, control fan-out, not the tree, sets the clock** | Critical paths: `out_valid` → global stall enable of ≈ 5,000 buffer registers, and the row-end compare → A-row rotation |
| **Pipelining the tree helps only until the control dominates** | 7 × 7 × 16: 70 MHz without tree pipelining, 109–124 MHz with a register every 1–4 stages |
| **Fixed latency N + N² + pipeline depth**, identical in simulation and on the board | 17 / 35–36 / 61–62 cycles for N = 3 / 5 / 7 |

![Logic elements vs matrix size, both designs](figures/area_vs_n.svg)

## 2. Design under test

| Module | RTL | Parameters | Role |
|---|---|---|---|
| `fused_dot_core` | `rtl/fused_dot_core.sv` | `N`, `W`, `SIGNED`, `P` (tree stages per pipeline segment) | One fused dot product per cycle: merged Dadda tree, one carry-propagate adder (CPA), pipeline registers |
| `fused_dot_mm` | `rtl/fused_dot_mm.sv` | `N` (3, 5, 7), `W` (8, 16), `SIGNED`, `P` | Load and compute buffers, element sequencing, row assembly, handshake |
| `fused_dot_engine` | `rtl/fused_dot_engine.sv` | as `fused_dot_mm` | Analysis top (revision `pipelined_fused_dot-product-engine`; hyphens are not allowed in HDL names) |
| `fused_dot_board_top` | `board/fused_dot_board_top.sv` | as `fused_dot_mm` | DE0-Nano bench (`DUT_MATMUL`, variant 0x02), direct handshake |

**Interface.** Identical to the systolic array, so both designs share the testbench structure and the
on-board bench. One k-slice per handshake transfer: column k of A and row k of B, N transfers per
matrix. C comes back as N rows, one per transfer. Result elements are CW = 2W + ⌈log₂N⌉ bits wide,
exact.

**The fused tree.** A conventional dot-product unit has N multipliers, each a partial-product tree
plus its own CPA, followed by an adder tree for the N products. `fused_dot_core` instead:
- puts the W² partial-product dots of all N products into the same columns of one dot diagram, up to
  N·W + 1 dots per column (113 at 7 × 16 bit);
- reduces them with one Dadda tree. The schedule is computed at elaboration by constant functions
  taken from the multiplier phase's `tree_mult_core`: 7 stages for N·W = 24, 9 for N·W = 56,
  11 for N·W = 112;
- adds the two remaining rows with one CPA;
- handles signed operands with one combined Baugh-Wooley constant. Each negative-weight dot x is
  written as ~x − 1, so the N products together need the constant −N · Σ 2ᶜ, taken modulo 2^CW. It is
  exact because the true sum fits in CW bits.

Pipeline registers sit after every P reduction stages and before the CPA, and the sum is registered
after the CPA. The valid and last-of-row flags travel through the same registers.

**Data flow.**

| Stage | What happens |
|---|---|
| Load buffer | slice k writes element k of every A row and every B column (decoded by a slice counter); after N slices the buffer is full and the input is not ready |
| Compute buffer | when the previous matrix finishes (or in the same cycle as its last element), the load buffer moves to the compute buffer: double buffering, the next matrix loads while this one computes |
| Element sequencing | every cycle the current row (`a_c[0]`) and column (`b_c[0]`) enter the tree. The B columns rotate by one every cycle and the A rows every N cycles, so element (i, j) arrives in i-major order without any multiplexer |
| Fused tree | ⌈NS / P⌉ pipeline segments, then CPA, then sum register |
| Row assembly | the N elements of a row shift into a register, and the full row goes out |

- **Throughput.** One element per cycle, so one matrix every N² cycles. Loading (N cycles) is hidden
  behind computing (N² cycles). In a stream the input waits about N² − N cycles per matrix while the
  load buffer is full.
- **Latency.** N slices, one transfer cycle, N² elements, the tree pipeline, and the sum and output
  registers. With P = 3 that is 17, 35 / 36 and 61 / 62 cycles (8 / 16 bit) for N = 3, 5, 7.
- **Backpressure.** The same single enable as the systolic array, `en = !out_valid | out_ready`: a row
  of C that is not taken freezes the whole engine.

## 3. Method

| Stage | What is measured | How |
|---|---|---|
| Simulation (Questa) | Function, exact latency, matrix interval, handshake | Self-checking testbench, same phases as the systolic array's: 12 directed matrices one at a time (zeros, identities, all MAX, all MIN, all −1, MIN × MAX, alternating patterns, random), constant latency required. 300 random pairs back to back: last rows of consecutive matrices exactly N² cycles apart. 150 pairs with random input gaps and output backpressure. Reset in mid-matrix. Golden C with `*` on 64-bit integers |
| Analysis compile (Quartus) | Cost and worst-case timing | Analysis top: the design's own registers, all ports virtual, scripted timing analysis (slow 85 °C), `AUTO_SHIFT_REGISTER_RECOGNITION OFF` (lesson of Design A) |
| Board bench (DE0-Nano) | Correctness, latency, interval | Unmodified shared bench in matrix mode (`common/host/bench_matmul.py`) at 50 MHz. 42 single matrices and 4 bursts of ⌊256 / N⌋ matrices; every row checked; latency and interval compared with `EXPECT_L` / `EXPECT_II = N²` from `scripts/board.json` |

## 4. Verification coverage

| Level | Configurations | Checked | Errors |
|---|---|---|---|
| Simulation | 12 (N = 3, 5, 7 × W = 8, 16 × signed/unsigned, P = 3) + 8 pipeline variants (P = 1, 2, 4, 16 at 5 × 5 and 7 × 7, 16-bit signed) | 7,240 matrix products, 37,656 rows, 213,896 elements | 0 |
| Mutation check (deliberately broken copies) | 2: Baugh-Wooley constant dropped; double buffer without overlap | — | 535 of 535 rows wrong; interval 26 instead of 25 detected |
| Board bench | 12 (N = 3, 5, 7 × W = 8, 16 × signed/unsigned) | 3,256 matrix products, 14,712 rows, 74,808 elements | 0 |

During the first regression 6 runs failed. The cause was in the testbench, not the design: the
output-backpressure thread of the gaps phase had a fixed length. With N² cycles per matrix it ended
before the matrix driver at N ≥ 5, and the following `disable fork` stopped the driver in the middle
of a matrix. The thread now runs until the driver finishes. The systolic array's testbench has the
same structure, but there the driver always finished first, so its results are unaffected.

## 5. Cost

**Table 1 — post-fit cost (analysis revision, P = 3): LEs / registers.** 0 memory bits, 0 DSP blocks.

| N × N | 8-bit unsigned | 8-bit signed | 16-bit unsigned | 16-bit signed |
|---|---|---|---|---|
| 3 × 3 | 915 / 616 | 935 / 618 | 2,900 / 1,537 | — |
| 5 × 5 | 1,907 / 1,290 | — | 5,679 / 3,158 | — |
| 7 × 7 | 3,094 / 2,248 | 3,121 / 2,249 | 10,222 / 5,347 | 10,258 / 5,348 |

**Where the area goes** (Quartus entity breakdown):

| Configuration | Fused tree (`fused_dot_core`, incl. pipeline registers and CPA) | Buffers, sequencing, row assembly |
|---|---|---|
| 3 × 3 × 8 (analysis revision) | 516 logic cells (56 %), 227 registers | 400 logic cells (44 %), 389 registers |
| 7 × 7 × 16 signed (board build) | 5,043 logic cells (57 %), 1,742 registers | 3,740 logic cells (43 %), 3,606 registers |

- **The operand buffers grow with N², the tree only with N.** The load and compute buffers hold
  4·N²·W bits: 288 / 800 / 1,568 registers at 8 bit and 576 / 1,600 / 3,136 at 16 bit for N = 3, 5, 7.
  The tree holds the partial products of N multiplications. This is why the engine's area grows
  slower than the systolic array's (3.4× from 3 × 3 to 7 × 7 at 8 bit, against 5.5×), and why its
  throughput per LE falls with N (Section 8).
- **The fused tree is not smaller than N separate multipliers would be on this FPGA.** Seven
  stand-alone 16 × 16 Dadda multipliers are about 4.4 k LEs (7 × 622), plus a seven-input adder tree;
  the fused tree is 5.0 k logic cells including 1,742 pipeline registers. This is an estimate, not a
  built comparison.
  - A carry-chain adder costs one LE per bit on Cyclone IV, while a full adder built from LUTs needs
    two LEs (sum and carry).
  - Fusing replaces the per-product CPAs and the adder tree, which are cheap carry-chain additions,
    with more LUT compressor stages.
  - The benefit of fusing is therefore structural: one uniform tree that can be pipelined anywhere,
    and a single CPA at the end, not an area saving.
- **The engine is 2–3.3× smaller than the systolic array** (Table 4) and fits 7 × 7 × 16 bit with
  plenty of room.

## 6. Worst-case timing

**Table 2 — Fmax, slow 85 °C, and critical path (P = 3).**

| Configuration | Fmax | Logic levels | Critical path |
|---|---|---|---|
| 3 × 3 × 8 u / s | 195.7 / 209.6 MHz | 3 / 3 | compute buffer → first tree segment (3 stages) → pipeline register |
| 5 × 5 × 8 u | 180.8 MHz | 3 | same |
| 3 × 3 × 16 u | 179.0 MHz | 4 | same |
| 5 × 5 × 16 u | 127.6 MHz | 4 | `out_valid` → stall enable of a load-buffer register |
| 7 × 7 × 8 u / s | 167.7 / 150.3 MHz | 3 / 3 | `out_valid` → stall enable of a load-buffer register |
| 7 × 7 × 16 u / s | 109.1 / 110.7 MHz | 4 / 3 | element counter → A-row rotation enable; `out_valid` → load-buffer enable |

- **Small configurations are limited by a tree segment**: three Dadda stages (3–4 logic levels,
  5.0–5.5 ns). They run at 179–210 MHz, 1.5–1.8× the systolic array's clock, because a segment is
  shorter than a whole multiplier.
- **Large configurations are limited by control fan-out.** The global stall enable drives every
  register of the two buffers, up to ≈ 5,000. The row-end comparison of the element counter decides
  whether all N rows of A rotate (784 registers at 7 × 7 × 16). These nets, not arithmetic, set the
  clock from 5 × 5 × 16 and 7 × 7 on.
- **Possible improvements (not implemented):** compute the row-end flag one cycle early in a
  register; replicate or pipeline the stall enable; or keep the buffers in M9K memory, which would
  remove most of the enabled registers.

### 6.1 Pipeline depth

![Fmax and LEs vs tree stages per pipeline segment](figures/pipeline_depth.svg)

**Table 3 — 7 × 7 × 16 bit, unsigned, tree stages per pipeline segment P.**

| P | Pipeline registers in the tree | LEs / registers | Fmax | Latency (simulated, signed) | Critical path |
|---|---|---|---|---|---|
| 1 | after every stage (11) | 12,155 / 10,495 | 113.6 MHz | 69 cycles | element counter → A-row rotation |
| 2 | after every 2nd stage + before CPA | 10,501 / 6,661 | **124.1 MHz** | 64 cycles | `out_valid` → A-row enable |
| 3 | every 3rd + before CPA (default) | 10,222 / 5,347 | 109.1 MHz | 62 cycles | element counter → A-row rotation |
| 4 | every 4th + before CPA | 10,149 / 4,701 | 119.4 MHz | 61 cycles | element counter → B-column rotation |
| 16 | only before the CPA (no tree pipelining) | 10,107 / 3,713 | 70.0 MHz | 59 cycles | whole tree: 11 logic levels, 14.2 ns |

- **Without pipelining the tree** (P = 16) it is the critical path, 11 logic levels for 113-dot
  columns: 70 MHz.
- **Any pipelining (P = 1–4) moves the limit to the control logic** at 109–124 MHz. The differences
  between P = 1 and 4 are placement variation on control nets, not tree depth.
- **More pipeline registers cost area without benefit:** P = 1 adds 6,782 registers (+2,048 LEs)
  over P = 16. The latency cost is small (59 → 69 cycles) against the N² = 49-cycle matrix interval.
- P = 3 was kept as the default, as it is also the fastest at 3 × 3 and 5 × 5, where the tree segment
  still limits the clock.

## 7. Latency and throughput

**Table 4 — this design against the systolic array (unsigned, analysis revision).**

| N × N | Elements | Fused engine: latency at own Fmax | Fused engine: G MAC/s · M matrices/s | Systolic array: latency · G MAC/s · M matrices/s | Systolic / fused: throughput · area |
|---|---|---|---|---|---|
| 3 × 3 | 8 bit | 17 cyc = 87 ns | 0.59 · 21.7 | 86 ns · 1.15 · 42.6 | 1.96× · 1.97× |
| 5 × 5 | 8 bit | 35 cyc = 194 ns | 0.90 · 7.2 | 144 ns · 2.96 · 23.6 | 3.27× · 2.62× |
| 7 × 7 | 8 bit | 61 cyc = 364 ns | 1.17 · 3.4 | 183 ns · 6.17 · 18.0 | 5.26× · 3.18× |
| 3 × 3 | 16 bit | 17 cyc = 95 ns | 0.54 · 19.9 | 113 ns · 0.87 · 32.4 | 1.62× · 2.31× |
| 5 × 5 | 16 bit | 36 cyc = 282 ns | 0.64 · 5.1 | 178 ns · 2.38 · 19.1 | 3.73× · 3.26× |
| 7 × 7 | 16 bit | 62 cyc = 568 ns | 0.76 · 2.2 | does not fit | — |

![Multiply-accumulates per second vs matrix size, both designs](figures/throughput_vs_n.svg)

- **Throughput grows only with N** (N MACs per cycle). The clock falls slowly with size, from 196 to
  168 MHz at 8 bit, so the systolic array's advantage grows from 2× at 3 × 3 to 5.3× at 7 × 7.
- **Latency grows with N²** (the N² elements are computed one after another). At 3 × 3 the faster
  clock makes it as fast as the systolic array (87 vs 86 ns at 8 bit, 95 vs 113 ns at 16 bit). At
  7 × 7 it takes twice as long (364 vs 183 ns).

## 8. Efficiency

![Throughput per area vs matrix size, both designs](figures/efficiency_vs_n.svg)

| G MAC/s per 1,000 LEs | 3 × 3 | 5 × 5 | 7 × 7 |
|---|---|---|---|
| Fused engine, 8 bit | 0.64 | 0.47 | 0.38 |
| Systolic array, 8 bit | 0.64 | 0.59 | 0.63 |
| Fused engine, 16 bit | **0.19** | 0.11 | 0.075 |
| Systolic array, 16 bit | 0.13 | 0.13 | — |

- **The two designs are equally efficient at 3 × 3 × 8.** At 3 × 3 × 16 the fused engine is 1.41×
  more efficient: it has fewer wide multiplier trees and a faster clock.
- **From 5 × 5 on the systolic array is more efficient** (1.15–1.65×). Its area and its work both
  grow with N², while the fused engine's buffers grow with N² and its work only with N.
- **The fused engine's niche is therefore capacity and clock, not efficiency:** it is the design that
  fits large, wide problems (7 × 7 × 16) in a small part of the device, and the best choice when
  throughput needs are moderate.

## 9. Signed operation

| Configuration | LEs unsigned → signed | Fmax |
|---|---|---|
| 3 × 3 × 8 | 915 → 935 (+2.2 %) | 195.7 → 209.6 MHz |
| 7 × 7 × 8 | 3,094 → 3,121 (+0.9 %) | 167.7 → 150.3 MHz (control path, placement) |
| 7 × 7 × 16 | 10,222 → 10,258 (+0.4 %) | 109.1 → 110.7 MHz |

Signed operation costs the inverted negative-weight dots and one combined constant column of the
tree: under 2.5 % LEs and no extra cycles. The Fmax differences are place-and-route variation on the
control nets. Latency and interval on the board are identical for signed and unsigned.

## 10. On-board results (50 MHz)

**Table 5 — measured on the DE0-Nano.** Every configuration: 42 single matrices and 4 bursts of
⌊256 / N⌋ matrices back to back; every row of C checked.

| Configuration | Latency | One matrix every | Burst (cycles) | Throughput | Matrices checked | Board LEs | Memory bits | Worst slack |
|---|---|---|---|---|---|---|---|---|
| 3 × 3 × 8 u / s | 17 cyc = 340 ns | 9 cycles | 85 matrices in 774 | 5.56 M/s | 382 / 382 | 2,326 / 2,342 | 30,208 | 0.146 / 0.138 ns |
| 5 × 5 × 8 u / s | 35 cyc = 700 ns | 25 cycles | 51 in 1,286 | 2.00 M/s | 246 / 246 | 3,526 / 3,550 | 57,088 | 0.105 / 0.108 ns |
| 7 × 7 × 8 u / s | 61 cyc = 1.22 µs | 49 cycles | 36 in 1,777 | 1.02 M/s | 186 / 186 | 4,841 / 4,882 | 66,816 | 0.103 / 0.142 ns |
| 3 × 3 × 16 u / s | 17 cyc = 340 ns | 9 cycles | 85 in 774 | 5.56 M/s | 382 / 382 | 4,599 / 4,618 | 58,880 | 0.110 / 0.149 ns |
| 5 × 5 × 16 u / s | 36 cyc = 720 ns | 25 cycles | 51 in 1,287 | 2.00 M/s | 246 / 246 | 7,484 / 7,546 | 93,952 | 0.116 / 0.108 ns |
| 7 × 7 × 16 u / s | 62 cyc = 1.24 µs | 49 cycles | 36 in 1,778 | 1.02 M/s | 186 / 186 | 11,188 / 11,139 | 128,256 | 0.107 / 0.137 ns |

- **The hardware behaves exactly as simulated.** Latency is the simulated value for every single
  matrix, and a burst of M matrices takes (M − 1)·N² + L + 1 cycles: one matrix every N² cycles, no
  gaps.
- The bench's stall counter (499 / 981 / 1,429 cycles per burst for N = 3, 5, 7) counts the expected
  input waits while the load buffer is full, ≈ N² − N cycles per matrix.
- On the same 50 MHz clock the systolic array delivers 16.7 / 10.0 / 7.14 M matrices/s, 3 / 5 / 7×
  more. Both designs then run the same clock and differ only in MACs per cycle.
- The 7 × 7 × 16 board build uses 11,188 LEs (50 %). The systolic array could not build this
  configuration at all.

## 11. Figures of merit — comparison baseline

Unsigned, analysis revision, P = 3.

| Configuration | LEs | Fmax | Latency | Throughput | G MAC/s | G MAC/s per kLE |
|---|---|---|---|---|---|---|
| 3 × 3 × 8 | 915 | 195.7 MHz | 17 cycles = 87 ns | 1 matrix / 9 cycles = 21.7 M/s | 0.59 | 0.64 |
| 5 × 5 × 8 | 1,907 | 180.8 MHz | 35 cycles = 194 ns | 1 / 25 cycles = 7.2 M/s | 0.90 | 0.47 |
| 7 × 7 × 8 | 3,094 | 167.7 MHz | 61 cycles = 364 ns | 1 / 49 cycles = 3.4 M/s | 1.17 | 0.38 |
| 3 × 3 × 16 | 2,900 | 179.0 MHz | 17 cycles = 95 ns | 1 / 9 cycles = 19.9 M/s | 0.54 | 0.19 |
| 5 × 5 × 16 | 5,679 | 127.6 MHz | 36 cycles = 282 ns | 1 / 25 cycles = 5.1 M/s | 0.64 | 0.11 |
| 7 × 7 × 16 | 10,222 | 109.1 MHz | 62 cycles = 568 ns | 1 / 49 cycles = 2.2 M/s | 0.76 | 0.075 |

## 12. Conclusions

1. **One fused, pipelined dot-product unit computes a matrix product element by element**: one
   element per cycle, one N × N product every N² cycles, with a fixed latency (17–62 cycles).
2. **It is the compact design**: 2–3.3× smaller than the systolic array, with a 1.3–1.8× faster clock
   (150–210 MHz at 8 bit). It is the only one of the two that fits 7 × 7 with 16-bit elements
   (10,222 LEs).
3. **It pays with throughput**: N MACs per cycle instead of N², 1.6–5.3× lower at the same size.
4. **Its efficiency falls with N** because the double-buffered operands grow with N² while the
   arithmetic grows with N. It matches the systolic array at 3 × 3 × 8, beats it at 3 × 3 × 16
   (1.41×), and trails it at 5 × 5 and 7 × 7 (1.15–1.65×).
5. **Fusing the tree is a structural, not an area, win on this FPGA.** One uniform compressor tree
   with one CPA is easy to pipeline, but carry-chain adders are so cheap on Cyclone IV that N separate
   multipliers would not be larger.
6. **Beyond 3 × 3 the clock is set by control fan-out** (global stall enable, row rotation), not by
   arithmetic. Tree pipelining raises Fmax from 70 to 109–124 MHz at 7 × 7 × 16, and further gains
   need the control nets restructured.
7. The shared streaming interface made the systolic array's testbench and the unmodified board bench
   reusable; only the expected latency and interval differ.

## 13. Limitations

- **Control-path optimizations were identified but not implemented** (Section 6): early row-end
  flag, replicated stall enable, buffers in M9K.
- **N is a compile-time parameter**; one build multiplies matrices of one size.
- **No DSP blocks** (project rule: no `*` in the RTL).
- **The comparison with N separate multipliers (Section 5) is an estimate** from the stand-alone
  multiplier results, not a built design.
- **Pipeline depth was studied at 7 × 7 × 16 only** (and simulated at 5 × 5 and 7 × 7); the other
  configurations use P = 3.
- **Signed costs were compiled at 3 × 3 × 8, 7 × 7 × 8 and 7 × 7 × 16.** The other signed
  configurations were simulated and tested on the board only.
- **All timing is worst-case STA** (slow 85 °C); no delay probing.

## 14. Data sources and reproduction

| Result | File |
|---|---|
| Simulation summary | `../results/sim_summary.csv` |
| Cost/timing sweep (13 configurations incl. pipeline-depth study) | `../results/quartus_sweep.csv`, `../results/reports/` |
| Board builds (cost, slack) | `../results/board_builds.csv` |
| Board latency/throughput | `../results/board_results.csv`, `../results/board/*.json` |
| Systolic array (comparison) | `../../2d_systolic_array/results/` |

```bash
python common/scripts/run_questa.py matrix_multiplier/pipelined_fused_dot-product_engine/sim
/d/Quartus_Prime_Lite/quartus/bin64/quartus_sh -t "matrix_multiplier/pipelined_fused_dot-product_engine/scripts/setup_project.tcl"
python common/scripts/quartus_sweep.py matrix_multiplier/pipelined_fused_dot-product_engine     # fast_sta in sweep.json
python common/scripts/build_board.py matrix_multiplier/pipelined_fused_dot-product_engine
python common/host/bench.py matrix_multiplier/pipelined_fused_dot-product_engine                # matrix mode
python matrix_multiplier/pipelined_fused_dot-product_engine/report/make_figures.py              # regenerate the figures
```
