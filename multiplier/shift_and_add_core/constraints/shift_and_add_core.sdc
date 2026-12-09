# ============================================================================
# shift_and_add_core.sdc  -  timing constraints for the ANALYSIS revision
# ----------------------------------------------------------------------------
# 50 MHz = the DE0-Nano oscillator. The clock period only sets the slack
# reported; the metric we record is the Fmax summary (reg -> comb -> reg).
# I/O timing is irrelevant here (data ports are virtual pins).
# ============================================================================
create_clock -name clk -period 20.000 [get_ports {clk}]
derive_clock_uncertainty
