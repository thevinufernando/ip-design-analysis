# ============================================================================
# sta_metrics.tcl  -  extract critical-path metrics with the Timing Analyzer
# ----------------------------------------------------------------------------
#   quartus_sta -t sta_metrics.tcl <proj_dir> <project> <revision> <metrics_file>
#
# For every operating condition (slow 85C, slow 0C, fast 0C) appends:
#   sta_<cond>_slack_ns, sta_<cond>_period_ns, sta_<cond>_fmax_mhz,
#   sta_<cond>_data_delay_ns, sta_<cond>_logic_levels, sta_<cond>_from/to
# fmax = 1 / (period - worst setup slack) of the worst register-to-register
# path of the (single) design clock.
# ============================================================================
lassign $quartus(args) proj_dir proj rev metrics_file
cd $proj_dir
project_open $proj -revision $rev

create_timing_netlist
read_sdc
update_timing_netlist

set fh [open $metrics_file a]
foreach cond [get_available_operating_conditions] {
    set_operating_conditions $cond
    update_timing_netlist
    # e.g. 6_slow_1200mv_85c -> slow_85c ; min_1200mv_0c -> fast_0c
    if {[regexp {slow_1200mv_(-?[0-9]+)c} $cond -> t]} {
        set tag "slow_${t}c"
    } elseif {[regexp {(min|fast)_1200mv_(-?[0-9]+)c} $cond -> - t]} {
        set tag "fast_${t}c"
    } else {
        set tag $cond
    }
    set paths [get_timing_paths -setup -npaths 1]
    foreach_in_collection p $paths {
        set slack  [get_path_info $p -slack]
        set clk    [get_path_info $p -to_clock]
        set period [get_clock_info -period $clk]
        puts $fh "sta_${tag}_slack_ns=$slack"
        puts $fh "sta_${tag}_period_ns=$period"
        puts $fh "sta_${tag}_fmax_mhz=[format %.2f [expr {1000.0 / ($period - $slack)}]]"
        if {![catch {get_path_info $p -data_delay} dd]} {
            puts $fh "sta_${tag}_data_delay_ns=$dd"
        }
        if {![catch {get_path_info $p -num_logic_levels} nl]} {
            puts $fh "sta_${tag}_logic_levels=$nl"
        }
        puts $fh "sta_${tag}_from=[get_node_info -name [get_path_info $p -from]]"
        puts $fh "sta_${tag}_to=[get_node_info -name [get_path_info $p -to]]"
    }
    # delay-probe builds: predicted minimum capture window (period - slack) of
    # the multiplier paths (a_l/b_l -> p_c) and of the logic-free reference
    # path (t_l -> t_c), for comparison with the window measured on the board
    if {[get_collection_size [get_registers -nowarn {*u_probe|a_l[*]}]] > 0} {
        foreach {nm from to} {
            core {*u_probe|a_l[*] *u_probe|b_l[*]} {*u_probe|p_c[*]}
            ref  {*u_probe|t_l}                    {*u_probe|t_c}
        } {
            foreach_in_collection p [get_timing_paths -setup -npaths 1 \
                                         -from [get_registers $from] -to [get_registers $to]] {
                set sl  [get_path_info $p -slack]
                set per [get_clock_info -period [get_path_info $p -to_clock]]
                puts $fh "probe_${nm}_${tag}_window_ns=[format %.3f [expr {$per - $sl}]]"
                if {![catch {get_path_info $p -data_delay} dd]} {
                    puts $fh "probe_${nm}_${tag}_data_delay_ns=$dd"
                }
            }
        }
    }
    # worst hold slack (a wrong multicycle -hold setting shows up here)
    foreach_in_collection p [get_timing_paths -hold -npaths 1] {
        puts $fh "sta_${tag}_hold_slack_ns=[get_path_info $p -slack]"
    }
}
close $fh
delete_timing_netlist
project_close
