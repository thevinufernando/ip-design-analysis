# Integer Dividers

Configurable integer dividers for 8- to 128-bit operands, written in synthesizable SystemVerilog
for the Terasic DE0-Nano (Cyclone IV E). The block explores the classic divider architectures, from
the smallest sequential design to pipelined arrays and multiplicative (reciprocal) dividers, and
evaluates each one in simulation, in Quartus and on the FPGA, against software division on a
Nios V soft CPU.

## Architectures

| Family | Folder | Idea |
|---|---|---|
| Combinational shift-and-subtract | [`shift_and_substract_core`](shift_and_substract_core) | One restoring stage per dividend bit, chained: trial subtraction, the borrow selects the next partial remainder; optionally trimmed first stages |
| Sequential | [`sequential_divider`](sequential_divider) | One stage reused over several clock cycles: restoring, non-restoring, and radix-2^k (k bits per cycle) |
| Pipelined array | [`array_divider`](array_divider) | The restoring array cut into pipeline stages every 1, 2, 4 or 8 rows: a new division every clock cycle |
| Multiplicative | [`multiplicative_divider`](multiplicative_divider) | Reciprocal approximation: table estimate, Newton–Raphson or Goldschmidt iterations, exact remainder correction; reuses the multipliers of `../multiplier` |
| Software baseline | [`../nios-v_software_baseline`](../nios-v_software_baseline) | C division on a Nios V/m CPU without a divide instruction |

## Designs

Every design was simulated, compiled across its configurations in Quartus and tested on the DE0-Nano; the Verified column lists the evidence.

| Design | Location | Description | Verified |
|---|---|---|---|
| Shift-and-subtract divider, combinational (WN / WD) | `shift_and_substract_core` | Restoring array divider: one trial subtraction per dividend bit, the borrow selects the next partial remainder; first stages trimmed to the dividend bits available; mixed widths; signed by sign-magnitude; RISC-V/C rules (truncating quotient, divide-by-zero and overflow results) | Simulation, Quartus sweep 8–128 bit, board 8–128 bit, measured delay |
| Sequential dividers — restoring, non-restoring, radix 2^k | `sequential_divider` | One divider stage reused over clock cycles: restoring (subtract, keep or restore; WN + 1 cycles), non-restoring (add or subtract by the remainder's sign, one correction cycle; WN + 2 cycles) and radix 2^k (k chained non-restoring steps per cycle; WN/k + 2 cycles); mixed widths, signed by sign-magnitude, RISC-V/C rules | Simulation, Quartus sweep 8–128 bit, board 8–128 bit |
| Pipelined array divider (restoring) | `array_divider` | The restoring array (trimmed first rows) cut into pipeline stages every 1, 2, 4 or 8 rows: one division per clock cycle, latency WN/k + 2 cycles; divisor bit length carried down the pipeline for the trimmed rows; mixed widths, signed by sign-magnitude, RISC-V/C rules | Simulation, Quartus sweep 8–128 bit, board 8–128 bit |
| Multiplicative dividers — Newton–Raphson, Goldschmidt | `multiplicative_divider` | Division by reciprocal approximation: normalize the divisor, table estimate of 1/d, iterations that double the correct bits (Newton–Raphson: one shared multiplier; Goldschmidt: two multipliers in parallel), then an exact remainder correction; reuses the Dadda tree or the sequential radix-16 multiplier; mixed widths, signed, RISC-V/C rules | Simulation, Quartus sweep 8–128 bit, board 8–128 bit |
| Software baseline — Nios V/m (RV32I, no divide instruction) | `../nios-v_software_baseline` | C on a Nios V/m soft CPU, 8–128 bit, signed & unsigned, RISC-V/C rules: the compiler's `/` and `%` (libgcc; Knuth's algorithm D for 128 bit) and a hand-written restoring shift-and-subtract; cycles per division measured on the board and compared with the hardware designs | Board: 1,280 divisions checked |

## Common features

- **Parameters:** dividend width `WN` and divisor width `WD` (mixed widths, 8–128 bit each) and one
  `SIGNED` parameter for both operands.
- **Interface:** one valid/ready handshake for every design: `in_valid/in_ready`, dividend `a`,
  divisor `b` → `out_valid/out_ready`, `{r, q}` (quotient WN bits, remainder WD bits).
- **RISC-V / C division rules:** quotient truncated toward zero, remainder with the dividend's sign;
  divide by zero gives an all-ones quotient and the dividend as remainder; MIN / −1 gives MIN.
- **No vendor arithmetic:** the RTL never uses the `/`, `%` or `*` operators, so no DSP blocks or
  library IP are inferred; every quotient is built from adders and logic.
- **Signed arithmetic** by sign-magnitude around an unsigned core.

## Evaluation flow

Each design project contains the same stages:

1. **Simulation** (Questa): self-checking testbenches over all widths and sign combinations.
2. **Cost and timing** (Quartus): logic elements, registers, memory bits and Fmax of the design
   between registers, for every configuration.
3. **On-board test** (DE0-Nano over USB-Blaster/JTAG): every quotient and remainder checked against
   a reference model; latency and throughput counted in clock cycles.
4. **Delay measurement** (combinational design): real propagation delay found by sweeping the
   capture clock phase of a PLL.

## Documentation

Evaluation reports:

- [Combinational shift-and-subtract divider](shift_and_substract_core/report/REPORT.md)
- [Sequential dividers (restoring, non-restoring, radix 2^k)](sequential_divider/report/REPORT.md)
- [Pipelined array divider](array_divider/report/REPORT.md)
- [Multiplicative dividers (Newton–Raphson, Goldschmidt)](multiplicative_divider/report/REPORT.md)
- [Software baseline on Nios V/m (division sections)](../nios-v_software_baseline/report/REPORT.md)

Cross-design analysis and software comparison:

- [Analysis report](analysis/ANALYSIS_REPORT.md)

Build and run commands: [top-level README](../README.md)
