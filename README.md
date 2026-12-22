# IP Design Analysis

Design, verification and evaluation of arithmetic IP blocks on an FPGA. Each operation is
implemented with several architectures, and every design is compared on **performance**
(latency, throughput, maximum clock frequency) and **cost** (logic elements, registers,
memory), measured in simulation, in static timing analysis **and on real hardware**.
A software implementation using only basic instructions on a soft CPU serves as the baseline.

| IP block | Configurations | Status |
|---|---|---|
| Integer multiplier | 8 / 16 / 32 / 64 / 128-bit, signed & unsigned | phase 1 complete ([overview](multiplier/README.md)) |
| Integer divider | 8 / 16 / 32 / 64 / 128-bit dividend and divisor (mixed widths), signed & unsigned | phase 1 complete ([overview](divider/README.md)) |
| Matrix multiplier | 3×3, 5×5, 7×7, 8- and 16-bit elements, signed & unsigned | phase 1 complete ([overview](matrix_multiplier/README.md)) |

**Target:** Terasic DE0-Nano — Intel/Altera Cyclone IV E `EP4CE22F17C6N` (22,320 LEs, 50 MHz)
**HDL:** SystemVerilog

## Designs

| Design | Location | Description | Verified |
|---|---|---|---|
| Shift-and-add, combinational (W×W) | `multiplier/shift_and_add_core` (`rtl/same_width`) | Fully unrolled shift-and-add multiplier; LSHIFT (2W-bit adders) and RSHIFT/array (W+1-bit adders) architectures; two's-complement signed mode | Simulation, Quartus sweep 8–128 bit, board 8–64 bit, measured delay |
| Shift-and-add, combinational, mixed width (WA×WB) | `multiplier/shift_and_add_core` (`rtl/mixed_width`, revision `shift_and_add_mixed`) | Different operand widths, per-operand signedness (U×U, S×S, S×U, U×S), optional operand swap so the narrower operand drives the adder chain | Simulation, Quartus sweep, board, measured delay |
| Sequential shift-and-add v1 — textbook | `multiplier/sequential_multiplier` (`rtl/v1_textbook`) | One multiplier bit per cycle; shifting multiplicand register and a (WA+WB)-bit adder; mixed widths, per-operand signedness, operand swap | Simulation, Quartus sweep 8–128 bit, board |
| Sequential shift-and-add v2 — single adder | `multiplier/sequential_multiplier` (`rtl/v2_single_adder`) | One multiplier bit per cycle; fixed multiplicand, one (W+1)-bit adder, multiplier stored in the low half of the product register | Simulation, Quartus sweep 8–128 bit, board |
| Sequential shift-and-add v3 — radix 2^k | `multiplier/sequential_multiplier` (`rtl/v3_radix`) | k ∈ {1, 2, 4, 8} multiplier bits per cycle with k chained adders; spans v2 (k = 1) to the combinational array (k = W) | Simulation, Quartus sweep 8–128 bit, board |
| Array multiplier (carry-save) | `multiplier/array_multiplier` | Parallel array of full-adder rows (carry-save, one row per multiplier bit) with a final carry-propagate adder (FPGA carry chain or LUT ripple); Baugh-Wooley signed handling; mixed widths, per-operand signedness, operand swap | Simulation, Quartus sweep 8–128 bit, board, measured delay |
| Tree multipliers — Wallace and Dadda | `multiplier/tree_multiplier` | Same partial products as the array, reduced column by column in log-depth stages of full/half adders (Wallace: greedy, Dadda: minimal adders to the 2-3-4-6-9-13… targets), then one carry-chain adder; schedule computed at elaboration; Baugh-Wooley signed handling; mixed widths | Simulation, Quartus sweep 8–128 bit, board, measured delay |
| Software baseline — Nios V/m (RV32I, no multiply/divide instructions) | `nios-v_software_baseline` | Nios V/m soft CPU system (32 KB on-chip RAM, JTAG UART, fabric cycle counter) running C, 8–128 bit, signed & unsigned. Multiplication: the compiler's `*` (libgcc; word-wise for 64/128 bit) and a hand-written multi-word shift-and-add. Division: the compiler's `/` and `%` (libgcc; Knuth's algorithm D for 128 bit) and a hand-written restoring shift-and-subtract. Matrix multiplication (3×3–7×7, 8/16-bit): optimised C with the compiler's `*` and a straightforward version. Cycles per operation measured on the board and compared with the hardware designs | Board: 960 products, 1,280 divisions and 384 matrix products checked |
| Shift-and-subtract divider, combinational (WN / WD) | `divider/shift_and_substract_core` | Restoring array divider: one trial subtraction per dividend bit, the borrow selects the next partial remainder; first stages trimmed to the dividend bits available; mixed widths; signed by sign-magnitude; RISC-V/C rules (truncating quotient, divide-by-zero and overflow results) | Simulation, Quartus sweep 8–128 bit, board 8–128 bit, measured delay |
| Sequential dividers — restoring, non-restoring, radix 2^k | `divider/sequential_divider` | One divider stage reused over clock cycles: restoring (subtract, keep or restore; WN + 1 cycles), non-restoring (add or subtract by the remainder's sign, one correction cycle; WN + 2 cycles) and radix 2^k (k chained non-restoring steps per cycle; WN/k + 2 cycles); mixed widths, signed by sign-magnitude, RISC-V/C rules | Simulation, Quartus sweep 8–128 bit, board 8–128 bit |
| Pipelined array divider (restoring) | `divider/array_divider` | The restoring array (trimmed first rows) cut into pipeline stages every 1, 2, 4 or 8 rows: one division per clock cycle, latency WN/k + 2 cycles; divisor bit length carried down the pipeline for the trimmed rows; mixed widths, signed by sign-magnitude, RISC-V/C rules | Simulation, Quartus sweep 8–128 bit, board 8–128 bit |
| Multiplicative dividers — Newton–Raphson, Goldschmidt | `divider/multiplicative_divider` | Division by reciprocal approximation: normalize the divisor, table estimate of 1/d, iterations that double the correct bits (Newton–Raphson: one shared multiplier; Goldschmidt: two multipliers in parallel), then an exact remainder correction; reuses the Dadda tree or the sequential radix-16 multiplier; mixed widths, signed, RISC-V/C rules | Simulation, Quartus sweep 8–128 bit, board 8–128 bit |
| 2D systolic array matrix multiplier (N × N) | `matrix_multiplier/2d_systolic_array` | Output-stationary systolic array of N × N processing elements, each with a reused Dadda tree multiplier and an accumulator; A flows right and B flows down with a skew so that A[i][k] and B[k][j] meet in PE(i, j); one matrix every N cycles, latency 3N + 2; N = 3, 5, 7, 8- or 16-bit elements (16-bit: N ≤ 5), signed or unsigned | Simulation, Quartus sweep, board (N = 3, 5, 7 at 8 bit; 3, 5 at 16 bit) |
| Pipelined fused dot-product engine (N × N) | `matrix_multiplier/pipelined_fused_dot-product_engine` | One dot-product unit computes C element by element: the partial products of all N multiplications of a dot product are reduced by ONE pipelined Dadda tree (adapted from the tree multiplier) with a single final adder; double-buffered operands, rotating rows/columns instead of multiplexers; one element per cycle, one matrix every N² cycles; N = 3, 5, 7, 8- or 16-bit elements (7 × 7 × 16 fits), signed or unsigned | Simulation, Quartus sweep, board (N = 3, 5, 7 at 8 and 16 bit) |

Evaluation reports: [combinational shift-and-add](multiplier/shift_and_add_core/report/REPORT.md) ·
[sequential shift-and-add](multiplier/sequential_multiplier/report/REPORT.md) ·
[array multiplier](multiplier/array_multiplier/report/REPORT.md) ·
[tree multipliers](multiplier/tree_multiplier/report/REPORT.md) ·
[shift-and-subtract divider](divider/shift_and_substract_core/report/REPORT.md) ·
[sequential dividers](divider/sequential_divider/report/REPORT.md) ·
[pipelined array divider](divider/array_divider/report/REPORT.md) ·
[multiplicative dividers](divider/multiplicative_divider/report/REPORT.md) ·
[2D systolic array](matrix_multiplier/2d_systolic_array/report/REPORT.md) ·
[fused dot-product engine](matrix_multiplier/pipelined_fused_dot-product_engine/report/REPORT.md) ·
[software baseline on Nios V/m](nios-v_software_baseline/report/REPORT.md).
Cross-design comparison of all multipliers / dividers / matrix multipliers and the software baseline:
[multiplier analysis](multiplier/analysis/ANALYSIS_REPORT.md) ·
[divider analysis](divider/analysis/ANALYSIS_REPORT.md) ·
[matrix multiplier analysis](matrix_multiplier/analysis/ANALYSIS_REPORT.md).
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
