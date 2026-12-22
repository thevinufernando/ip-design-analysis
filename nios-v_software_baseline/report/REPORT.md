# Software Baseline on Nios V/m — Evaluation Report

**Project:** `nios-v_software_baseline` · **Device:** Cyclone IV E EP4CE22F17C6N (DE0-Nano) ·
**Tools:** Quartus Prime Lite 25.1std, Platform Designer, RiscFree 25.1std toolchain
(riscv32-unknown-elf-gcc 13.2.0) · **Data:** `../results/` ·
**Compared with — multipliers:** [shift-and-add](../../multiplier/shift_and_add_core/report/REPORT.md) ·
[sequential](../../multiplier/sequential_multiplier/report/REPORT.md) ·
[array](../../multiplier/array_multiplier/report/REPORT.md) ·
[tree](../../multiplier/tree_multiplier/report/REPORT.md) ·
**dividers:** [shift-and-subtract](../../divider/shift_and_substract_core/report/REPORT.md) ·
[sequential](../../divider/sequential_divider/report/REPORT.md) ·
[pipelined array](../../divider/array_divider/report/REPORT.md) ·
[multiplicative](../../divider/multiplicative_divider/report/REPORT.md) ·
**matrix multipliers:** [2D systolic array](../../matrix_multiplier/2d_systolic_array/report/REPORT.md) ·
[fused dot-product engine](../../matrix_multiplier/pipelined_fused_dot-product_engine/report/REPORT.md)

## 1. Summary

The software baseline answers the question: *what does a multiplication, a division or a matrix
product cost when the CPU has no multiply/divide hardware?* A Nios V/m soft processor (RISC-V RV32I,
no M extension) was built on the same FPGA and clock as the hardware multipliers, dividers and
matrix multipliers. It runs C code compiled with `-march=rv32i`, so every product and quotient is
made from basic instructions only (add, shift, branch).

- **Main reference: the compiler's operators.** These are `*`, `/` and `%`, what a programmer
  writes; GCC turns them into calls to libgcc's software routines.
- **Second reference: a hand-written routine**, the software twin of the simplest hardware design.
  For multiplication that is shift-and-add, for division restoring shift-and-subtract.
- **Matrix multiplication** has no C operator, so it is written in C with `*` for every element
  product: an optimised version (the reference) and a straightforward triple loop for comparison.
- **Board runs:** multiplication with 48 vectors per routine (960 products); division with 64 vectors
  per routine (1,280 quotient/remainder pairs); matrix multiplication with 16 matrix pairs per routine
  (384 matrix products). **0 errors** in all three.

### Multiplication

| Finding | Evidence |
|---|---|
| **Compiler `*` on Nios V/m: 128 cycles (8-bit) to 14,226 cycles (128-bit) per product** | Unsigned means at 50 MHz: 2.6 µs / 4.4 / 18.2 / 73.2 / 285 µs for W = 8…128 |
| **Every hardware multiplier is 13–1,829× faster than the compiler `*`** | Smallest design (sequential v2): 13–110×; Dadda tree at 64 bit: 2 cycles vs 3,658 (1,829×) |
| **The gap grows with width** | Software cost grows ≈ W² (≈ 4× per width doubling from 32 bit on: 910 → 3,658 → 14,226), sequential hardware ≈ W (2×), trees ≈ constant |
| **The CPU system is larger than most of the multipliers it replaces** | 5,324 LEs + 38 M9K vs 40–405 LEs (sequential v2) and 131–2,966 LEs (combinational, ≤ 32 bit) |
| **Per logic element, hardware gives ≈ 340–2,600× the throughput** | Best: shift-add comb at 8 bit (2,591×), radix-256 at 32–128 bit (1,685–2,020×) |
| **The compiler `*` is data-dependent: 5–14× between operands** | 32-bit: 105 cycles for 1 × 1, up to 1,035 for full-length operands (signed: 124 – 1,770) |
| **Signed costs the compiler `*` 1.3–1.7× at 8–32 bit** (up to 4.6× for one operand pair) | Negative operands are sign-extended to 32/64 bits before the libgcc call: 8-bit −1 × −1 400 vs 136 cycles, 32-bit −1 × 1 481 vs 105 |
| **Compiler `*` beats the hand-written shift-and-add by 7–73 %** (unsigned) | libgcc stops when the multiplier runs out of set bits; the hand-written loop always does W iterations |

![Cycles per product: compiler '*' vs every hardware design](figures/latency_vs_c.svg)

### Division

| Finding | Evidence |
|---|---|
| **Compiler `/` `%` on Nios V/m: 197 cycles (8-bit) to 5,954 cycles (128-bit) per division, typical** | Unsigned, random operands: 3.9 / 5.4 / 6.6 / 45.5 / 119 µs for W = 8…128; worst case 474 – 21,628 cycles |
| **Every hardware divider is faster than the compiler: 5.5–114× typical, 21–342× worst case** | Smallest design (sequential restoring, 73–1,018 LEs): 9.9–46× typical, 47–168× worst case |
| **The time depends on the quotient's length: 8–86× between operands** | 32-bit: 65–1,546 cycles; random pairs whose lengths differ by ≤ 4 bits average 151 cycles, by ≥ 16 bits 1,230 |
| **The gap to hardware is smallest at 32 bit and jumps at 64 bit** | libgcc's 32-bit divide is a short assembly loop (328 cycles typical); its 64-bit divide is generic C on 16-bit half-words (2,277, 6.9× more) |
| **`q = a / b; r = a % b` divides twice** | The operators are separate libgcc calls, and the modulo routine reruns the whole division loop |
| **Compiler vs hand-written loop: the compiler wins on typical operands, the loop in the worst case** | Compiler 1.4–3.4× faster on random operands from 16 bit up; hand-written 1.0–2.6× faster in the worst case, with nearly constant time |
| **Per logic element, the simple hardware dividers give ≈ 140–6,100× the throughput** | Pipelined array: 901–2,133× at 16–64 bit. Multiplicative dividers: only 14–91× |
| **Division costs more than multiplication in software** | Worst case 1.4–3.0× the slowest product of the same width |

![Cycles per division: compiler '/' '%' vs every hardware divider](figures/div_latency_vs_c.svg)

### Matrix multiplication

| Finding | Evidence |
|---|---|
| **Optimised C on Nios V/m: 2,552 cycles (3 × 3, 8 bit) to 65,776 cycles (7 × 7, 16-bit signed) per matrix product, typical** | 84–200 cycles per multiply-accumulate (MAC); 7 × 7 × 8 unsigned: 0.61 ms, 1,650 products/s |
| **Careful C is 2.2–9.3× faster than the straightforward triple loop** | Constant sizes and unrolled loops, 32-bit products (no `__muldi3`), narrow accumulators; signed values multiplied as magnitudes |
| **The time follows the bit length of the operand the multiply loop counts on** | GCC picks it (multiplication commutes): A's element in the unsigned routines, B's magnitude in the signed ones. 7 × 7 × 8 unsigned: 11,530 cycles (A = identity) to 46,369 (A = MIN) |
| **Both hardware designs are 2–3 orders of magnitude faster** | Systolic array: 232–1,445× (latency), 851–4,787× (throughput); fused engine: 150–1,061× and 284–1,342× |
| **The gap grows with N** | Software work ∝ N³; systolic 3N + 2 cycles and one matrix every N; fused engine N + N² + pipeline, one matrix every N² |
| **Per logic element: 618–2,943× the Nios system's throughput** | Even the smallest engine (3 × 3 × 8 fused, 915 LEs, 1/6 of the CPU system) is 150× faster per product |

![Cycles per matrix: software vs both hardware matrix multipliers](figures/mat_cycles_vs_hw.svg)

## 2. What was built

### 2.1 Hardware: Nios V/m system

The Platform Designer system is created by a script (`hw/niosv_sys.tcl`) and contains:

| Component | Purpose |
|---|---|
| Nios V/m (`intel_niosv_m`) | RV32I + Zicsr microcontroller core, pipelined, **no multiply/divide hardware**, JTAG debug module |
| 32 KB on-chip RAM | program and data, reset vector at address 0 (64 KB does not fit: it needs 64 of the 66 M9K blocks) |
| JTAG UART | `printf`-style output to the PC over the USB-Blaster |
| `cycles` PIO | reads a free-running 32-bit counter in the board top (`board/niosv_board_top.sv`) |

The cycle counter runs on `CLOCK_50`, the same 50 MHz clock that drives every hardware multiplier on
the bench, so software cycles and hardware latency cycles are directly comparable. Nios V/m offers
no `rdcycle` counter (the Zicntr extension is only listed for Nios V/c), hence the fabric counter.

Nios V/g was not used: its M extension is always enabled (the IP marks `enableMulDiv` as not
modifiable), and the baseline is meant to show a CPU without a multiplier or divider. The division
and matrix benchmarks run on the same system and bitstream as the multiplication benchmark.

### 2.2 Software — multiplication

All routines share one signature, `fn(a, b, p)`: operands and the full 2W-bit product are arrays of
32-bit words, as they would be for numbers wider than a register.

| Family | Routines | How the product is formed |
|---|---|---|
| **Compiler `*`** (`c_*`) | 8, 16, 32 bit | `(uint32_t)a * b` or `(uint64_t)a * b`. Without the M extension GCC calls libgcc: `__mulsi3` (32 × 32 → 32) for 8/16 bit, `__muldi3` (64 × 64 → 64) for 32 bit |
| | 64, 128 bit | C has no 128/256-bit type on RV32, so the product is built the way a programmer would: `*` on 32-bit words (schoolbook, N² word products, each a `__muldi3` call) plus carry propagation. Signed: unsigned product, then subtract the other operand from the high half for each negative operand |
| **Hand-written shift-and-add** (`sa_*`) | 8 … 128 bit | The sequential v2 algorithm in C: W iterations of "if the multiplier LSB is set, add the multiplicand to the high half; shift {high, low} right". Signed: two's complement, the last partial product is subtracted (as in the RTL) |

Build facts (`scripts/build_sw.py`):

- **ISA check:** the build fails if the disassembly contains any `mul`, `mulh*`, `div*` or `rem*`
  instruction. The image links `__mulsi3` (36 bytes) and `__muldi3` (152 bytes) from libgcc.
- **Compiler options:** `-O2 -march=rv32i -mabi=ilp32` (from the BSP), `-fstack-protector-strong`
  disabled (it adds stack-canary code to the routines with local arrays).
- **Unrolling:** every word loop of the multi-word routines carries `#pragma GCC unroll`, so all
  words stay in registers. Without it, GCC kept the 128-bit routine's arrays on the stack, which
  made it 2.3× slower (35,125 instead of 15,228 cycles).
- **Image:** 27.5 KB of the 32 KB RAM (text 25.1 KB, mostly the HAL and C library; the multiply routines total
  about 4.9 KB, libgcc included).

### 2.3 Software — division

A separate program (`sw/src_div/`), because both benchmarks together do not fit the 32 KB RAM. Every
routine has the signature `fn(a, b, res)`. The result is `{r, q}` on 2W bits, remainder in the high
half, the same layout as the hardware dividers on the bench. The routines follow the hardware's
RISC-V / C rules: the quotient truncates toward zero and the remainder takes the dividend's sign;
b = 0 gives q = all ones and r = a; MIN / −1 gives q = MIN and r = 0.

| Family | Routines | How q and r are formed |
|---|---|---|
| **Compiler `/` `%`** (`c_*`) | 8, 16, 32 bit | `q = a / b; r = a % b` on `uint8_t` … `int32_t`. GCC calls libgcc's `__udivsi3` / `__umodsi3` (signed: `__divsi3` / `__modsi3`) |
| | 64 bit | the same on `uint64_t` / `int64_t`: `__udivdi3` / `__umoddi3` (signed: `__divdi3` / `__moddi3`) |
| | 128 bit | C has no 128-bit type on RV32, so a programmer writes multi-word long division: **Knuth's algorithm D** on 32-bit digits. Each quotient digit is estimated with one `uint64_t` `/` (`__udivdi3`), corrected, and its multiple of the divisor subtracted with `uint64_t` `*` (`__muldi3`). Signed: sign-magnitude |
| **Hand-written shift-and-subtract** (`sd_*`) | 8 … 128 bit | The sequential restoring divider's algorithm in C: W iterations of "shift {r, q} left; if r ≥ d, subtract and set the quotient bit". Multi-word for 32–128 bit, with word loops unrolled as for the multiplier. Signed: sign-magnitude around the unsigned loop, as in the RTL |

- **Special cases in the C code:** in C, `x / 0` and `MIN / −1` are undefined behaviour, so the
  `c_*` routines test for b = 0 (and for MIN / −1 at 32 and 64 bit) before dividing, as a careful
  programmer must. At 8 and 16 bit the operands are promoted to `int`, so MIN / −1 does not
  overflow there.
- **ISA check:** the same disassembly check as for multiplication passes, with no `div*` or `rem*`
  instruction. The image links libgcc's 32-bit routines (`div.S`, about 180 bytes) and its 64-bit
  divide/modulo routines (about 7.8 KB together).
- **Image:** 18.8 KB. The first build overflowed the RAM by 6 KB: the default HAL pulls in newlib's
  buffered stdio (`malloc`, `FILE`), and libgcc's 64-bit division adds ≈ 7.8 KB. The division program
  therefore has its own BSP (`sw/bsp_div`) with the HAL's **lightweight device-driver API**, so
  `alt_putchar` writes straight to the JTAG UART. The measured routines do not use the HAL, and the
  calibration is the same 18 cycles. The multiplication program keeps the BSP it was measured with.

### 2.4 Software — matrix multiplication

A third program (`sw/src_mat/`), with its own lightweight BSP like the division program, multiplies
N × N matrices (N = 3, 5, 7) of 8- or 16-bit elements, signed or unsigned: the problem sizes of the
two hardware matrix multipliers. Every element product is the C `*`, and the results are exact (the
hardware's 2W + ⌈log₂N⌉ bits).

| Family | Routines | How C is formed |
|---|---|---|
| **Optimised** (`mm_*`, the reference) | one function per (N, W, sign), generated by macros | constant loop bounds, the k-loop of each dot product fully unrolled, row i of A held in registers; every product a 32-bit `*` (`__mulsi3`), since a 16 × 16 product fits 32 bits; accumulators 32-bit for 8-bit elements and 64-bit for 16-bit; signed elements multiplied as magnitudes, sign applied as (p ^ s) − s |
| **Straightforward** (`mmn_*`) | one generic function per element type, N at run time | the usual i-j-k triple loop, `acc += (int64_t)A[i][k] * B[k][j]` (64-bit products, `__muldi3`) |

- **Why magnitudes:** `__mulsi3` loops once per bit of its second operand. A negative 8- or 16-bit
  element sign-extended to 32 bits would cost 32 iterations; its magnitude costs at most W. The
  magnitudes and signs of B are computed once per matrix (N² work), A's once per row.
- **ISA check:** no `mul` or `div` instruction in the image. The disassembly confirms the structure:
  each optimised 7 × 7 routine contains 7 `__mulsi3` calls (the unrolled dot product) and 88–184
  instructions; the straightforward routines call `__muldi3`.
- **Image:** 12.4 KB.

## 3. Method

- **Timing:** for each call, `t0 = counter; fn(a, b, p); t1 = counter` with **interrupts disabled**.
  The BSP also has no system-timer tick and uses the polled JTAG UART driver, so nothing can
  interrupt a measurement.
- **Calibration:** the same measurement around an empty routine (call + return + counter reads)
  gives **18 cycles in all 16 runs**; it is subtracted. The reported "net" cycles are therefore the
  cost of calling the routine with operands in memory and getting the full product back in memory.
- **Vectors:** per routine 8 corner cases (0 × 0, 1 × 1, all-ones, MIN × MIN, MAX × MAX, MIN × MAX,
  −1 × 1, 0x55… × 0xAA…) + 40 random vectors (xorshift32, fixed seed per routine).
- **Verification:** the host (`scripts/run_sw.py`) checks every product against Python's exact
  integers: **960 products, 0 errors**.
- **Division vectors:** per routine 16 corner pairs (x / 0, MIN / −1, division by one and by two,
  equal operands, 1 / MAX, alternating patterns) + 48 random pairs. Uniform random operands would
  almost always give a quotient of 0 or 1, so, as on the hardware bench, each random operand is,
  with probability 1/2, shortened to a random number of significant bits (and negated with
  probability 1/2 when signed). The same operands are used for the `sd_*` and `c_*` routine of a width.
  Because the libgcc routines' time depends on the data, the report gives the **typical** cost
  (mean over the 48 random pairs) and the **worst case** (maximum over all 64).
- **Division verification:** every `{r, q}` is checked against Python's exact integers with the
  RISC-V rules: **1,280 results, 0 errors**. Before the board run, the same C code compiled for the
  PC (MSYS2 gcc) passed 583,424 checks: 8-bit exhaustive, and 20,000 random + 64 corner pairs per
  wider routine.
- **Hardware side:** latency and initiation interval (II) measured on the board by the bench at
  50 MHz (`board_results.csv` of each design). For sequential designs at widths that were not run on
  the board, L = II = ⌈W/k⌉ + 1, the value every board run matched. Area is the analysis-revision
  LE count (DUT between input/output registers, `quartus_sweep.csv`). Dividers
(`scripts/compare_div.py`):
  - Where a width was not run on the board, L comes from the design's cycle formula, which every
    board run matched: restoring W + 1, radix-4 W/2 + 2, pipelined W + 2 with II = 1,
    multiplicative 7 + M·c + 1.
  - For the multiplicative dividers, whose latency depends on the data, L is the worst case and II
    the burst average.
- **Matrix vectors:** per routine 6 corner pairs (0 × random, I × random, MAX × MAX, MIN × MIN,
  all-ones × all-ones, MIN × MAX) + 10 random pairs whose elements have random bit lengths and signs
  (the hardware bench's distribution). The optimised and the straightforward routine of a size see
  the same matrices. Typical = mean over the 10 random pairs, worst = maximum over all 16.
- **Matrix verification:** every element of C is checked against Python's exact integers: **384
  products (10,624 elements), 0 errors**. Before the board run, the same C code compiled for the PC
  passed 11,240,000 element checks against an independent reference. The empty-call calibration is
  again 18 cycles.
- **Hardware side (matrices):** latency L (first slice in → last row of C out) and the matrix interval
  II, both measured by the bench at 50 MHz, for the systolic array and the fused dot-product engine
  (`scripts/compare_mat.py`). Area is the analysis-revision LE count (the fused engine with 3 tree
  stages per pipeline segment).

## 4. Software results — multiplication

### 4.1 Cycles per product

Net cycles at 50 MHz, mean of 48 vectors (min – max):

| W × W | Compiler `*` unsigned | Compiler `*` signed | Hand-written unsigned | Hand-written signed |
|---|---|---|---|---|
| 8 | **128** (59 – 164) | **216** (59 – 428) | 182 (165 – 197) | 211 (198 – 222) |
| 16 | **222** (52 – 277) | **297** (48 – 449) | 385 (355 – 419) | 412 (391 – 431) |
| 32 | **910** (105 – 1,035) | **1,294** (124 – 1,770) | 1,018 (760 – 1,294) | 1,333 (1,128 – 1,534) |
| 64 | **3,658** (434 – 3,989) | **3,663** (444 – 4,012) | 3,953 (3,045 – 4,901) | 4,562 (3,780 – 5,380) |
| 128 | **14,226** (1,560 – 15,636) | **14,308** (1,619 – 15,809) | 15,228 (12,254 – 18,270) | 16,465 (13,713 – 19,345) |

| W × W | Compiler `*` unsigned: time per product | Products per second |
|---|---|---|
| 8 | 2.6 µs | 392,000 |
| 16 | 4.4 µs | 225,000 |
| 32 | 18.2 µs | 55,000 |
| 64 | 73.2 µs | 13,700 |
| 128 | 285 µs | 3,500 |

![Software cycles per product vs width](figures/sw_cycles.svg)

From 32 bits on, each width doubling costs ≈ 4× (910 → 3,658 → 14,226): twice as many bits, each
processed on twice as many words. Up to 16 bits the whole product fits one register (a single `__mulsi3` call), so
the cost grows more slowly there (128 → 222 → 910).

### 4.2 How libgcc multiplies — and why the time depends on the operands

`__mulsi3` is a 6-instruction loop: *if the multiplier LSB is set, add the multiplicand; shift the
multiplicand left and the multiplier right; repeat while the multiplier is not zero*. It stops as
soon as the multiplier has no set bits left. `__muldi3` runs the same loop on the low words
(32 × 32 → 64 bit) and calls `__mulsi3` for the cross terms **only if a high word is non-zero**.

Net cycles for the corner cases:

| Operands | `c_u8` | `c_s8` | `c_u16` | `c_s16` | `c_u32` | `c_s32` | `c_u64` | `c_u128` |
|---|---|---|---|---|---|---|---|---|
| 0 × 0 | 63 | 63 | 56 | 52 | 108 | 127 | 437 | 1,563 |
| 1 × 1 | 59 | 59 | 52 | 48 | 105 | 124 | 434 | 1,560 |
| −1 × 1 (all-ones × 1) | 59 | 59 | 52 | 48 | 105 | **481** | 2,102 | 11,568 |
| all-ones × all-ones | 136 | **400** | 217 | **389** | 942 | **1,677** | 3,773 | 14,907 |
| MIN × MIN (only MSB set) | 164 | **428** | 277 | **449** | 1,035 | **1,770** | 3,218 | 6,198 |
| MAX × MAX | 125 | 125 | 206 | 202 | 915 | 934 | 3,692 | 14,772 |

What the table shows:

- **Small operands are cheap.** A zero or one multiplier ends the loop after one iteration: 52–108
  cycles at 8–32 bit, against up to 1,035 for full-length operands. Random operands almost always
  have their top bit set, so the random-vector means sit near the maximum.
- **Signed operands are expensive at 8–32 bit.** A negative `int8_t`/`int16_t` is sign-extended to
  a 32-bit `int` before `__mulsi3`, so the loop runs 32 times instead of 8 or 16 (−1 × −1: 400 vs
  136 cycles at 8 bit). At 32 bit, `int64_t` operands make the high word `0xFFFFFFFF`, which adds a
  `__mulsi3` cross-term call (1,770 vs 1,035 cycles).
- **Signed is free at 64/128 bit** (3,663 vs 3,658): the word products are unsigned and the sign
  correction is a few subtractions.
- **Skipping an add can cost more than doing it.** MIN × MIN (one set bit) is slower than
  all-ones × all-ones at 8 bit (164 vs 136). In `__mulsi3` the skip is a *taken* branch, which on
  Nios V/m costs more than the not-taken branch plus the single `add` it avoids.

### 4.3 Compiler `*` vs the hand-written shift-and-add

| W × W | Unsigned: compiler faster by | Signed: compiler faster by |
|---|---|---|
| 8 | 1.43× | 0.98× (hand-written 3 % faster) |
| 16 | 1.73× | 1.39× |
| 32 | 1.12× | 1.03× |
| 64 | 1.08× | 1.25× |
| 128 | 1.07× | 1.15× |

The compiler `*` wins nearly everywhere: libgcc ends its loop early and uses one-register
arithmetic, while the hand-written routine always performs W iterations of multi-word shifts. The
hand-written routine has the advantage of **predictable** timing (set by the
number of 1-bits in the multiplier: ±9–27 %, vs 5–14× for libgcc), which mirrors the hardware: the
sequential designs always take W + 1 cycles.

**Cycles per instruction.** `sa_u8` executes ≈ 83 instructions in 182 cycles, and the `__muldi3`
low-word loop ≈ 12 instructions per iteration in ≈ 28 cycles: **≈ 2.2 cycles per instruction**. The
instruction fetch over the AXI/Avalon interconnect and the taken-branch penalties keep the Nios V/m
well below one instruction per cycle.

## 5. Comparison with the hardware multipliers

All numbers are for unsigned W × W at 50 MHz. The hardware latency/II is the same for signed
operands in every design (signed handling adds no cycles).

### 5.1 Latency (one product)

| W | Compiler `*` | Sequential v2 | Radix-256 | Shift-and-add (comb.) | Array | Dadda tree |
|---|---|---|---|---|---|---|
| 8 | 128 | 9 (**14×**) | 2 (64×)ᶠ | 2 (64×) | 2 (64×) | 2 (**64×**) |
| 16 | 222 | 17 (**13×**)ᶠ | 3 (74×)ᶠ | 3 (74×) | 2 (111×) | 2 (**111×**) |
| 32 | 910 | 33 (**28×**) | 5 (182×) | 4 (227×) | 3 (303×) | 2 (**455×**) |
| 64 | 3,658 | 65 (**56×**) | 9 (406×) | 7 (523×) | 4 (915×) | 2 (**1,829×**) |
| 128 | 14,226 | 129 (**110×**) | 17 (837×)ᶠ ᵗ | no fit | no fit | not compiled |

Latency in clock cycles (speed-up over the compiler `*` in brackets). ᶠ L from ⌈W/k⌉ + 1, not run on
the board at that width. ᵗ 128-bit radix-256 reaches only 48.5 MHz (timing fails at 50 MHz).

![Hardware speed-up over the compiler '*'](figures/speedup_vs_c.svg)

Even the slowest hardware, which processes one bit per cycle exactly like the software loop, is
13–110× faster: one cycle per bit in hardware against ≈ 28 cycles per bit (≈ 12 instructions at
≈ 2.2 cycles each) in software, and the hardware adds all W bits of a partial product at once where
the software needs a carry chain of instructions per 32-bit word. The trees do the whole product in
one clock cycle, so their speed-up grows with the software's ≈ W² cost: 1,829× at 64 bit.

### 5.2 Area and throughput

The software solution costs the whole Nios V/m system:

| Part | LEs | Registers | M9K |
|---|---|---|---|
| Nios V/m core (prefetch, pipeline, CSRs, register file) | 2,968 | 1,445 | 2 |
| Debug module | 827 | 614 | 2 |
| Machine timer | 372 | 164 | 0 |
| Bus interconnect | 826 | 455 | 0 |
| JTAG UART + JTAG hub | 332 | 194 | 2 |
| 32 KB RAM | 0 | 0 | 32 |
| **System total** (incl. cycle counter, reset) | **5,324** | **2,952** | **38** |

Fmax of the system: 70.2 MHz (slow corner), so the CPU could run 1.4× faster than the 50 MHz used
here, which does not change the picture.

| W | Compiler `*` (Nios system) | Best hardware per LE | Throughput per LE vs software |
|---|---|---|---|
| 8 | 0.39 M products/s, 5,324 LEs | shift-and-add comb.: 25 M/s, 131 LEs | **2,591×** |
| 16 | 0.22 M/s | radix-256: 16.7 M/s, 292 LEs | **1,352×** |
| 32 | 0.055 M/s | radix-256: 10 M/s, 575 LEs | **1,685×** |
| 64 | 0.014 M/s | radix-256: 5.6 M/s, 1,111 LEs | **1,948×** |
| 128 | 0.0035 M/s | sequential v2: 0.39 M/s, 405 LEs | **1,450×** (radix-256: 2,020×ᵗ) |

![Area vs throughput at 32 and 64 bit](figures/area_throughput.svg)

Every hardware design lies 2–3 orders of magnitude above the dotted line (the Nios system's
throughput per LE). The smallest multiplier (sequential v2, 40–405 LEs) is **13–133× smaller** than
the CPU system and still 13–110× faster; the largest that fits (array 64 × 64, 12,149 LEs) is only
2.3× the CPU's size but 915× faster. The CPU additionally needs 38 M9K blocks (57 % of the device's
memory), none of which the hardware multipliers use.

## 6. Software results — division

### 6.1 Cycles per division

Net cycles at 50 MHz for one division (quotient and remainder): mean of the 48 random pairs
(minimum – maximum over all 64 pairs).

| W / W | Compiler `/` `%` unsigned | Compiler `/` `%` signed | Hand-written unsigned | Hand-written signed |
|---|---|---|---|---|
| 8 | **197** (60 – 474) | **219** (61 – 488) | 178 (157 – 181) | 230 (201 – 238) |
| 16 | **271** (69 – 835) | **332** (69 – 861) | 381 (339 – 387) | 472 (409 – 488) |
| 32 | **328** (65 – 1,546) | **385** (63 – 1,592) | 1,123 (1,100 – 1,330) | 1,238 (1,202 – 1,579) |
| 64 | **2,277** (90 – 6,831) | **1,986** (79 – 6,796) | 4,110 (4,061 – 4,579) | 4,323 (4,257 – 5,086) |
| 128 | **5,954** (379 – 21,628) | **8,482** (418 – 22,841) | 15,860 (15,754 – 17,040) | 16,260 (15,976 – 18,036) |

| W / W | Compiler `/` `%` unsigned: time per division (typical) | Divisions per second |
|---|---|---|
| 8 | 3.9 µs | 254,000 |
| 16 | 5.4 µs | 185,000 |
| 32 | 6.6 µs | 152,000 |
| 64 | 45.5 µs | 22,000 |
| 128 | 119 µs | 8,400 |

![Software cycles per division vs width](figures/div_sw_cycles.svg)

From 8 to 32 bit the typical compiler division grows only from 197 to 328 cycles: one 32-bit libgcc
loop handles all three widths, and its length follows the quotient, not the type. At 64 bit it
jumps 6.9×, because a different, much slower routine takes over (Section 6.2). The hand-written loop
grows with W: 22, 24, 35, 64 and 124 cycles per quotient bit from 8 to 128 bit, as more words must
be shifted and subtracted per bit.

### 6.2 How libgcc divides — and why the time depends on the operands

**32-bit `__udivsi3`** is a shift-and-subtract in two loops:
1. It shifts the divisor left (and a quotient bit left with it) until the divisor reaches the
   dividend.
2. It walks back down, subtracting wherever it fits.

Both loops run once per quotient bit, so the time follows the **quotient's length**, not the width.
`__umodsi3` simply calls `__udivsi3` and returns the remainder, so `q = a / b; r = a % b` runs the
whole division **twice**. The signed routines negate negative operands and call the same loop.

**64-bit `__udivdi3` / `__umoddi3`** are libgcc's generic C code, which divides in 16-bit half-word
digits. Each routine contains 28 calls to the 32-bit divide, modulo and multiply routines.

Net cycles for selected corner pairs:

| Operands | `c_u8` | `c_s8` | `c_u16` | `c_s16` | `c_u32` | `c_s32` | `c_u64` | `c_s64` | `c_u128` | `c_s128` |
|---|---|---|---|---|---|---|---|---|---|---|
| x / 0 (all-ones / 0) | 60 | 61 | 69 | 69 | 65 | 63 | 90 | 79 | 379 | 468 |
| all-ones / 1 | 450 | 186 | 791 | 191 | 1,382 | 175 | 6,831 | 1,049 | 15,417 | 4,380 |
| MIN / 1 | 446 | 488 | 835 | 861 | 1,546 | 1,592 | 3,098 | 3,198 | 5,758 | 5,945 |
| MIN / −1 | 150 | 477 | 171 | 850 | 146 | **74** | 188 | **103** | 2,758 | 5,946 |
| all-ones / all-ones | 144 | 175 | 165 | 180 | 140 | 164 | 275 | 1,049 | 2,729 | 4,381 |
| 1 / MAX | 150 | 161 | 171 | 166 | 146 | 150 | 188 | 291 | 2,849 | 2,894 |
| all-ones / 2 | 410 | 192 | 751 | 197 | 1,342 | 181 | 6,748 | 1,069 | 15,342 | 4,412 |

What the table shows:

- **Long quotients are expensive, short ones cheap.**
  - All-ones / 1 or / 2 (unsigned) and MIN / 1 (both) produce W-bit quotients: up to 1,546 cycles at
    32 bit.
  - Equal operands or 1 / MAX (quotient 1 or 0) take 140–180 cycles at 8–32 bit.
  - Over the random pairs at 32 bit, operands whose bit lengths differ by up to 4 (short quotient)
    average 151 cycles, those differing by 16 or more 1,230.
- **The signed sense of the same bit pattern matters.** All-ones is −1 when signed, so all-ones / 1
  is a 1-bit quotient there: 175 instead of 1,382 cycles at 32 bit.
- **Division by zero is the cheapest case** (60–90 cycles up to 64 bit) because the C code tests for
  it first. MIN / −1 is caught the same way at 32 and 64 bit (74 and 103 cycles). At 8 and 16 bit it
  is an ordinary `int` division of 2^(W−1) by 1, with a long quotient (477 and 850 cycles).
- **128 bit (Knuth D) is slowest with a one-word divisor.** All-ones / 1 needs four 64-by-32-bit
  `__udivdi3` + `__umoddi3` steps: 15,417 cycles. With a four-word divisor only one quotient digit is
  estimated: 2,729 cycles.

The hand-written loop always does W iterations, whatever the operands, and varies only by 8–31 %.
A quotient bit of 1 (keep the difference) costs a little more than a 0 at 32–128 bit, so b = 0
(all ones) is its slowest case: 1,330 cycles at 32 bit, against 1,100 for 1 / MAX.

### 6.3 Compiler `/` `%` vs the hand-written shift-and-subtract

| W / W | Typical: compiler faster by (unsigned / signed) | Worst case: hand-written faster by (unsigned / signed) |
|---|---|---|
| 8 | 0.90× (hand-written 10 % faster) / 1.05× | 2.62× / 2.05× |
| 16 | 1.41× / 1.42× | 2.16× / 1.76× |
| 32 | 3.42× / 3.22× | 1.16× / 1.01× |
| 64 | 1.80× / 2.18× | 1.49× / 1.34× |
| 128 | 2.66× / 1.92× | 1.27× / 1.27× |

- **On typical operands the compiler wins.** libgcc only loops over the quotient's bits, and most
  random-length operand pairs have short quotients.
- **In the worst case the hand-written loop wins at every width.** It does one pass per bit, while
  `q = a / b; r = a % b` does every libgcc pass twice. It is also nearly constant-time, like the
  hardware.

Unlike multiplication, the best choice depends on the data. With full-length quotients the
hand-written loop is the faster one, and a routine returning q and r from one pass would be faster
still.

**Multiplication vs division in software.** The worst-case division costs 2.9–3.0× the slowest
product at 8–16 bit and 1.4–1.7× at 32–128 bit:

| W | Slowest product | Slowest division |
|---|---|---|
| 8 | 164 | 474 |
| 16 | 277 | 835 |
| 32 | 1,035 | 1,546 |
| 64 | 3,989 | 6,831 |
| 128 | 15,636 | 21,628 |

The typical figures are not comparable: the multiplication vectors were uniform random, the division
vectors have random lengths.

## 7. Comparison with the hardware dividers

All numbers are for unsigned W / W at 50 MHz, the clock the Nios V/m runs at. The hardware latency
is the same for signed operands, except in the combinational divider (one more cycle at 8 and 64
bit, from its multicycle setting).

### 7.1 Latency (one division)

Latency in clock cycles (speed-up over the compiler `/` `%`: typical · worst case):

| W | Compiler typical (worst) | Combinational | Sequential restoring | Radix-4 | Pipelined array | NR, tree | GS, sequential |
|---|---|---|---|---|---|---|---|
| 8 | 197 (474) | 2 (98× · 237×) | 9 (22× · 53×) | 6ᶠ (33× · 79×) | 10 (20× · 47×) | 14 (14× · 34×) | 22 (8.9× · 22×) |
| 16 | 271 (835) | 4 (68× · 209×) | 17ᶠ (16× · 49×) | 10ᶠ (27× · 84×) | 18 (15× · 46×) | 20 (14× · 42×) | 35ᶠ (7.7× · 24×) |
| 32 | 328 (1,546) | 8 (41× · 193×) | 33 (9.9× · 47×) | 18 (18× · 86×) | 34 (9.7× · 46×) | 26 (13× · 60×) | 60 (5.5× · 26×) |
| 64 | 2,277 (6,831) | 20 (114× · 342×) | 65 (35× · 105×) | 34 (67× · 201×) | 66 (35× · 104×) | 32 (71× · 214×) | 113 (20× · 61×) |
| 128 | 5,954 (21,628) | not compiled | 129 (46× · 168×) | 66ᶠ ᵗ (90× · 328×) | not compiled | does not fit | 230 (26× · 94×) |

ᶠ L from the cycle formula, not run on the board at that width.
ᵗ 128-bit radix-4 reaches only 49.1 MHz (timing fails at 50 MHz).
Multiplicative dividers: worst-case L (one correction step).

![Hardware divider speed-up over the compiler](figures/div_speedup_vs_c.svg)

- **Every hardware divider is faster than the software at every width.** On typical operands the
  margin ranges from 5.5× (Goldschmidt with sequential multipliers at 32 bit) to 114× (combinational
  at 64 bit); in the worst case from 21× to 342×.
- **The margin follows the software, not the hardware.** The hardware latencies grow smoothly with
  W, while the software curve is flat from 8 to 32 bit and jumps at 64. So the speed-ups dip at
  32 bit (the sequential restoring divider is only 9.9× faster there) and rise again at 64 bit (35×).
- **Even the 1-bit-per-cycle sequential restoring divider, the same algorithm as the hand-written
  loop, is 34× faster than that loop at 32 bit** (33 against 1,123 cycles). One clock per quotient
  bit beats about 35 cycles of shifts, compares and multi-word subtracts.
- **Fixed latency is part of the advantage.** The hardware's L is the same for every operand pair (or
  one of two values for the multiplicative dividers). The software's time varies 8–86× and must be
  budgeted at its worst case.

### 7.2 Area and throughput

The software side is the same Nios V/m system as in Section 5.2 (5,324 LEs, 38 M9K).

| W | Compiler `/` `%` (Nios system) | Best hardware per LE | Throughput per LE vs software |
|---|---|---|---|
| 8 | 0.25 M divisions/s, 5,324 LEs | combinational: 25 M/s, 86 LEs | **6,092×** |
| 16 | 0.18 M/s | pipelined array: 50 M/s, 676 LEs | **2,133×** |
| 32 | 0.15 M/s | pipelined array: 50 M/s, 1,940 LEs (+ 1,257 memory bits) | **901×** |
| 64 | 0.022 M/s | pipelined array: 50 M/s, 6,844 LEs (+ 5,752 memory bits) | **1,771×** |
| 128 | 0.0084 M/s | sequential restoring: 0.39 M/s, 1,018 LEs | **241×** (radix-4: 347×ᵗ) |

Throughput per LE relative to the Nios system, all designs:

| W | Combinational | Sequential restoring | Radix-4 | Pipelined array | NR, tree | GS, sequential |
|---|---|---|---|---|---|---|
| 8 | 6,092× | 1,595× | 1,493× | 4,294× | 91× | 73× |
| 16 | 1,141× | 647× | 751× | 2,133× | 39× | 33× |
| 32 | 194× | 204× | 263× | 901× | 14× | 15× |
| 64 | 141× | 376× | 498× | 1,771× | 26× | 29× |
| 128 | — | 241× | 347×ᵗ | — | — | 19× |

![Area vs throughput at 32 and 64 bit, dividers](figures/div_area_throughput.svg)

- **Every hardware divider lies above the Nios system's throughput per LE.** The simple ones are
  2–4 orders of magnitude above it (141–6,092×).
- **The smallest divider (sequential restoring, 73–1,018 LEs) is 5–73× smaller** than the CPU
  system and still 10–46× faster on typical operands.
- **The pipelined array delivers one division per clock** (50 M/s on the board): 328× the
  software's typical rate at 32 bit, 2,277× at 64 bit.
- **The multiplicative dividers gain least (14–91×)**, matching their own report: built from LUTs,
  they are large for their speed.

## 8. Software results — matrix multiplication

### 8.1 Cycles per matrix product

Net cycles at 50 MHz for one N × N product (all N² elements of C): mean over the 10 random pairs
(minimum – maximum over all 16 pairs). The straightforward version's typical value is given for
comparison.

| N × N | Element | Optimised unsigned | Optimised signed | Cycles per MAC (optimised, u / s) | Straightforward (u / s) |
|---|---|---|---|---|---|
| 3 × 3 | 8 bit | **2,552** (1,059 – 3,822) | **2,982** (1,688 – 4,523) | 94.5 / 110.4 | 6,395 / 25,202 |
| 5 × 5 | 8 bit | **10,519** (4,257 – 16,982) | **12,698** (6,383 – 19,508) | 84.2 / 101.6 | 27,885 / 115,551 |
| 7 × 7 | 8 bit | **30,286** (11,530 – 46,369) | **33,228** (16,014 – 52,029) | 88.3 / 96.9 | 76,593 / 310,119 |
| 3 × 3 | 16 bit | **4,772** (1,103 – 7,106) | **5,400** (2,092 – 8,167) | 176.7 / 200.0 | 10,585 / 28,660 |
| 5 × 5 | 16 bit | **20,779** (4,637 – 32,362) | **23,937** (8,082 – 36,207) | 166.2 / 191.5 | 50,554 / 128,780 |
| 7 × 7 | 16 bit | **58,152** (12,463 – 88,462) | **65,776** (20,746 – 97,921) | 169.5 / 191.8 | 134,366 / 349,057 |

| N × N, optimised unsigned | 8 bit: time per product · products / s | 16 bit: time per product · products / s |
|---|---|---|
| 3 × 3 | 51 µs · 19,600 | 95 µs · 10,500 |
| 5 × 5 | 210 µs · 4,750 | 416 µs · 2,410 |
| 7 × 7 | 606 µs · 1,650 | 1,163 µs · 860 |

![Software cycles per matrix product vs N](figures/mat_sw_cycles.svg)

- **The cost is the N³ multiplications.** Going from 3 × 3 to 7 × 7 (27 → 343 MACs, 12.7×) multiplies
  the cycles by 11.9 (8 bit) and 12.2 (16 bit). A multiply-accumulate costs a nearly constant 84–110
  cycles with 8-bit elements and 166–200 with 16-bit: the libgcc loop runs once per bit of the
  multiplier, so twice the width costs about twice the time.
- Per product this is less than a single `*` in Section 4.1 (128 / 222 cycles at 8 / 16 bit): the
  unrolled calls have no per-call packing of operands, and the random-length elements give shorter
  multiply loops than the uniform operands used there.

### 8.2 Where the time goes

Net cycles for the corner pairs, 7 × 7:

| Operands | `mm_u8` | `mm_s8` | `mm_u16` | `mm_s16` | `mmn_u8` | `mmn_s8` | `mmn_u16` | `mmn_s16` |
|---|---|---|---|---|---|---|---|---|
| 0 × random | 11,726 | 33,108 | 12,659 | 68,927 | 76,452 | 259,579 | 133,635 | 282,868 |
| I × random | 11,530 | 31,015 | 12,463 | 62,214 | 80,043 | 266,796 | 135,882 | 291,604 |
| MAX × MAX | 32,992 | 38,652 | 64,109 | 73,568 | 89,115 | 95,632 | 163,350 | 169,867 |
| MIN × MIN | **46,369** | **52,029** | **88,462** | **97,921** | 105,579 | **579,948** | 188,046 | **588,327** |
| all-ones (−1) × all-ones | 36,765 | **16,014** | 67,882 | **20,746** | 98,376 | 572,745 | 172,611 | 572,892 |
| MIN × MAX | 46,369 | 38,652 | 88,462 | 73,568 | 89,115 | 218,083 | 163,350 | 292,318 |

- **The time follows the bit length of one operand**, the one `__mulsi3` counts on: it runs once per
  bit until that operand's remaining bits are zero. Multiplication commutes, so GCC chooses which
  operand that is, and the disassembly shows two different choices.
  - **Unsigned routines: A's element** (held in a register for the whole row) is the counter. A = 0 or
    the identity is the cheapest (≈ 11,600 cycles at 8 bit: the loop ends almost at once), and
    full-length A elements are the slowest whatever B holds (MIN × MIN = MIN × MAX = 46,369).
  - **Signed routines: B's magnitude** is the counter. All −1 (|B| = 1) is the cheapest (16,014
    cycles at 8 bit) and B = MIN, magnitude 2^(W−1), the slowest (52,029). 0 × random costs as much as
    a random product (33,108).
  - No multiplication is skipped: zero elements still go through the call.
- **The straightforward code pays for sign extension.** A negative element becomes a 64-bit operand
  of `__muldi3`, which then loops over up to 64 bits. All −1 or MIN costs ≈ 573,000–588,000 cycles at
  7 × 7, 3.5–6× the positive MAX × MAX and 6–11× the optimised worst case.

### 8.3 Optimised vs straightforward C

| N × N | 8 bit: unsigned / signed | 16 bit: unsigned / signed |
|---|---|---|
| 3 × 3 | 2.5× / 8.5× faster | 2.2× / 5.3× faster |
| 5 × 5 | 2.7× / 9.1× | 2.4× / 5.4× |
| 7 × 7 | 2.5× / 9.3× | 2.3× / 5.3× |

- **2.2–2.7× for unsigned elements** comes from the 32-bit products, which are cheaper than
  `__muldi3`'s 64-bit loop, from the narrow accumulators, and from constant, unrolled loops.
- **5.3–9.3× for signed elements** adds the magnitudes. In the straightforward code a negative
  element costs up to 64 iterations; in the optimised code at most W.

## 9. Comparison with the hardware matrix multipliers

Both hardware designs run on the same 50 MHz board clock as the Nios V/m. Their latency and matrix
interval were measured by the on-board bench; area is the analysis-revision LE count. The hardware
latency and interval are the same for signed and unsigned elements.

### 9.1 Latency and throughput

Cycles per matrix (speed-up over the optimised C: typical · worst case for latency, typical for the
interval):

| N × N | Element | Software, typical (worst) | Systolic array: latency | Systolic: one matrix every | Fused engine: latency | Fused: one matrix every |
|---|---|---|---|---|---|---|
| 3 × 3 | 8 bit | 2,552 (3,822) | 11 (232× · 348×) | 3 (851×) | 17 (150× · 225×) | 9 (284×) |
| 5 × 5 | 8 bit | 10,519 (16,982) | 17 (619× · 999×) | 5 (2,104×) | 35 (301× · 485×) | 25 (421×) |
| 7 × 7 | 8 bit | 30,286 (46,369) | 23 (1,317× · 2,016×) | 7 (4,327×) | 61 (497× · 760×) | 49 (618×) |
| 3 × 3 | 16 bit | 4,772 (7,106) | 11 (434× · 646×) | 3 (1,591×) | 17 (281× · 418×) | 9 (530×) |
| 5 × 5 | 16 bit | 20,779 (32,362) | 17 (1,222× · 1,904×) | 5 (4,156×) | 36 (577× · 899×) | 25 (831×) |
| 7 × 7 | 16 bit | 58,152 (88,462) | does not fit | — | 62 (938× · 1,427×) | 49 (1,187×) |

Unsigned rows; with signed elements (slower software, same hardware) the speed-ups reach 1,445×
(systolic latency), 4,787× (systolic throughput) and 1,342× (fused throughput).

![Cycles per matrix: software vs both hardware designs](figures/mat_cycles_vs_hw.svg)

- **Both designs beat the software by 2–3 orders of magnitude.**
  - Systolic array: 232–1,445× in latency and 851–4,787× in throughput.
  - Fused engine: 150–1,061× and 284–1,342×.
  - In the worst case: 348–2,262× (systolic) and 225–1,579× (fused).
- **The gap grows with N.** The software's work grows with N³ (one library multiply per MAC). The
  systolic array's latency grows with N (3N + 2) and its interval is N, so its throughput lead grows
  with N². The fused engine's latency and interval grow with N², so its lead grows with N.
- **The throughput gap is the largest of the three operations in this baseline.** It reaches 4,787×
  for matrices, against 1,829× for scalar multiplication (Section 5.1) and 2,277× for division
  (Section 7.2), because a matrix multiplier performs N or N² multiply-accumulates in parallel every
  cycle.
- **The fused engine is the only hardware for 7 × 7 with 16-bit elements**: 938× faster than the
  software per product and 1,187× in a stream.

### 9.2 Area and throughput

The software side is the same Nios V/m system as before (5,324 LEs, 38 M9K).

| N × N, unsigned | Nios V/m + optimised C | Systolic array | Fused engine |
|---|---|---|---|
| 3 × 3 × 8 | 19,600 products/s | 16.7 M/s, 1,798 LEs (**2,519×** per LE) | 5.56 M/s, 915 LEs (1,650×) |
| 5 × 5 × 8 | 4,750 | 10.0 M/s, 4,988 LEs (2,246×) | 2.00 M/s, 1,907 LEs (1,175×) |
| 7 × 7 × 8 | 1,650 | 7.14 M/s, 9,839 LEs (2,341×) | 1.02 M/s, 3,094 LEs (1,064×) |
| 3 × 3 × 16 | 10,500 | 16.7 M/s, 6,690 LEs (1,266×) | 5.56 M/s, 2,900 LEs (973×) |
| 5 × 5 × 16 | 2,410 | 10.0 M/s, 18,499 LEs (1,196×) | 2.00 M/s, 5,679 LEs (779×) |
| 7 × 7 × 16 | 860 | does not fit | 1.02 M/s, 10,222 LEs (618×) |

(Throughput per LE relative to the Nios system in brackets; including signed rows: systolic
1,196–2,943×, fused 618–1,928×.)

![Area vs throughput, matrix multipliers](figures/mat_area_throughput.svg)

- **Both designs lie 3 orders of magnitude above the Nios system's throughput per LE.**
- **The smallest engine (3 × 3 × 8 fused, 915 LEs) is 5.8× smaller than the CPU system** and still
  150× faster per product and 284× in a stream.
- **Per LE the systolic array leads the fused engine** in every configuration here (1.3–2.2×), at the
  common 50 MHz clock. At their own Fmax the fused engine's faster clock puts it ahead at
  3 × 3 × 16 (see its report). The fused engine wins where the systolic array does not fit, or where
  only a small part of the device is available.

## 10. Conclusions

**Multiplication**

1. **On a CPU without a multiplier, `*` is a library loop.** With `-march=rv32i` GCC calls libgcc's
   shift-and-add routines. A 32-bit product costs ≈ 910 cycles (18 µs at 50 MHz), a 64-bit full
   product ≈ 3,660 cycles and a 128-bit one ≈ 14,200 cycles.
2. **Use the compiler `*` rather than a hand-written loop.** It is 7–73 % faster unsigned and also
   faster signed except at 8 bit; writing the hardware algorithm in C does not help, because each of
   its W iterations costs a dozen instructions.
3. **Software time depends on the data**, by 5–14× (fewer set multiplier bits finish earlier),
   and signed 8–32-bit operands cost 1.3–1.7× more on average. Hardware latency is fixed.
4. **Any hardware multiplier beats the software by more than an order of magnitude**: 13–110× for
   the 1-bit-per-cycle sequential design, up to 1,829× for the Dadda tree. The gap grows with width.
5. **Per unit of area the hardware wins by 3 orders of magnitude** (≈ 340–2,600× throughput per
   LE), because a 5,324-LE CPU system plus 32 KB RAM delivers 0.0035–0.39 M products/s while a
   40–12,000-LE multiplier delivers 0.4–25 M products/s.
6. The CPU's value is generality, not multiplication: when multiplications are frequent, even the
   cheapest sequential multiplier (115 LEs at 32 bit, 2 % of the CPU system) is the better choice.

**Division**

7. **On a CPU without a divider, `/` and `%` are library loops whose time follows the quotient's
   length.**
   - Typical cost on random-length operands: 197–328 cycles at 8–32 bit, 2,277 at 64 bit and 5,954
     at 128 bit.
   - Worst case: 474 cycles at 8 bit, 1,546 at 32 bit, 6,831 at 64 bit and 21,628 at 128 bit.
8. **`q = a / b; r = a % b` divides twice.** The two operators are separate library calls. A routine
   that returns both from one pass (like the hardware, or the hand-written loop) avoids it.
9. **The compiler is faster on typical operands (1.4–3.4× from 16 bit up); the hand-written loop is
   faster in the worst case (1.0–2.6×)** and nearly constant-time. Which to use depends on the data
   and on whether the worst case must be bounded.
10. **Every hardware divider beats the software.** On typical operands the margin is 5.5–114×; in
    the worst case 21–342×. The smallest, the sequential restoring divider (73–1,018 LEs, 5–73×
    smaller than the CPU system), is 10–46× faster typical and 47–168× worst case.
11. **Per unit of area the simple hardware dividers win by 2–4 orders of magnitude** (141–6,092×
    throughput per LE). The pipelined array delivers 50 M divisions/s, against 0.022–0.25 M for the
    CPU. The multiplicative dividers gain only 14–91×.
12. **Division is the harder operation for software.** Its worst case costs 1.4–3.0× the slowest
    product of the same width, so the case for a hardware divider is at least as strong as for a
    hardware multiplier.

**Matrix multiplication**

13. **In software a matrix product is N³ library multiplications.** The optimised C costs 84–200
    cycles per MAC: 2,552–65,776 cycles per product for 3 × 3 to 7 × 7 (0.05–1.3 ms at 50 MHz).
14. **How the C is written matters up to 9×.** Constant sizes and unrolling, 32-bit products instead
    of `__muldi3`, narrow accumulators, and signed elements multiplied as magnitudes make the
    optimised code 2.2–2.7× faster (unsigned) and 5.3–9.3× faster (signed) than the straightforward
    triple loop.
15. **Both hardware matrix multipliers are 2–3 orders of magnitude faster.** The systolic array is
    232–1,445× faster in latency and 851–4,787× in throughput; the fused engine 150–1,061× and
    284–1,342×.
16. **The gap grows with N** (software N³, hardware N or N² cycles). With up to 4,787× in throughput,
    matrix multiplication is the operation that gains most from hardware in this project.
17. **Per area both designs win by about 3 orders of magnitude** (618–2,943× throughput per LE). The
    smallest engine, at 1/6 of the CPU system's area, is still 150× faster.

## 11. Limitations

- **Only Nios V/m was measured.** Nios V/g has a 1-cycle DSP multiplier (`mul`, per the Nios V
  reference manual); it would change the 32-bit software figure dramatically but is not a
  "no multiplier" baseline. It was excluded by decision (Section 2.1).
- **The 64/128-bit compiler `*` is word-wise C**, since C has no wider integer type on RV32; another
  programmer could write it differently (e.g. Karatsuba), but at these sizes schoolbook is standard.
- **Random operands are uniform**, so the libgcc means sit near their maximum; data with small
  values would run faster (Section 4.2).
- **Software cycles include the call**: operands are loaded from and the product is stored to
  memory, the routine is called and returns (the empty-call overhead, 18 cycles, is subtracted).
  The hardware latency is measured from operand acceptance to result valid on the bench. Both are
  "operands in, product out"; neither includes data transfer to a host.
- **Area is not like for like**: the CPU system includes a debug module, a timer, a JTAG UART and
  RAM that the multipliers do not need, but a CPU cannot multiply without them. The CPU core alone
  (2,968 LEs) is still 26× the 32-bit sequential v2.
- **Hardware areas are from the analysis revisions** (DUT with input/output registers, no bench), the
  software area from the board build of the Nios system.
- The 128-bit radix-256 multiplier misses 50 MHz timing (48.5 MHz); its row is a projection.
- **Division timing depends on the operand distribution.** The typical figures use operands with
  random bit lengths (the hardware bench's distribution). Uniform random operands would give short
  quotients and faster software; full-length quotients approach the worst-case column. Both typical
  and worst case are reported.
- **The C division code computes q and r with two operators**, as written by a programmer who needs
  both. Code that needs only the quotient pays about half the typical cost; the hardware dividers
  always deliver both.
- **The 128-bit compiler division is Knuth's algorithm D written for this baseline**, since C has no
  128-bit type on RV32. Another implementation (e.g. word-wise restoring) would give other numbers.
- **The division program uses a different BSP** (lightweight drivers, to fit the RAM). The measured
  routines do not call the HAL, and the calibration is unchanged (18 cycles).
- **Hardware divider latencies at widths not run on the board come from the cycle formulas (ᶠ).** The
  128-bit radix-4 divider misses 50 MHz timing (49.1 MHz). The combinational and pipelined dividers
  were not compiled at 128 / 128, and the Newton–Raphson tree divider does not fit at 128 bit.
- Nios V/g's hardware divide (32 cycles per the Nios V reference) was not measured, for the same
  reason as its multiplier (Section 2.1).
- **One optimised matrix implementation was measured.** Further software techniques were not
  tried, for example Winograd's inner-product algorithm (about N³/2 multiplications), packing two
  8-bit products into one 32-bit multiply, or steering the shorter operand into `__mulsi3`'s loop
  counter (Section 8.2; C cannot force GCC's operand order). They could narrow the gap somewhat, not
  by orders of magnitude.
- **Matrix timing depends on the elements** (the bit length of B's elements, Section 8.2). The
  typical figures use the hardware bench's random-length distribution, and the worst case is given
  alongside. The hardware's latency and interval do not depend on the data.
- **The 7 × 7 × 16-bit comparison has one hardware design only**: the systolic array does not fit the
  device at that size.

## 12. Data sources and reproduction

| Result | File |
|---|---|
| Per-routine cycle summary | `../results/sw_baseline.csv` |
| Every measured product (operands, product, expected, cycles) | `../results/sw_raw.csv` |
| Raw JTAG UART output of the run | `../results/sw_run.log` |
| Software vs hardware table | `../results/sw_vs_hw.csv` (`scripts/compare.py`) |
| Nios V/m system area | `output_files/niosv_baseline.fit.rpt` (build artefact, by entity) |
| Hardware latency and area | `../../multiplier/*/results/{board_results,quartus_sweep}.csv` |
| Division: per-routine cycle summary | `../results/sw_div_baseline.csv` |
| Division: every measured division (operands, {r, q}, expected, cycles) | `../results/sw_div_raw.csv` |
| Division: raw JTAG UART output | `../results/sw_div_run.log` |
| Division: software vs hardware table | `../results/sw_div_vs_hw.csv` (`scripts/compare_div.py`) |
| Hardware divider latency and area | `../../divider/*/results/{board_results,quartus_sweep}.csv` |
| Matrices: per-routine cycle summary | `../results/sw_mat_baseline.csv` |
| Matrices: every measured product (metadata, check, cycles) | `../results/sw_mat_raw.csv` |
| Matrices: raw JTAG UART output (with the matrices) | `../results/sw_mat_run.log` |
| Matrices: software vs hardware table | `../results/sw_mat_vs_hw.csv` (`scripts/compare_mat.py`) |
| Hardware matrix multiplier latency and area | `../../matrix_multiplier/*/results/{board_results,quartus_sweep}.csv` |

```bash
python nios-v_software_baseline/scripts/build_hw.py         # Platform Designer system + .sof
python nios-v_software_baseline/scripts/build_sw.py         # BSP + app, no-mul/div check
python nios-v_software_baseline/scripts/run_sw.py           # program, download, check, cycles
python nios-v_software_baseline/scripts/compare.py          # software vs hardware
python nios-v_software_baseline/scripts/build_sw.py --bench div   # division program (own BSP)
python nios-v_software_baseline/scripts/run_sw.py --bench div     # program, download, check, cycles
python nios-v_software_baseline/scripts/compare_div.py            # software vs hardware dividers
python nios-v_software_baseline/scripts/build_sw.py --bench mat   # matrix program (own BSP)
python nios-v_software_baseline/scripts/run_sw.py --bench mat     # program, download, check, cycles
python nios-v_software_baseline/scripts/compare_mat.py            # software vs hardware matrix multipliers
python nios-v_software_baseline/report/make_figures.py      # regenerate the figures
```
