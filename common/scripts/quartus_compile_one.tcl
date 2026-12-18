# ============================================================================
# quartus_compile_one.tcl  -  compile ONE parameter configuration and dump
#                             resource metrics as key=value lines.
# ----------------------------------------------------------------------------
# Normally called by quartus_sweep.py:
#   quartus_sh -t quartus_compile_one.tcl <proj_dir> <project> <revision>
#                 <metrics_file> [NAME=VALUE ...] [+asm] [+nosta]
# "+asm" also runs the Assembler (needed for a programming file, .sof).
# "+nosta" skips the default Timing Analyzer flow: its reports enumerate the
#   failing paths, which explodes for very long combinational chains (128-bit
#   combinational divider: 40+ min and >30 GB RAM). quartus_sweep.py then
#   takes Fmax from sta_metrics.tcl (identical numbers for single-clock
#   analysis revisions: 278 of 278 compared configurations matched).
#
# Flow: set top-level parameters -> Analysis&Synthesis -> Fitter -> Timing
# Analyzer.  Parameters are removed from the .qsf again afterwards so the
# project file stays clean.  A failing fit (e.g. design too large) is not a
# script error: status=fit_failed is recorded with the synthesis estimate.
# ============================================================================
package require ::quartus::project
package require ::quartus::flow
package require ::quartus::report

lassign $quartus(args) proj_dir proj rev metrics_file
set params {}
set do_asm 0
set do_sta 1
foreach arg [lrange $quartus(args) 4 end] {
    if {$arg eq "+asm"} {
        set do_asm 1
    } elseif {$arg eq "+nosta"} {
        set do_sta 0
    } else {
        lappend params $arg
    }
}

cd $proj_dir
project_open $proj -revision $rev

foreach kv $params {
    lassign [split $kv =] k v
    set_parameter -name $k $v
}
export_assignments

set m [dict create]
set status ok

proc run_tool {tool} {
    set t0 [clock milliseconds]
    set rc [catch {execute_module -tool $tool} err]
    set dt [expr {([clock milliseconds] - $t0) / 1000.0}]
    return [list $rc $dt $err]
}

lassign [run_tool map] rc dt err
dict set m time_map_s $dt
if {$rc} { set status map_failed; dict set m error [string range $err 0 200] }

if {$status eq "ok"} {
    lassign [run_tool fit] rc dt err
    dict set m time_fit_s $dt
    if {$rc} { set status fit_failed; dict set m error [string range $err 0 200] }
}
if {$status eq "ok" && $do_sta} {
    lassign [run_tool sta] rc dt err
    dict set m time_sta_s $dt
    if {$rc} { set status sta_failed; dict set m error [string range $err 0 200] }
}
if {$status eq "ok" && $do_asm} {
    lassign [run_tool asm] rc dt err
    dict set m time_asm_s $dt
    if {$rc} { set status asm_failed; dict set m error [string range $err 0 200] }
}
dict set m status $status

# --------------------------------------------------------------- reports
# "1,234 / 22,320 ( 6 % )"  ->  1234
proc first_number {s} {
    set s [string map {, ""} $s]
    if {[regexp {(-?[0-9]+(\.[0-9]+)?)} $s -> n]} { return $n }
    return ""
}

proc find_panel {pattern} {
    foreach p [get_report_panel_names] {
        if {[string match $pattern $p]} { return $p }
    }
    return ""
}

# Copy rows of a 2-column panel whose first cell matches one of the patterns
proc grab_rows {mvar panel_pattern mapping} {
    upvar $mvar m
    set panel [find_panel $panel_pattern]
    if {$panel eq ""} { return }
    set n [get_number_of_rows -name $panel]
    for {set r 0} {$r < $n} {incr r} {
        set row [get_report_panel_row -name $panel -row $r]
        set name [string trim [lindex $row 0]]
        foreach {pat key} $mapping {
            if {[string match $pat $name] && ![dict exists $m $key]} {
                dict set m $key [first_number [lindex $row 1]]
            }
        }
    }
}

if {![catch {load_report}]} {
    # Synthesis estimate (available even when the fit fails)
    grab_rows m "*Analysis & Synthesis Resource Usage Summary" {
        "Estimated Total logic elements"        map_le_estimate
        "Total combinational functions"         map_comb_functions
        "Dedicated logic registers"             map_registers
        "Embedded Multiplier 9-bit elements"    map_dsp9
    }
    # Post-fit numbers
    grab_rows m "*Fitter Summary" {
        "Total logic elements"                  le_total
        "Total registers"                       registers
        "Total memory bits"                     mem_bits
        "Embedded Multiplier 9-bit elements"    dsp9
        "Total pins"                            pins
        "Total virtual pins"                    virtual_pins
        "Total PLLs"                            plls
    }
    grab_rows m "*Fitter Resource Usage Summary" {
        "*Combinational with no register"       le_comb_only
        "*Combinational with a register"        le_comb_reg
        "*Register only"                        le_reg_only
        "*normal mode"                          le_normal_mode
        "*arithmetic mode"                      le_arith_mode
        "*4 input functions"                    lut4
        "*3 input functions"                    lut3
        "*<=2 input functions"                  lut2
    }
    # Timing Analyzer Fmax summaries (one panel per corner)
    foreach p [get_report_panel_names] {
        if {[regexp {(Slow|Fast) 1200mV (-?[0-9]+)C Model Fmax Summary$} $p -> speed temp]} {
            if {[get_number_of_rows -name $p] > 1} {
                set row [get_report_panel_row -name $p -row 1]
                set key [string tolower "fmax_${speed}_${temp}c_mhz"]
                dict set m $key [first_number [lindex $row 0]]
                dict set m [string tolower "fmax_restricted_${speed}_${temp}c_mhz"] [first_number [lindex $row 1]]
            }
        }
    }
    unload_report
}

# -------------------------------------------- restore clean project file
foreach kv $params {
    lassign [split $kv =] k v
    catch {set_parameter -remove -name $k}
}
export_assignments
project_close

set fh [open $metrics_file w]
dict for {k v} $m { puts $fh "$k=$v" }
close $fh
puts "compile_one: $rev [join $params { }] -> $status"
