# ============================================================================
# systolic_array.sdc  -  timing constraints for the ANALYSIS revision
# ----------------------------------------------------------------------------
# 50 MHz (DE0-Nano oscillator) only sets the reported slack; the metric is the
# Fmax of the register-to-register paths (PE: operand registers -> Dadda tree
# multiplier -> product register, product -> accumulator, the output row
# multiplexer, and the global advance enable). All ports except clk are virtual.
# ============================================================================
create_clock -name clk -period 20.000 [get_ports {clk}]
derive_clock_uncertainty
