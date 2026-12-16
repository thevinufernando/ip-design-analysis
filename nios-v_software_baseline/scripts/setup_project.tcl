# ============================================================================
# setup_project.tcl - (re)create the Quartus project of the software baseline
# ----------------------------------------------------------------------------
#   quartus_sh -t nios-v_software_baseline/scripts/setup_project.tcl
# Needs the generated system first (scripts/build_hw.py runs qsys-script +
# qsys-generate, then this script, then the compilation).
# ============================================================================
package require ::quartus::project

set proj_dir [file normalize [file join [file dirname [info script]] ..]]
cd $proj_dir
set proj niosv_baseline
set repo ..

if {[project_exists $proj]} {
    project_open $proj -revision $proj
} else {
    project_new $proj -revision $proj
}
set_global_assignment -name FAMILY "Cyclone IV E"
set_global_assignment -name DEVICE EP4CE22F17C6
set_global_assignment -name TOP_LEVEL_ENTITY niosv_board_top
set_global_assignment -name PROJECT_OUTPUT_DIRECTORY output_files
set_global_assignment -name NUM_PARALLEL_PROCESSORS ALL
foreach t {SYSTEMVERILOG_FILE VERILOG_FILE SDC_FILE QIP_FILE} {
    remove_all_global_assignments -name $t
}
set_global_assignment -name QIP_FILE hw/niosv_sys/synthesis/niosv_sys.qip
set_global_assignment -name SYSTEMVERILOG_FILE board/niosv_board_top.sv
set_global_assignment -name SDC_FILE $repo/common/constraints/bench_board.sdc
source $repo/common/constraints/de0_nano_pins.tcl
de0_nano_assign_pins
export_assignments
project_close
puts "setup_project: $proj written"
