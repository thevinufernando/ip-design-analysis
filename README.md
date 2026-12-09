Design, implementation, and analysis of digital circuits, focusing on performance evaluation, resource utilization, and hardware complexity.

Target: Terasic DE0-Nano (Cyclone IV E EP4CE22F17C6N) · Quartus Prime Lite 25.1std · Questa Altera Starter · SystemVerilog

| Folder | Contents |
|---|---|
| `common/` | Shared on-FPGA test bench (Virtual-JTAG link, latency/throughput counters), constraints, simulation and Quartus sweep scripts |
| `multiplier/shift_and_add_core/` | Combinational shift-and-add multiplier (LSHIFT / RSHIFT architectures, signed & unsigned, 8–128 bit) |
| `multiplier/sequential_multiplier/` | Sequential (multi-cycle) shift-and-add multipliers |
| `divider/`, `matrix_multiplier/` | Upcoming IP blocks |

Each Quartus project keeps its committed results (simulation summary, resource/timing sweep, board measurements) in `results/`.
