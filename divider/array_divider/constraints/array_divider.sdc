# ============================================================================
# array_divider.sdc  -  timing constraints for the ANALYSIS revision
# ----------------------------------------------------------------------------
# 50 MHz (DE0-Nano oscillator) only sets the reported slack; the metric is the
# Fmax of the register-to-register paths (one pipeline stage per cycle, plus
# the operand stage's negations behind the analysis top's operand registers).
# All ports except clk are virtual pins.
# ============================================================================
create_clock -name clk -period 20.000 [get_ports {clk}]
derive_clock_uncertainty
