# Integer Multipliers

Configurable integer multipliers for 8- to 128-bit operands, written in synthesizable SystemVerilog
for the Terasic DE0-Nano (Cyclone IV E). The block explores the classic multiplier architectures,
from the smallest sequential design to log-depth trees, and evaluates each one in simulation, in
Quartus and on the FPGA, against a software multiply on a Nios V soft CPU.

## Architectures

| Family | Folder | Idea |
|---|---|---|
| Combinational shift-and-add | [`shift_and_add_core`](shift_and_add_core) | One adder per multiplier bit, chained; same-width and mixed-width versions |
| Sequential shift-and-add | [`sequential_multiplier`](sequential_multiplier) | One adder reused over several clock cycles: textbook (v1), single-adder (v2) and radix-2^k (k bits per cycle) |
| Array | [`array_multiplier`](array_multiplier) | Rows of carry-save full adders and one final carry-propagate adder |
| Tree (Wallace, Dadda) | [`tree_multiplier`](tree_multiplier) | Partial products compressed column by column in a logarithmic number of stages |
| Software baseline | [`../nios-v_software_baseline`](../nios-v_software_baseline) | C multiplication on a Nios V/m CPU without a multiply instruction |

## Designs

Every design was simulated, compiled across its configurations in Quartus and tested on the DE0-Nano; the Verified column lists the evidence.

| Design | Location | Description | Verified |
|---|---|---|---|
| Shift-and-add, combinational (W×W) | `shift_and_add_core` (`rtl/same_width`) | Fully unrolled shift-and-add multiplier; LSHIFT (2W-bit adders) and RSHIFT/array (W+1-bit adders) architectures; two's-complement signed mode | Simulation, Quartus sweep 8–128 bit, board 8–64 bit, measured delay |
| Shift-and-add, combinational, mixed width (WA×WB) | `shift_and_add_core` (`rtl/mixed_width`, revision `shift_and_add_mixed`) | Different operand widths, per-operand signedness (U×U, S×S, S×U, U×S), optional operand swap so the narrower operand drives the adder chain | Simulation, Quartus sweep, board, measured delay |
| Sequential shift-and-add v1 — textbook | `sequential_multiplier` (`rtl/v1_textbook`) | One multiplier bit per cycle; shifting multiplicand register and a (WA+WB)-bit adder; mixed widths, per-operand signedness, operand swap | Simulation, Quartus sweep 8–128 bit, board |
| Sequential shift-and-add v2 — single adder | `sequential_multiplier` (`rtl/v2_single_adder`) | One multiplier bit per cycle; fixed multiplicand, one (W+1)-bit adder, multiplier stored in the low half of the product register | Simulation, Quartus sweep 8–128 bit, board |
| Sequential shift-and-add v3 — radix 2^k | `sequential_multiplier` (`rtl/v3_radix`) | k ∈ {1, 2, 4, 8} multiplier bits per cycle with k chained adders; spans v2 (k = 1) to the combinational array (k = W) | Simulation, Quartus sweep 8–128 bit, board |
| Array multiplier (carry-save) | `array_multiplier` | Parallel array of full-adder rows (carry-save, one row per multiplier bit) with a final carry-propagate adder (FPGA carry chain or LUT ripple); Baugh-Wooley signed handling; mixed widths, per-operand signedness, operand swap | Simulation, Quartus sweep 8–128 bit, board, measured delay |
| Tree multipliers — Wallace and Dadda | `tree_multiplier` | Same partial products as the array, reduced column by column in log-depth stages of full/half adders (Wallace: greedy, Dadda: minimal adders to the 2-3-4-6-9-13… targets), then one carry-chain adder; schedule computed at elaboration; Baugh-Wooley signed handling; mixed widths | Simulation, Quartus sweep 8–128 bit, board, measured delay |
| Software baseline — Nios V/m (RV32I, no multiply instruction) | `../nios-v_software_baseline` | C on a Nios V/m soft CPU (32 KB on-chip RAM, JTAG UART, fabric cycle counter), 8–128 bit, signed & unsigned: the compiler's `*` (libgcc; word-wise for 64/128 bit) and a hand-written multi-word shift-and-add; cycles per product measured on the board and compared with the hardware designs | Board: 960 products checked |

## Common features

- **Parameters:** operand widths (`WIDTH`, or `WA` × `WB` for mixed widths) and signed or unsigned
  operation, per operand where supported.
- **Interface:** one valid/ready handshake for every design: `in_valid/in_ready`, `a`, `b` →
  `out_valid/out_ready`, `p` (full-width product).
- **No vendor multipliers:** the RTL never uses the `*` operator, so no DSP blocks or library IP are
  inferred; every product is built from adders and logic.
- **Signed arithmetic** in two's complement (subtracted last partial product, or modified
  Baugh-Wooley in the array and trees).

## Evaluation flow

Each design project contains the same stages:

1. **Simulation** (Questa): self-checking testbenches over all widths and sign combinations.
2. **Cost and timing** (Quartus): logic elements, registers and Fmax of the design between
   registers, for every configuration.
3. **On-board test** (DE0-Nano over USB-Blaster/JTAG): every product checked against a reference
   model; latency and throughput counted in clock cycles.
4. **Delay measurement** (combinational designs): real propagation delay found by sweeping the
   capture clock phase of a PLL.

## Documentation

Evaluation reports:

- [Combinational shift-and-add (same and mixed width)](shift_and_add_core/report/REPORT.md)
- [Sequential shift-and-add (v1, v2, radix 2^k)](sequential_multiplier/report/REPORT.md)
- [Array multiplier](array_multiplier/report/REPORT.md)
- [Tree multipliers (Wallace, Dadda)](tree_multiplier/report/REPORT.md)
- [Software baseline on Nios V/m](../nios-v_software_baseline/report/REPORT.md)

Cross-design analysis and software comparison:

- [Analysis report](analysis/ANALYSIS_REPORT.md)

Build and run commands: [top-level README](../README.md)
