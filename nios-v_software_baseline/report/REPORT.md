# Software Baseline on Nios V/m — Evaluation Report

**Project:** `nios-v_software_baseline` · **Device:** Cyclone IV E EP4CE22F17C6N (DE0-Nano) ·
**Tools:** Quartus Prime Lite 25.1std, Platform Designer, RiscFree 25.1std toolchain
(riscv32-unknown-elf-gcc 13.2.0) · **Data:** `../results/` ·
**Compared with:** [shift-and-add](../../multiplier/shift_and_add_core/report/REPORT.md) ·
[sequential](../../multiplier/sequential_multiplier/report/REPORT.md) ·
[array](../../multiplier/array_multiplier/report/REPORT.md) ·
[tree](../../multiplier/tree_multiplier/report/REPORT.md)

## 1. Summary

The software baseline answers the question: *what does a multiplication cost when the CPU has no
multiplier?* A Nios V/m soft processor (RISC-V RV32I, no M extension) was built on the same FPGA and
clock as the hardware multipliers. It runs C code compiled with `-march=rv32i`, so every product is
made from basic instructions only (add, shift, branch). The main reference is **the compiler's `*`
operator**: what a programmer writes, which GCC turns into calls to libgcc's software multiply
routines. A hand-written shift-and-add routine (the software twin of the hardware designs) is the
second reference. Both were run on the board with 48 vectors per routine: 960 products, **0 errors**.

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
modifiable), and the baseline is meant to show a CPU without a multiplier.

### 2.2 Software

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
- **Hardware side:** latency and initiation interval (II) measured on the board by the bench at
  50 MHz (`board_results.csv` of each design). For sequential designs at widths that were not run on
  the board, L = II = ⌈W/k⌉ + 1, the value every board run matched. Area is the analysis-revision
  LE count (DUT between input/output registers, `quartus_sweep.csv`).

## 4. Software results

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

## 6. Conclusions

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

## 7. Limitations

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

## 8. Data sources and reproduction

| Result | File |
|---|---|
| Per-routine cycle summary | `../results/sw_baseline.csv` |
| Every measured product (operands, product, expected, cycles) | `../results/sw_raw.csv` |
| Raw JTAG UART output of the run | `../results/sw_run.log` |
| Software vs hardware table | `../results/sw_vs_hw.csv` (`scripts/compare.py`) |
| Nios V/m system area | `output_files/niosv_baseline.fit.rpt` (build artefact, by entity) |
| Hardware latency and area | `../../multiplier/*/results/{board_results,quartus_sweep}.csv` |

```bash
python nios-v_software_baseline/scripts/build_hw.py         # Platform Designer system + .sof
python nios-v_software_baseline/scripts/build_sw.py         # BSP + app, no-mul/div check
python nios-v_software_baseline/scripts/run_sw.py           # program, download, check, cycles
python nios-v_software_baseline/scripts/compare.py          # software vs hardware
python nios-v_software_baseline/report/make_figures.py      # regenerate the figures
```
