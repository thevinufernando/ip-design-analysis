# ============================================================================
# jtag_server.tcl  -  TCP server giving the PC access to bench_core over JTAG
# ----------------------------------------------------------------------------
# Started by fpga_link.py:
#     quartus_stp -t jtag_server.tcl <port> [hw_pattern] [instance]
# Listens on 127.0.0.1:<port> (localhost only) for ONE client.
# (A socket is used instead of stdin/stdout because quartus_stp buffers its
#  stdout when it is a pipe, which would stall every reply.)
#
# Talks to common/rtl/bench/jtag_reg_bridge.sv through the Virtual JTAG
# instance (sld_virtual_jtag) over the USB-Blaster.
#
# Protocol: one command per line, one reply line ("@@..." prefix).
#   W <addr> <d0> [d1 ...]   write words to addr, addr+1, ...   -> @@OK
#   R <addr> <n>             read n words from addr, addr+1 ... -> @@OK d0 d1 ...
#   ID                       read the bridge magic               -> @@OK 7a610001
#   Q                        close the device and exit
# Numbers are hexadecimal without 0x.  Errors -> @@ERR <message>.
# On connect the server sends:  @@READY <hardware> | <device>
#
# Speed: a DR scan that RETURNS data costs a USB round trip (~2 ms); scans
# whose captured value is not needed (address, write data) are only queued
# (-no_captured_dr_value, ~0.01 ms).  So writes are cheap, each read word
# costs ~2 ms.
#
# Virtual IR codes (jtag_reg_bridge): 0 ID, 1 ADDR, 2 WRITE, 3 READ.
# ============================================================================
set port       [lindex $quartus(args) 0]
set hw_pattern [expr {[llength $quartus(args)] > 1 ? [lindex $quartus(args) 1] : "USB-Blaster*"}]
set inst       [expr {[llength $quartus(args)] > 2 ? [lindex $quartus(args) 2] : 0}]

# ---------------------------------------------------------- open the device
set hw ""
foreach h [get_hardware_names] {
    if {[string match $hw_pattern $h]} { set hw $h; break }
}
set dev ""
if {$hw ne ""} {
    foreach d [get_device_names -hardware_name $hw] {
        if {[string match "@1*" $d]} { set dev $d; break }
    }
}
set open_err ""
if {$hw eq ""} {
    set open_err "no JTAG hardware matching '$hw_pattern'"
} elseif {$dev eq ""} {
    set open_err "no device on $hw"
} elseif {[catch {open_device -hardware_name $hw -device_name $dev} err]} {
    set open_err "open_device: $err"
}

# ------------------------------------------------------------- primitives
proc vir {code} {
    global inst
    device_virtual_ir_shift -instance_index $inst -ir_value $code -no_captured_ir_value
}
proc vdr_nocap {hex} {
    global inst
    device_virtual_dr_shift -instance_index $inst -length 32 -dr_value $hex -value_in_hex \
        -no_captured_dr_value
}
proc vdr {hex} {
    global inst
    return [device_virtual_dr_shift -instance_index $inst -length 32 -dr_value $hex -value_in_hex]
}
proc hex8 {v} { return [format %08x [expr {"0x$v" & 0xFFFFFFFF}]] }

proc cmd_write {addr words} {
    vir 1
    vdr_nocap [hex8 $addr]
    vir 2
    foreach w $words { vdr_nocap [hex8 $w] }
}
proc cmd_read {addr n} {
    vir 1
    vdr_nocap [hex8 $addr]   ;# also requests the read of addr (prefetch)
    vir 3
    set out {}
    for {set i 0} {$i < $n} {incr i} {
        lappend out [string tolower [vdr 00000000]]
    }
    return $out
}

proc execute {line} {
    set args [lassign [split $line] cmd]
    if {[catch {device_lock -timeout 10000} err]} { return "ERR lock: $err" }
    set rc [catch {
        switch -- $cmd {
            W  { cmd_write [lindex $args 0] [lrange $args 1 end]; set res "OK" }
            R  { set res "OK [cmd_read [lindex $args 0] [expr {"0x[lindex $args 1]"}]]" }
            ID { vir 0; set res "OK [string tolower [vdr 00000000]]" }
            default { set res "ERR unknown command '$cmd'" }
        }
    } err]
    device_unlock
    if {$rc} { return "ERR $err" }
    return $res
}

# ------------------------------------------------------------- TCP server
set done 0
proc on_line {sock} {
    global done
    if {[gets $sock line] < 0} {
        if {[eof $sock]} { close $sock; set done 1 }
        return
    }
    set line [string trim $line]
    if {$line eq ""} return
    if {$line eq "Q"} { close $sock; set done 1; return }
    puts $sock "@@[execute $line]"
    flush $sock
}
proc on_accept {sock addr port} {
    global hw dev open_err done
    fconfigure $sock -buffering line -translation lf
    if {$open_err ne ""} {
        puts $sock "@@ERR $open_err"
        close $sock
        set done 1
        return
    }
    puts $sock "@@READY $hw | $dev"
    fileevent $sock readable [list on_line $sock]
}

socket -server on_accept -myaddr 127.0.0.1 $port
vwait done
catch {close_device}
