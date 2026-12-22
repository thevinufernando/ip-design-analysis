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

- Per-design evaluation reports: `<design>/report/REPORT.md`
- Cross-design analysis and software comparison: [`analysis/ANALYSIS_REPORT.md`](analysis/ANALYSIS_REPORT.md)
- Build and run commands: [top-level README](../README.md)
