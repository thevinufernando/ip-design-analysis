# ============================================================================
# bench_board.sdc  -  common timing constraints for every BOARD revision
# ----------------------------------------------------------------------------
# * 50 MHz on-board oscillator (CLOCK_50, PIN_R8)
# * JTAG clock used by the Virtual-JTAG bridge (altera_reserved_tck).
#   The USB-Blaster runs TCK at <= 24 MHz; 30 MHz constraint is the usual
#   conservative choice.  TCK and the design clock are unrelated: all
#   crossings go through jtag_reg_bridge's synchronisers -> async groups.
# Project-specific constraints (PLL clocks, multicycle paths) go in the
# project's own constraints/*.sdc, read after this file.
# ============================================================================
create_clock -name CLOCK_50 -period 20.000 [get_ports {CLOCK_50}]
# Quartus usually constrains the JTAG clock itself; only add it if missing.
if {[get_collection_size [get_clocks -nowarn {altera_reserved_tck}]] == 0} {
    create_clock -name altera_reserved_tck -period 33.333 [get_ports {altera_reserved_tck}]
}

derive_pll_clocks
derive_clock_uncertainty

set_clock_groups -asynchronous -group [get_clocks {altera_reserved_tck}]

# Push buttons / LEDs are asynchronous, human-speed I/O
set_false_path -from [get_ports {KEY[*]}]
set_false_path -to   [get_ports {LED[*]}]
