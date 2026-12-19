# ============================================================================
# fused_dot_engine.sdc  -  timing constraints for the ANALYSIS revision
# ----------------------------------------------------------------------------
# 50 MHz (DE0-Nano oscillator) only sets the reported slack; the metric is the
# Fmax of the register-to-register paths: compute buffer -> first tree segment,
# tree segment -> segment, last segment -> CPA -> sum register, the buffer
# load / rotate multiplexers, the row assembly and the global advance enable.
# All ports except clk are virtual.
# ============================================================================
create_clock -name clk -period 20.000 [get_ports {clk}]
derive_clock_uncertainty
