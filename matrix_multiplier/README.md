# Matrix Multipliers

Configurable N × N integer matrix multipliers (N = 3, 5, 7) for 8- and 16-bit elements, written in
synthesizable SystemVerilog for the Terasic DE0-Nano (Cyclone IV E). The block explores two
high-performance architectures, a fully parallel systolic array and a compact pipelined
dot-product engine, and evaluates each one in simulation, in Quartus and on the FPGA, against
software matrix multiplication on a Nios V soft CPU.

## Architectures

| Family | Folder | Idea |
|---|---|---|
| 2D systolic array | [`2d_systolic_array`](2d_systolic_array) | N × N processing elements, each owning one element of C; A flows right and B flows down so every operand is reused N times; one matrix every N cycles |
| Pipelined fused dot-product engine | [`pipelined_fused_dot-product_engine`](pipelined_fused_dot-product_engine) | One dot-product unit computes C element by element: the partial products of all N multiplications are reduced by one pipelined compressor tree with a single final adder; one element per cycle |
| Software baseline | [`../nios-v_software_baseline`](../nios-v_software_baseline) | Optimised C matrix multiplication on a Nios V/m CPU without a multiply instruction |

## Designs

Every design was simulated, compiled across its configurations in Quartus and tested on the DE0-Nano; the Verified column lists the evidence.

| Design | Location | Description | Verified |
|---|---|---|---|
| 2D systolic array matrix multiplier (N × N) | `2d_systolic_array` | Output-stationary systolic array of N × N processing elements, each with a reused Dadda tree multiplier and an accumulator; A flows right and B flows down with a skew so that A[i][k] and B[k][j] meet in PE(i, j); one matrix every N cycles, latency 3N + 2; N = 3, 5, 7, 8- or 16-bit elements (16-bit: N ≤ 5), signed or unsigned | Simulation, Quartus sweep, board (N = 3, 5, 7 at 8 bit; 3, 5 at 16 bit) |
| Pipelined fused dot-product engine (N × N) | `pipelined_fused_dot-product_engine` | One dot-product unit computes C element by element: the partial products of all N multiplications of a dot product are reduced by ONE pipelined Dadda tree (adapted from the tree multiplier) with a single final adder; double-buffered operands, rotating rows/columns instead of multiplexers; one element per cycle, one matrix every N² cycles; N = 3, 5, 7, 8- or 16-bit elements (7 × 7 × 16 fits), signed or unsigned | Simulation, Quartus sweep, board (N = 3, 5, 7 at 8 and 16 bit) |
| Software baseline — Nios V/m (RV32I, no multiply instruction) | `../nios-v_software_baseline` | C on a Nios V/m soft CPU, N = 3, 5, 7, 8- and 16-bit elements, signed & unsigned: optimised C with the compiler's `*` (one function per size, unrolled dot products, 32-bit products, signed elements multiplied as magnitudes) and a straightforward triple loop; cycles per matrix product measured on the board and compared with the hardware designs | Board: 384 matrix products checked |

## Common features

- **Parameters:** matrix size `N`, element width `W` and signed or unsigned elements (`SIGNED`), all
  set at compile time.
- **Interface:** one valid/ready handshake for both designs. A matrix pair goes in as N transfers
  (column k of A and row k of B), and C comes out as N transfers of one row each. Results are exact
  (2W + ⌈log₂N⌉ bits per element).
- **No vendor multipliers:** the RTL never uses the `*` operator, so no DSP blocks are inferred. The
  multipliers are built from the Dadda-tree technique of the multiplier block (reused in the systolic
  array, adapted into one fused tree in the engine).
- **Backpressure:** a single advance signal freezes the whole design while a result is not taken, so
  no result is ever lost.

## Evaluation flow

Each design project contains the same stages:

1. **Simulation** (Questa): self-checking testbenches over all sizes, widths and sign modes,
   including exact latency, throughput, backpressure and reset.
2. **Cost and timing** (Quartus): logic elements, registers and Fmax of the design between registers,
   for every configuration.
3. **On-board test** (DE0-Nano over USB-Blaster/JTAG): every row of C checked against a reference
   model; latency and matrix interval counted in clock cycles.

## Documentation

Evaluation reports:

- [2D systolic array](2d_systolic_array/report/REPORT.md)
- [Pipelined fused dot-product engine](pipelined_fused_dot-product_engine/report/REPORT.md)
- [Software baseline on Nios V/m (matrix sections)](../nios-v_software_baseline/report/REPORT.md)

Cross-design analysis and software comparison:

- [Analysis report](analysis/ANALYSIS_REPORT.md)

Build and run commands: [top-level README](../README.md)
