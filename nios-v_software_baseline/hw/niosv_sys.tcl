# ============================================================================
# niosv_sys.tcl - Platform Designer system for the software baseline (Step 9)
# ----------------------------------------------------------------------------
# Run from nios-v_software_baseline/ (scripts/build_hw.py does this):
#   qsys-script --script=hw/niosv_sys.tcl
#   qsys-generate hw/niosv_sys.qsys --synthesis=VERILOG --output-directory=hw/niosv_sys
#
#   Nios V/m  : RV32I + Zicsr, NO multiply/divide hardware -> every '*' in C
#               becomes a call to libgcc (shift-and-add in software).
#   ram       : 32 KB on-chip RAM (M9K) for program + data, reset vector at 0.
#               The program is downloaded over JTAG (niosv-download), so the
#               RAM is not initialised from a .hex at compile time.
#   jtag_uart : printf/stdout to the PC (juart-terminal).
#   cycles    : 32-bit input PIO; the board top drives it with a free-running
#               50 MHz cycle counter (Nios V/m has no rdcycle/Zicntr).
#
# Address map (data_manager):          (instruction_manager: ram + dm_agent)
#   0x0000_0000  ram          32 KB (64 KB needs 64 of the 66 M9K -> no fit)
#   0x0010_0000  dm_agent     debug module (needed by niosv-download / GDB)
#   0x0011_0000  timer_sw_agent  machine timer + software interrupt (HAL tick)
#   0x0011_1000  jtag_uart
#   0x0011_1010  cycles (PIO data register = counter value)
# ============================================================================
package require -exact qsys 18.0

create_system niosv_sys
set_project_property DEVICE_FAMILY "Cyclone IV E"
set_project_property DEVICE EP4CE22F17C6

# ---- clock / reset source (CLOCK_50 and the synchronised KEY0 reset) -------
add_instance clk clock_source
set_instance_parameter_value clk clockFrequency 50000000
set_instance_parameter_value clk clockFrequencyKnown true
set_instance_parameter_value clk resetSynchronousEdges DEASSERT

# ---- CPU ---------------------------------------------------------------
add_instance cpu intel_niosv_m
set_instance_parameter_value cpu enableDebug true
set_instance_parameter_value cpu clockFrequency 50000000
set_instance_parameter_value cpu resetSlave Absolute
set_instance_parameter_value cpu resetOffset 0

# ---- memory and peripherals -------------------------------------------
add_instance ram altera_avalon_onchip_memory2
set_instance_parameter_value ram memorySize 32768
set_instance_parameter_value ram dataWidth 32
set_instance_parameter_value ram initMemContent false

add_instance jtag_uart altera_avalon_jtag_uart

add_instance cycles altera_avalon_pio
set_instance_parameter_value cycles width 32
set_instance_parameter_value cycles direction Input

# ---- clocks and resets ---------------------------------------------------
add_connection clk.clk       cpu.clk
add_connection clk.clk       ram.clk1
add_connection clk.clk       jtag_uart.clk
add_connection clk.clk       cycles.clk
add_connection clk.clk_reset cpu.reset
add_connection clk.clk_reset ram.reset1
add_connection clk.clk_reset jtag_uart.reset
add_connection clk.clk_reset cycles.reset

# ---- instruction bus -----------------------------------------------------
add_connection cpu.instruction_manager ram.s1
set_connection_parameter_value cpu.instruction_manager/ram.s1 baseAddress 0x00000000
add_connection cpu.instruction_manager cpu.dm_agent
set_connection_parameter_value cpu.instruction_manager/cpu.dm_agent baseAddress 0x00100000

# ---- data bus --------------------------------------------------------------
add_connection cpu.data_manager ram.s1
set_connection_parameter_value cpu.data_manager/ram.s1 baseAddress 0x00000000
add_connection cpu.data_manager cpu.dm_agent
set_connection_parameter_value cpu.data_manager/cpu.dm_agent baseAddress 0x00100000
add_connection cpu.data_manager cpu.timer_sw_agent
set_connection_parameter_value cpu.data_manager/cpu.timer_sw_agent baseAddress 0x00110000
add_connection cpu.data_manager jtag_uart.avalon_jtag_slave
set_connection_parameter_value cpu.data_manager/jtag_uart.avalon_jtag_slave baseAddress 0x00111000
add_connection cpu.data_manager cycles.s1
set_connection_parameter_value cpu.data_manager/cycles.s1 baseAddress 0x00111010

# ---- interrupts ------------------------------------------------------------
add_connection cpu.platform_irq_rx jtag_uart.irq
set_connection_parameter_value cpu.platform_irq_rx/jtag_uart.irq irqNumber 0

# ---- exported ports (board top) ------------------------------------------
set_interface_property clk_in      EXPORT_OF clk.clk_in
set_interface_property reset       EXPORT_OF clk.clk_in_reset
set_interface_property cycles      EXPORT_OF cycles.external_connection

save_system hw/niosv_sys.qsys
