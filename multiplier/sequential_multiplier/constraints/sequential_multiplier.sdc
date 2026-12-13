# ============================================================================
# sequential_multiplier.sdc  -  timing constraints for the ANALYSIS revision
# ----------------------------------------------------------------------------
# 50 MHz (DE0-Nano oscillator) only sets the reported slack; the metric is the
# Fmax of the internal register-to-register paths (one iteration per cycle).
# All ports except clk are virtual pins.
# ============================================================================
create_clock -name clk -period 20.000 [get_ports {clk}]
derive_clock_uncertainty
