# ============================================================================
# multiplicative_divider.sdc  -  timing constraints for the ANALYSIS revision
# ----------------------------------------------------------------------------
# 50 MHz (DE0-Nano oscillator) only sets the reported slack; the metric is the
# Fmax of the register-to-register paths (one multiplication per cycle with the
# Dadda tree, one radix-16 step with the sequential multiplier, normalization and
# correction steps, the signed wrapper's negations).
# All ports except clk are virtual pins.
# ============================================================================
create_clock -name clk -period 20.000 [get_ports {clk}]
derive_clock_uncertainty
