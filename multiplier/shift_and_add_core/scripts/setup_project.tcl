# ============================================================================
# setup_project.tcl  -  (re)create the Quartus assignments of this project
# ----------------------------------------------------------------------------
# Run from anywhere:
#   quartus_sh -t multiplier/shift_and_add_core/scripts/setup_project.tcl
#
# Keeps the .qsf files reproducible: all source files, constraints and
# virtual-pin assignments are written by this script rather than by hand.
#
# Revisions (one .qsf each, listed in the .qpf)
#   shift_and_add_core        ANALYSIS: same-width multiplier  (W x W)
#   shift_and_add_mixed       ANALYSIS: mixed-width multiplier (WA x WB)
#   shift_and_add_core_board  BOARD   : on-board bench (added in Step 4)
# ============================================================================
package require ::quartus::project

set proj_dir [file normalize [file join [file dirname [info script]] ..]]
cd $proj_dir
set proj     shift_and_add_core
set main_rev shift_and_add_core

# Assignments shared by every revision
proc common_assignments {top} {
    set_global_assignment -name FAMILY "Cyclone IV E"
    set_global_assignment -name DEVICE EP4CE22F17C6
    set_global_assignment -name TOP_LEVEL_ENTITY $top
    set_global_assignment -name PROJECT_OUTPUT_DIRECTORY output_files
    set_global_assignment -name NUM_PARALLEL_PROCESSORS ALL
    set_global_assignment -name EDA_SIMULATION_TOOL "Questa Altera FPGA (SystemVerilog)"
    set_global_assignment -name EDA_OUTPUT_DATA_FORMAT "SYSTEMVERILOG HDL" -section_id eda_simulation
    foreach t {SYSTEMVERILOG_FILE VERILOG_FILE SDC_FILE} {
        remove_all_global_assignments -name $t
    }
    remove_all_instance_assignments -name VIRTUAL_PIN
}

# Data buses as virtual pins (a 128-bit multiplier would need 512 I/Os)
proc virtual_buses {buses} {
    foreach bus $buses {
        set_instance_assignment -name VIRTUAL_PIN ON -to "${bus}\[*\]"
    }
}

# --------------------------------------------- revision: shift_and_add_core
if {[project_exists $proj]} {
    project_open $proj -revision $main_rev
} else {
    project_new $proj -revision $main_rev
}
common_assignments shift_and_add_core
set_global_assignment -name SYSTEMVERILOG_FILE rtl/mult_shift_add_comb.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/shift_and_add_core.sv
set_global_assignment -name SDC_FILE           constraints/shift_and_add_core.sdc
virtual_buses {a b p}
export_assignments
puts "setup_project: revision shift_and_add_core written"

# -------------------------------------------- revision: shift_and_add_mixed
set rev shift_and_add_mixed
if {![revision_exists $rev]} {
    create_revision $rev -based_on $main_rev
}
set_current_revision $rev
common_assignments shift_and_add_mixed
set_global_assignment -name SYSTEMVERILOG_FILE rtl/mult_shift_add_mixed_core.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/mult_shift_add_mixed.sv
set_global_assignment -name SYSTEMVERILOG_FILE rtl/shift_and_add_mixed.sv
set_global_assignment -name SDC_FILE           constraints/shift_and_add_core.sdc
virtual_buses {a b p}
export_assignments
puts "setup_project: revision $rev written"

# keep the same-width revision as the default one opened by the GUI
set_current_revision $main_rev
project_close
