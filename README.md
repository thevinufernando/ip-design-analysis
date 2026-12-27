# Digital Arithmetic IP Design Analysis

Design, verification and evaluation of arithmetic IP blocks on an FPGA. Each operation is
implemented with several architectures, and every design is compared on **performance**
(latency, throughput, maximum clock frequency) and **cost** (logic elements, registers,
memory), measured in simulation, in static timing analysis **and on real hardware**.
A software implementation using only basic instructions on a soft CPU serves as the baseline.

| IP block | Configurations |
|---|---|
| [Integer multiplier](multiplier/README.md) | 8 / 16 / 32 / 64 / 128-bit, signed & unsigned |
| [Integer divider](divider/README.md) | 8 / 16 / 32 / 64 / 128-bit dividend and divisor (mixed widths), signed & unsigned |
| [Matrix multiplier](matrix_multiplier/README.md) | 3×3, 5×5, 7×7, 8- and 16-bit elements, signed & unsigned |

**Target:** Terasic DE0-Nano — Intel/Altera Cyclone IV E `EP4CE22F17C6N` (22,320 LEs, 50 MHz)
**HDL:** SystemVerilog

## What has been built

- **Integer multipliers** ([details](multiplier/README.md)): combinational shift-and-add (same
  and mixed operand widths), sequential shift-and-add (textbook, single-adder and radix 2^k),
  a carry-save array multiplier, and Wallace and Dadda tree multipliers.
- **Integer dividers** ([details](divider/README.md)): a combinational shift-and-subtract divider,
  sequential dividers (restoring, non-restoring and radix 2^k), a pipelined restoring array divider,
  and multiplicative Newton–Raphson and Goldschmidt dividers that reuse the multiplier designs.
- **Matrix multipliers** ([details](matrix_multiplier/README.md)): a 2D output-stationary
  systolic array and a pipelined fused dot-product engine.
- **Software baseline:** a Nios V/m soft CPU (RISC-V RV32I, no multiply or divide instructions)
  running C code for all three operations, measured on the same board and clock.

Every design is parameterised, signed and unsigned, and was verified in self-checking Questa
simulations, compiled across its configurations in Quartus, and tested on the DE0-Nano with every
result checked against a reference model. No design uses the FPGA's hardware multipliers
(DSP blocks): all arithmetic is built from logic.

## Reports

**Evaluation reports — multipliers**

- [Combinational shift-and-add](multiplier/shift_and_add_core/report/REPORT.md)
- [Sequential shift-and-add](multiplier/sequential_multiplier/report/REPORT.md)
- [Array multiplier](multiplier/array_multiplier/report/REPORT.md)
- [Tree multipliers (Wallace, Dadda)](multiplier/tree_multiplier/report/REPORT.md)

**Evaluation reports — dividers**

- [Shift-and-subtract divider](divider/shift_and_substract_core/report/REPORT.md)
- [Sequential dividers](divider/sequential_divider/report/REPORT.md)
- [Pipelined array divider](divider/array_divider/report/REPORT.md)
- [Multiplicative dividers (Newton–Raphson, Goldschmidt)](divider/multiplicative_divider/report/REPORT.md)

**Evaluation reports — matrix multipliers**

- [2D systolic array](matrix_multiplier/2d_systolic_array/report/REPORT.md)
- [Pipelined fused dot-product engine](matrix_multiplier/pipelined_fused_dot-product_engine/report/REPORT.md)

**Software baseline**

- [Software baseline on Nios V/m](nios-v_software_baseline/report/REPORT.md) (multiplication, division and matrix multiplication)

**Cross-design comparisons** (all designs of a block and the software baseline)

- [Multiplier analysis](multiplier/analysis/ANALYSIS_REPORT.md)
- [Divider analysis](divider/analysis/ANALYSIS_REPORT.md)
- [Matrix multiplier analysis](matrix_multiplier/analysis/ANALYSIS_REPORT.md)

Results of each design are kept in its `results/` folder (simulation summary, resource/timing
sweeps, board measurements, measured propagation delays).

**Hardware delay measurement.** Combinational designs can also be built with a delay probe: a PLL
generates a launch clock and a capture clock whose phase is shifted at runtime in 156 ps steps.
Sweeping the capture time finds the smallest window in which every result is already correct —
the real propagation delay of the design on the chip, compared with the Timing Analyzer's
prediction for the same placement.

## Repository structure

```
ip_design_analysis/
├── common/                      Shared infrastructure for all IP blocks
│   ├── rtl/bench/               On-FPGA test bench: register file, vector RAMs, latency/throughput
│   │                            counters, Virtual-JTAG bridge, combinational-core wrapper
│   ├── rtl/board/               Board helpers (reset synchroniser, dynamic-phase PLL)
│   ├── constraints/             DE0-Nano pin assignments, common timing constraints
│   ├── host/                    PC side: JTAG server (quartus_stp), Python link and test runner
│   ├── scripts/                 Simulation runner, Quartus sweep, board build and programming
│   └── sim/                     Testbenches of the shared bench
├── multiplier/
│   ├── README.md                Overview of the multiplier architectures
│   ├── analysis/                Cross-design analysis (report, merged summary.csv, figures)
│   ├── shift_and_add_core/      Quartus project (combinational shift-and-add multipliers)
│   ├── sequential_multiplier/   Quartus project (sequential multipliers: v1, v2, radix 2^k)
│   ├── array_multiplier/        Quartus project (carry-save array multiplier)
│   └── tree_multiplier/         Quartus project (Wallace / Dadda tree multipliers)
├── nios-v_software_baseline/   Nios V/m system (Platform Designer script), C benchmark, scripts, results
├── divider/
│   ├── README.md                  Overview of the divider architectures
│   ├── analysis/                  Cross-design analysis (report, merged summary.csv, figures)
│   ├── array_divider/             Quartus project (pipelined restoring array divider)
│   ├── multiplicative_divider/    Quartus project (Newton–Raphson and Goldschmidt dividers)
│   ├── shift_and_substract_core/  Quartus project (combinational shift-and-subtract divider)
│   └── sequential_divider/        Quartus project (sequential restoring / non-restoring / radix 2^k dividers)
├── matrix_multiplier/
│   ├── README.md                  Overview of the matrix-multiplier architectures
│   ├── analysis/                  Cross-design analysis (report, merged summary.csv, figures)
│   ├── 2d_systolic_array/         Quartus project (2D output-stationary systolic array)
│   └── pipelined_fused_dot-product_engine/  Quartus project (pipelined fused dot-product engine)
└── docs/                        Diagrams and reference material
```

Each Quartus project follows the same layout:

```
<project>/
├── rtl/            Design RTL, one sub-folder per design (e.g. same_width/, mixed_width/)
├── board/          Board top level (DUT + on-FPGA bench)
├── constraints/    Timing constraints (SDC)
├── sim/            sim.json (regression definition) and tb/ testbenches
├── scripts/        setup_project.tcl, sweep*.json, board.json
├── results/        Committed results: CSV summaries, JSON board reports, timing/fit summaries
└── report/         Evaluation report (REPORT.md) and its figures
```

Revisions inside a project: **analysis** revisions place the design between registers with
virtual pins to measure its own cost and Fmax; the **board** revision adds the test bench and
connects to the PC over the on-board USB-Blaster (JTAG).

## Requirements

- Quartus Prime Lite 25.1std (Cyclone IV E device support)
- Questa – Altera FPGA Starter Edition (with a valid license, `LM_LICENSE_FILE`)
- Python 3.10+ (standard library; `matplotlib` for analysis plots — `pip install -r requirements.txt`)
- Terasic DE0-Nano board with USB-Blaster driver installed (for on-board tests)
- Ashling RiscFree IDE for Altera FPGAs (installed with Quartus; provides the RISC-V GCC,
  CMake/make and the GDB server used by the Nios V software baseline)

The scripts look for Quartus in `D:\Quartus_Prime_Lite\quartus`; set `QUARTUS_ROOTDIR` to
use another location. Questa (`vlog`, `vsim`) must be on `PATH`.

## Building and running

All commands run from the repository root. `quartus_sh` is in `<Quartus>/quartus/bin64`
(add it to `PATH` or call it with its full path); the Python scripts locate Quartus themselves.

**1. Create / refresh the Quartus project assignments**
```bash
quartus_sh -t multiplier/shift_and_add_core/scripts/setup_project.tcl
```

**2. Simulate** (all parameter combinations in `sim/sim.json`, self-checking)
```bash
python common/scripts/run_questa.py multiplier/shift_and_add_core/sim
python common/scripts/run_questa.py common/sim                       # test bench
```

**3. Cost and timing sweep** (compiles each configuration, writes `results/quartus_sweep*.csv`)
```bash
python common/scripts/quartus_sweep.py multiplier/shift_and_add_core --set WIDTH=8,16,32
python common/scripts/quartus_sweep.py multiplier/shift_and_add_core --config scripts/sweep_mixed.json
```

**4. Build and test on the board** (DE0-Nano connected via USB)
```bash
python common/scripts/build_board.py multiplier/shift_and_add_core            # one .sof per config
python common/host/bench.py multiplier/shift_and_add_core                     # program + test + measure
```
The on-board test programs each configuration, checks every result against a Python
reference model, and reports latency, initiation interval and throughput
(`results/board_results.csv`).

**5. Measure real propagation delays on the board** (configurations with `PROBE=1` in `board.json`)
```bash
python common/scripts/build_board.py multiplier/shift_and_add_core --only probe_16x16_uu
python common/host/delay_sweep.py multiplier/shift_and_add_core                # -> results/delay_results.csv
```

**6. Software baseline on Nios V/m** (board connected)
```bash
python nios-v_software_baseline/scripts/build_hw.py    # Platform Designer system + .sof
python nios-v_software_baseline/scripts/build_sw.py    # BSP + app (rv32i, checked: no mul/div instructions)
python nios-v_software_baseline/scripts/run_sw.py      # program, download, check products, cycle counts
python nios-v_software_baseline/scripts/compare.py     # software vs hardware -> results/sw_vs_hw.csv
python nios-v_software_baseline/scripts/build_sw.py --bench div   # division program (own lightweight BSP)
python nios-v_software_baseline/scripts/run_sw.py --bench div     # check every {q, r}, cycle counts
python nios-v_software_baseline/scripts/compare_div.py            # vs the hardware dividers -> results/sw_div_vs_hw.csv
python nios-v_software_baseline/scripts/build_sw.py --bench mat   # matrix program (own lightweight BSP)
python nios-v_software_baseline/scripts/run_sw.py --bench mat     # check every element of C, cycle counts
python nios-v_software_baseline/scripts/compare_mat.py            # vs the matrix multipliers -> results/sw_mat_vs_hw.csv
```

**7. Cross-design analysis** (merges every `results/` folder, redraws the figures)
```bash
python multiplier/analysis/make_analysis.py           # -> multiplier/analysis/summary.csv, figures/
python divider/analysis/make_analysis.py              # -> divider/analysis/summary.csv, figures/
python matrix_multiplier/analysis/make_analysis.py    # -> matrix_multiplier/analysis/summary.csv, figures/
```

## License

This project is licensed under the [MIT License](LICENSE).
