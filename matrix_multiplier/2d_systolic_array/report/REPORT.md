# 2D Output-Stationary Systolic Array Matrix Multiplier — Evaluation Report

**Project:** `matrix_multiplier/2d_systolic_array` · **Device:** Cyclone IV E EP4CE22F17C6N (DE0-Nano) ·
**Tools:** Quartus Prime Lite 25.1std, Questa Altera Starter 2025.2 · **Data:** `../results/` ·
**Reused design:** [Dadda tree multiplier](../../../multiplier/tree_multiplier/report/REPORT.md)

## 1. Summary

The systolic array multiplies two N × N matrices with N² processing elements (PEs) working in
parallel. Each PE owns one element of the result C: it multiplies the A and B values passing
through it and accumulates the products. A values move one PE to the right per cycle and B values
one PE down, so every operand is reused N times without any wide broadcast. The array is
configurable for N = 3, 5, 7, 8- or 16-bit elements, signed or unsigned. It is correct in every
configuration tested: 12 simulation configurations (5,784 matrix products) and 10 board
configurations (2,884 products), **0 errors**.

| Finding | Evidence |
|---|---|
| **One matrix product every N cycles, N² multiply-accumulates (MACs) per cycle** | 7 × 7: 49 MACs per cycle, 6.2 G MAC/s at its own Fmax (125.8 MHz), 2.45 G MAC/s on the 50 MHz board |
| **Fixed latency 3N + 2 cycles**, measured identically in simulation and on the board | 11 / 17 / 23 cycles for 3 × 3 / 5 × 5 / 7 × 7: 86 / 144 / 183 ns at own Fmax (8 bit) |
| **The clock does not depend on N** | 8 bit: 118–128 MHz for every N; 16 bit: 95–97 MHz. The critical path is one PE's multiplier, and every connection runs only to a neighbouring PE |
| **Area grows with N², so throughput per LE is constant** | ≈ 200 LEs per PE at 8 bit, ≈ 745 at 16 bit; 0.59–0.64 G MAC/s per 1,000 LEs (8 bit) and 0.13 (16 bit) for every N |
| **16-bit elements are limited to N ≤ 5 on this device** | 5 × 5 × 16 bit: 18,499 LEs (20,383 with the bench, 91 %); 7 × 7 × 16 bit needs 37,761 LEs (169 %) |
| **16-bit elements cost 3.7× the area per PE for 0.76–0.81× the clock** | 4.6–4.9× lower throughput per LE than 8 bit, because a W × W multiplier grows with W² |
| **Signed operation is almost free** | +1.4–1.7 % LEs (Baugh-Wooley inside the reused multiplier, one sign-extension) |
| **Quartus' automatic RAM shift registers had to be switched off** | With it on, the input skew chains went into M9K, and the RAM output fed the first PE's multiplier directly. Off: +11 % Fmax at 3 × 3 × 8, +8 % at 7 × 7 × 8, for +1–3 % LEs |
| **At 7 × 7 the global stall enable becomes visible** | The 7 × 7 signed critical path is `out_valid` → every register's enable (≈ 4,100 registers), 113 MHz |

![Logic elements vs matrix size](figures/area_vs_n.svg)

## 2. Design under test

| Module | RTL | Parameters | Role |
|---|---|---|---|
| `sa_pe` | `rtl/sa_pe.sv` | `W`, `CW`, `SIGNED` | Processing element: operand registers, Dadda multiplier, accumulator, result register |
| `systolic_mm` | `rtl/systolic_mm.sv` | `N` (3, 5, 7), `W` (8, 16), `SIGNED` | Input registers, skew, N × N PEs, output row selection, handshake |
| `tree_mult` (reused) | `multiplier/tree_multiplier/rtl/tree_mult*.sv` | `TREE = 1` (Dadda), signed per operand | W × W → 2W-bit product in one combinational tree |
| `systolic_array` | `rtl/systolic_array.sv` | as `systolic_mm` | Analysis top (revision `2d_systolic_array`; an HDL name cannot start with a digit) |
| `systolic_board_top` | `board/systolic_board_top.sv` | as `systolic_mm` | DE0-Nano bench (`DUT_MATMUL`), direct handshake |

**Interface: streaming slices.** C = A × B is the sum of N outer products, C = Σₖ A[:, k] · B[k, :].
The array is fed one "k-slice" per handshake transfer: column k of A (`in_a`, element i at bits i·W)
and row k of B (`in_b`, element j at bits j·W). A matrix pair is N transfers, and C comes back as N
transfers of one row each (`out_c`, element j at bits j·CW).
- The result elements are CW = 2W + ⌈log₂N⌉ bits wide (18–35 bits), so a sum of N products can
  never overflow.
- The widest slice is 7 × 16 = 112 bits and the widest row 7 × 35 = 245 bits. Both fit the shared
  board bench's 128-bit operand and 256-bit result paths, so the bench was used unchanged.

**Data flow.**

| Stage | What happens | Cycles |
|---|---|---|
| Input register | the slice is registered; a counter marks slice N − 1 as the last of a matrix | 1 |
| Skew | row i of A is delayed by i cycles and column j of B by j cycles, so A[i][k] and B[k][j] meet in PE(i, j) at cycle k + i + j | up to N − 1 per side |
| PE array | each PE: operand registers (pass A right, B down) → Dadda multiplier → product register → one adder that accumulates, or on the last pair writes the finished C[i][j] to its result register and restarts at 0 | 3 per PE + 1 per hop |
| Output | row i finishes one cycle after row i − 1 (when PE(i, N − 1) finishes); a one-hot multiplexer selects it into `out_c` | 1 |

- **Throughput.** The valid and last flags travel with the A data, so the array needs no central
  controller and accepts a new slice every cycle: matrices follow each other with no gap.
  - The result register holds C[i][j] while the PE already accumulates the next matrix.
  - It is overwritten only when that next matrix finishes, N cycles later, which is exactly long
    enough for row i to be read out.
- **Latency.** L = 3N + 2 cycles from the first slice accepted to the last row of C valid: N slices,
  2(N − 1) of skew, the PE pipeline and the input and output registers.
- **Backpressure.** A single enable, `en = !out_valid | out_ready`, freezes the whole array while a
  row of C is not taken, the same scheme as the pipelined array divider. No result is lost and all
  relative timings are kept.

**Signed operation.** The reused multiplier handles two's-complement operands (Baugh-Wooley). The
product is sign-extended to CW bits before accumulation. No other change is needed.

## 3. Method

| Stage | What is measured | How |
|---|---|---|
| Simulation (Questa) | Function, exact latency, throughput, handshake | Self-checking testbench, golden C computed with `*` on 64-bit integers. 12 directed matrices one at a time (zeros, identity on either side, all MAX, all MIN, all −1, MIN × MAX, alternating patterns, random): latency must be constant. 300 random pairs back to back with `out_ready = 1`: zero input stall cycles allowed. 150 pairs with random input gaps and random output backpressure: rows in order, outputs stable while not taken. Reset in mid-matrix. Random elements have random bit lengths and signs |
| Analysis compile (Quartus) | Cost and worst-case timing | Analysis top: the design's own input and output registers, all ports virtual, scripted timing analysis (slow 85 °C). `AUTO_SHIFT_REGISTER_RECOGNITION OFF` (Section 5.1) |
| Board bench (DE0-Nano) | Correctness, latency, throughput | Unmodified shared bench at 50 MHz in matrix mode (`common/host/bench_matmul.py`): one vector = one k-slice, one result = one row of C. 42 single matrices (10 corner + 32 random) and 4 bursts of ⌊256 / N⌋ matrices back to back. Every row checked against a Python model |

From the bench counters:
- **Latency:** L = BURST_CYC − 1 of a one-matrix burst (first slice offered → last row valid).
- **Matrix interval:** II = (BURST_CYC of M matrices − (L + 1)) / (M − 1).
- **Stalls:** STALL_CYC, cycles in which the input was offered but not accepted, must be 0.

## 4. Verification coverage

| Level | Configurations | Checked | Errors |
|---|---|---|---|
| Simulation | 12 (N = 3, 5, 7 × W = 8, 16 × signed/unsigned) | 5,784 matrix products, 28,920 rows, 160,024 elements | 0 |
| Mutation check (deliberately broken copies) | 2 (accumulator never cleared between matrices; stall ignored) | — | 312 of 321 and 76 of 300 rows wrong: both detected |
| Board bench | 10 (N = 3, 5, 7 at 8 bit; N = 3, 5 at 16 bit; signed/unsigned) | 2,884 matrix products, 12,108 rows, 56,580 elements | 0 |

The board's matrix mode was also tested offline against an independent Python model of the bench
and the array. It handles the slice packing and the latency and interval arithmetic correctly, and
a single corrupted bit was detected.

## 5. Cost

**Table 1 — post-fit cost (analysis revision): LEs / registers.** 0 memory bits, 0 DSP blocks.

| N × N | 8-bit unsigned | 8-bit signed | 16-bit unsigned | 16-bit signed |
|---|---|---|---|---|
| 3 × 3 | 1,798 / 796 | 1,828 / 796 | 6,690 / 1,516 | 6,804 / 1,516 |
| 5 × 5 | 4,988 / 2,160 | — | 18,499 / 4,080 | 18,758 / 4,080 |
| 7 × 7 | 9,839 / 4,142 | 9,992 / 4,142 | 37,761 (synthesis only, does not fit) | — |

- **Per PE:** ≈ 200 LEs and ≈ 86 registers at 8 bit, ≈ 745 LEs and ≈ 165 registers at 16 bit,
  the same for every N.
  - The reused Dadda multiplier alone is 135 LEs (8 × 8) and 622 LEs (16 × 16) in its own analysis
    revision. The accumulator, result register, operand registers and product register therefore add
    about 65 LEs (8 bit) and 120 LEs (16 bit) per PE.
- **Outside the PE grid:** the skew registers and the output row multiplexer are not reported
  separately; the per-PE figures above include their share.
- **Element width dominates.** Going from 8 to 16 bit multiplies the area by 3.7, because the
  multiplier's partial-product bits grow with W². This is what limits 16-bit elements to N ≤ 5:
  7 × 7 × 16 bit would need 37,761 LEs (synthesis estimate, `results/synthesis_estimate_7x7_w16.txt`).

### 5.1 Shift registers in RAM

Quartus' automatic shift-register recognition (on by default) moved the input skew chains, plus the
first PE's operand register of each row, into M9K memory (`altshift_taps`). The RAM's output then
fed that PE's multiplier directly, and in all 9 configurations the critical path started at the RAM.
Turning the option off (in `scripts/setup_project.tcl`) keeps them as ordinary registers:

**Table 2 — recognition on (default) vs off.**

| Configuration | On: LEs (+ memory bits) · Fmax | Off: LEs · Fmax | Change |
|---|---|---|---|
| 3 × 3 × 8 u | 1,783 (+48) · 115.3 MHz | 1,798 · 127.8 MHz | +0.8 % LEs, **+10.8 % Fmax** |
| 3 × 3 × 8 s | 1,816 (+48) · 121.7 | 1,828 · 121.9 | +0.7 %, +0.1 % |
| 5 × 5 × 8 u | 4,868 (+128) · 118.2 | 4,988 · 118.2 | +2.5 %, 0 % |
| 7 × 7 × 8 u | 9,529 (+272) · 117.0 | 9,839 · 125.8 | +3.3 %, **+7.6 %** |
| 7 × 7 × 8 s | 9,659 (+272) · 123.8 | 9,992 · 113.0 | +3.4 %, −8.7 % |
| 3 × 3 × 16 u | 6,628 (+96) · 93.6 | 6,690 · 97.1 | +0.9 %, +3.7 % |
| 3 × 3 × 16 s | 6,734 (+96) · 91.6 | 6,804 · 96.5 | +1.0 %, +5.4 % |
| 5 × 5 × 16 u | 18,231 (+256) · 95.1 | 18,499 · 95.4 | +1.5 %, +0.3 % |
| 5 × 5 × 16 s | 18,461 (+256) · 87.8 | 18,758 · 93.2 | +1.6 %, +6.1 % |

Fmax is the same or better in 8 of 9 configurations, and the critical path is now always inside the
array. The exception, 7 × 7 signed, is limited by the stall enable instead (Section 6). This
report uses the "off" results throughout; the "on" sweep is kept in
`results/quartus_sweep_shiftreg_ram.csv`.

## 6. Worst-case timing

**Table 3 — Fmax, slow 85 °C, and critical path.**

| Configuration | Fmax | Logic levels | Critical path |
|---|---|---|---|
| 3 × 3 × 8 u / s | 127.8 / 121.9 MHz | 6 / 6 | PE operand register → Dadda tree → product register |
| 5 × 5 × 8 u | 118.2 MHz | 5 | same |
| 7 × 7 × 8 u | 125.8 MHz | 5 | same |
| 7 × 7 × 8 s | 113.0 MHz | 2 | `out_valid` → stall enable of a PE result register |
| 3 × 3 × 16 u / s | 97.1 / 96.5 MHz | 8 / 8 | PE operand register → Dadda tree → product register |
| 5 × 5 × 16 u / s | 95.4 / 93.2 MHz | 7 / 7 | same |

- **The clock does not fall with N.** Every PE talks only to its neighbours, so the critical path
  is one PE's multiplier at every size. The stand-alone Dadda trees reach 147.4 MHz (8 × 8) and
  100.6 MHz (16 × 16); inside the larger array, routing costs 13–20 % at 8 bit and 3–5 % at 16 bit.
- **The global stall enable is the scaling limit of this design.** `en = !out_valid | out_ready`
  drives the clock enable of every register in the array, about 4,100 at 7 × 7. In the 7 × 7 signed
  build this net, not the multiplier, set the clock (2 logic levels, 8.8 ns of mostly routing). A
  larger array would need the enable pipelined or replicated, or a design without global stall
  (e.g. output buffering that absorbs backpressure).
- Every configuration clears 50 MHz with margin: the slowest, 5 × 5 × 16 signed, runs at 93 MHz.

## 7. Latency and throughput

**Table 4 — performance per configuration (unsigned).**

| N × N | Elements | Latency (cycles) | Latency at own Fmax | Matrices / s at own Fmax | G MAC / s at own Fmax | On the 50 MHz board: matrices / s · G MAC / s |
|---|---|---|---|---|---|---|
| 3 × 3 | 8 bit | 11 | 86 ns | 42.6 M | 1.15 | 16.7 M · 0.45 |
| 5 × 5 | 8 bit | 17 | 144 ns | 23.6 M | 2.96 | 10.0 M · 1.25 |
| 7 × 7 | 8 bit | 23 | 183 ns | 18.0 M | **6.17** | 7.1 M · 2.45 |
| 3 × 3 | 16 bit | 11 | 113 ns | 32.4 M | 0.87 | 16.7 M · 0.45 |
| 5 × 5 | 16 bit | 17 | 178 ns | 19.1 M | 2.38 | 10.0 M · 1.25 |

![Multiply-accumulates per second vs matrix size](figures/throughput_vs_n.svg)

- **Throughput grows with N²**: the array performs N² MACs every cycle, and the clock stays flat.
  The number of matrices per second falls only as 1/N, because a matrix takes N cycles to stream in
  (N³ MACs at N² per cycle). On the 50 MHz board the 8- and 16-bit curves coincide: the cycle
  counts do not depend on the element width.
- **Latency grows with N**, not N² (3N + 2 cycles): the slices stream in over N cycles and the
  wavefront needs 2(N − 1) cycles to cross the array.

![Latency vs matrix size](figures/latency_vs_n.svg)

**Why so many PEs?** Doing the same N³ MACs with one PE-sized multiply-accumulate unit (≈ 200 LEs
at 8 bit, ≈ 128 MHz) would take N³ cycles per matrix. For 7 × 7 that is 343 cycles, about 0.37 M
matrices/s, against 18.0 M/s for the array: 49× the throughput for 49× the PEs (an estimate from the
PE figures, not a built design). The systolic array turns area into throughput with no loss of clock
and no loss of efficiency, which a shared-bus or broadcast design would not.

## 8. Scaling with N and element width

![Throughput per area vs matrix size](figures/efficiency_vs_n.svg)

| | 3 × 3 | 5 × 5 | 7 × 7 |
|---|---|---|---|
| 8 bit: G MAC/s per 1,000 LEs | 0.64 | 0.59 | 0.63 |
| 16 bit: G MAC/s per 1,000 LEs | 0.13 | 0.13 | — |

- **Throughput per area is independent of N.** Area and work both grow with N², and the clock stays
  flat. A larger array is not less efficient, only larger, until it no longer fits.
- **16-bit elements are 4.6–4.9× less efficient** than 8-bit: 3.7× the area per PE (W² multiplier)
  and a 0.76–0.81× clock (deeper tree).
- **The device sets the size limit:** 8-bit arrays up to 7 × 7 (44 % of the LEs), 16-bit up to
  5 × 5 (83 %; 91 % with the bench).

## 9. Signed operation

| Configuration | LEs unsigned → signed | Fmax |
|---|---|---|
| 3 × 3 × 8 | 1,798 → 1,828 (+1.7 %) | 127.8 → 121.9 MHz (−4.7 %) |
| 7 × 7 × 8 | 9,839 → 9,992 (+1.6 %) | 125.8 → 113.0 MHz (−10.2 %, stall-enable path, Section 6) |
| 3 × 3 × 16 | 6,690 → 6,804 (+1.7 %) | 97.1 → 96.5 MHz (−0.6 %) |
| 5 × 5 × 16 | 18,499 → 18,758 (+1.4 %) | 95.4 → 93.2 MHz (−2.3 %) |

Signed elements cost the Baugh-Wooley constant inside each multiplier and the sign extension of the
product: 1.4–1.7 % LEs, no extra cycles. The Fmax changes are place-and-route variation, except at
7 × 7, where the critical path moved to the stall enable. Latency and throughput on the board are
identical for signed and unsigned.

## 10. On-board results (50 MHz)

**Table 5 — measured on the DE0-Nano.** Every configuration: 42 single matrices and 4 bursts of
⌊256 / N⌋ matrices back to back; every row of C checked.

| Configuration | Latency | One matrix every | Burst (cycles) | Throughput | Matrices checked | Board LEs | Memory bits | Worst slack |
|---|---|---|---|---|---|---|---|---|
| 3 × 3 × 8 u / s | 11 cyc = 220 ns | 3 cycles | 85 matrices in 264 | 16.7 M/s | 382 / 382 | 3,147 / 3,172 | 30,208 | 0.145 / 0.149 ns |
| 5 × 5 × 8 u / s | 17 cyc = 340 ns | 5 cycles | 51 in 268 | 10.0 M/s | 246 / 246 | 6,580 / 6,606 | 57,088 | 0.121 / 0.152 ns |
| 7 × 7 × 8 u / s | 23 cyc = 460 ns | 7 cycles | 36 in 269 | 7.14 M/s | 186 / 186 | 11,574 / 11,663 | 66,816 | 0.120 / 0.162 ns |
| 3 × 3 × 16 u / s | 11 cyc = 220 ns | 3 cycles | 85 in 264 | 16.7 M/s | 382 / 382 | 8,259 / 8,376 | 58,880 | 0.114 / 0.116 ns |
| 5 × 5 × 16 u / s | 17 cyc = 340 ns | 5 cycles | 51 in 268 | 10.0 M/s | 246 / 246 | 20,383 / 20,709 | 93,952 | 0.118 / 0.142 ns |

- **The hardware behaves exactly as simulated.** Latency is 3N + 2 for every single matrix, and a
  burst of M matrices takes (M − 1)·N + L + 1 cycles with zero stall cycles: one matrix every N
  cycles with no gap, for every configuration.
- **The bench adds 1.3–2.0 k LEs** (JTAG bridge, bench engine, wider result path for larger N)
  and its vector RAMs (the memory bits). 5 × 5 × 16 bit uses 91–93 % of the device's LEs with the
  bench and still meets timing.

## 11. Figures of merit — comparison baseline

Unsigned, analysis revision. For comparison with the second matrix-multiplier design.

| Configuration | LEs | Fmax | Latency | Throughput | G MAC/s | G MAC/s per kLE |
|---|---|---|---|---|---|---|
| 3 × 3 × 8 | 1,798 | 127.8 MHz | 11 cycles = 86 ns | 1 matrix / 3 cycles = 42.6 M/s | 1.15 | 0.64 |
| 5 × 5 × 8 | 4,988 | 118.2 MHz | 17 cycles = 144 ns | 1 / 5 cycles = 23.6 M/s | 2.96 | 0.59 |
| 7 × 7 × 8 | 9,839 | 125.8 MHz | 23 cycles = 183 ns | 1 / 7 cycles = 18.0 M/s | 6.17 | 0.63 |
| 3 × 3 × 16 | 6,690 | 97.1 MHz | 11 cycles = 113 ns | 1 / 3 cycles = 32.4 M/s | 0.87 | 0.13 |
| 5 × 5 × 16 | 18,499 | 95.4 MHz | 17 cycles = 178 ns | 1 / 5 cycles = 19.1 M/s | 2.38 | 0.13 |
| 7 × 7 × 16 | 37,761 (est.) | — | — | does not fit | — | — |

## 12. Conclusions

1. **The output-stationary systolic array delivers N² MACs per cycle at a clock independent of N:**
   one N × N product every N cycles, up to 6.2 G MAC/s for 7 × 7 8-bit matrices at 126 MHz, with a
   fixed 3N + 2-cycle latency.
2. **Neighbour-only wiring is what makes it scale.** Each operand enters once and is reused N times
   on its way through the array. The critical path stays inside one PE (the multiplier) at every
   size.
3. **Area ∝ N² and throughput ∝ N², so efficiency is constant in N** (≈ 0.6 G MAC/s per kLE at
   8 bit). The device size, not the architecture, limits the matrix size.
4. **Element width is the expensive parameter:** 16-bit elements cost 3.7× the area per PE and are
   4.6–4.9× less efficient. On the EP4CE22 they are supported up to 5 × 5.
5. **Signed elements are almost free** (+1.4–1.7 % LEs), thanks to the reused Baugh-Wooley
   multiplier.
6. **Two implementation details mattered on this FPGA.** RAM-based shift registers had to be turned
   off (up to +11 % Fmax), and the global stall enable becomes a critical path at 7 × 7 (≈ 4,100
   enables).
7. Reusing the verified Dadda multiplier unchanged made each PE a short, simple design: operand
   registers, multiplier, one adder.

## 13. Limitations

- **N is a compile-time parameter.** One build multiplies matrices of one size; a runtime-variable
  size (padding smaller matrices) was not implemented.
- **No DSP blocks:** the device's 66 18 × 18 multipliers (132 9-bit) would cover a 7 × 7 8-bit
  array's 49 multipliers. They were excluded by the project rule (no `*` in the RTL).
- **Result width is exact** (2W + ⌈log₂N⌉); no rounding or saturation to W bits is offered.
- **The global stall** reaches every register. It is fine up to 7 × 7 but would need restructuring
  for larger arrays (Section 6).
- **All timing is worst-case STA** (slow 85 °C); the design was not delay-probed.
- **The 7 × 7 × 16 figure** is a synthesis estimate (no fit attempted, as the design is 169 % of the
  device). 5 × 5 × 8 signed was built for the board but not included in the analysis sweep.
- **Board tests use 2,884 matrices.** Correctness over the operand space rests on simulation
  (directed corner matrices + 450 random pairs per configuration) and on the board's random tests.

## 14. Data sources and reproduction

| Result | File |
|---|---|
| Simulation summary | `../results/sim_summary.csv` |
| Cost/timing sweep (9 configurations, shift-register recognition off) | `../results/quartus_sweep.csv`, `../results/reports/` |
| Same sweep with recognition on (Quartus default) | `../results/quartus_sweep_shiftreg_ram.csv` |
| 7 × 7 × 16 synthesis estimate | `../results/synthesis_estimate_7x7_w16.txt` |
| Board builds (cost, slack) | `../results/board_builds.csv` |
| Board latency/throughput | `../results/board_results.csv`, `../results/board/*.json` |
| Reused multiplier | `../../../multiplier/tree_multiplier/` |

```bash
python common/scripts/run_questa.py matrix_multiplier/2d_systolic_array/sim
/d/Quartus_Prime_Lite/quartus/bin64/quartus_sh -t matrix_multiplier/2d_systolic_array/scripts/setup_project.tcl
python common/scripts/quartus_sweep.py matrix_multiplier/2d_systolic_array      # fast_sta set in sweep.json
python common/scripts/build_board.py matrix_multiplier/2d_systolic_array
python common/host/bench.py matrix_multiplier/2d_systolic_array                 # matrix mode (bench_matmul.py)
python matrix_multiplier/2d_systolic_array/report/make_figures.py               # regenerate the figures
```
