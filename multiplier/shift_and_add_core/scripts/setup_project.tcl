# ============================================================================
# setup_project.tcl  -  (re)create the Quartus assignments of this project
# ----------------------------------------------------------------------------
# Run from anywhere:
#   quartus_sh -t multiplier/shift_and_add_core/scripts/setup_project.tcl
#
# Keeps the .qsf reproducible: all source files, constraints and virtual-pin
# assignments are written by this script rather than by hand in the GUI.
#
# Revisions
#   shift_and_add_core        ANALYSIS: registered wrapper, data ports virtual
#   shift_and_add_core_board  BOARD   : on-board bench (added in Step 4)
# ============================================================================
package require ::quartus::project

set proj_dir [file normalize [file join [file dirname [info script]] ..]]
cd $proj_dir
set proj shift_and_add_core
set rev  shift_and_add_core

if {[project_exists $proj]} {
    project_open $proj -revision $rev
} else {
    project_new $proj -revision $rev
}

# ---------------------------------------------------------------- device
set_global_assignment -name FAMILY "Cyclone IV E"
set_global_assignment -name DEVICE EP4CE22F17C6
set_global_assignment -name TOP_LEVEL_ENTITY shift_and_add_core
set_global_assignment -name PROJECT_OUTPUT_DIRECTORY output_files
set_global_assignment -name NUM_PARALLEL_PROCESSORS ALL
set_global_assignment -name EDA_SIMULATION_TOOL "Questa Altera FPGA (SystemVerilog)"
set_global_assignment -name EDA_OUTPUT_DATA_FORMAT "SYSTEMVERILOG HDL" -section_id eda_simulation

# --------------------------------------------------------------- sources
foreach t {SYSTEMVERILOG_FILE VERILOG_FILE SDC_FILE} {
    remove_all_global_assignments -name $t
}
set_global_assignment -name SYSTEMVERILOG_FILE rtl/mult_shift_add_comb.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/shift_and_add_core.sv
set_global_assignment -name SDC_FILE           constraints/shift_and_add_core.sdc

# ---------------------------------------------------------- virtual pins
# Only clk is a real pin; data buses would exceed the package I/O count.
remove_all_instance_assignments -name VIRTUAL_PIN
foreach bus {a b p} {
    set_instance_assignment -name VIRTUAL_PIN ON -to "${bus}\[*\]"
}

export_assignments
project_close
puts "setup_project: $proj (revision $rev) assignments written"
