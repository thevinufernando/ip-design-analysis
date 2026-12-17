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

- Per-design evaluation reports: `<design>/report/REPORT.md`
- Cross-design analysis and software comparison: [`analysis/ANALYSIS_REPORT.md`](analysis/ANALYSIS_REPORT.md)
- Build and run commands: [top-level README](../README.md)
