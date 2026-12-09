# ============================================================================
# de0_nano_pins.tcl  -  DE0-Nano (EP4CE22F17C6N) pin assignments
# ----------------------------------------------------------------------------
# Source from a project's setup_project.tcl (with the project open):
#     source [file join $repo common constraints de0_nano_pins.tcl]
#     de0_nano_assign_pins
# Board-revision top-level port names must match: CLOCK_50, KEY[1:0],
# LED[7:0], SW[3:0] (SW optional - unused ports are simply not assigned).
# Pin numbers from the Terasic DE0-Nano user manual (Tables 3-1..3-4).
# ============================================================================
proc de0_nano_assign_pins {} {
    set pins {
        CLOCK_50 PIN_R8
        KEY[0]   PIN_J15
        KEY[1]   PIN_E1
        LED[0]   PIN_A15
        LED[1]   PIN_A13
        LED[2]   PIN_B13
        LED[3]   PIN_A11
        LED[4]   PIN_D1
        LED[5]   PIN_F3
        LED[6]   PIN_B1
        LED[7]   PIN_L3
        SW[0]    PIN_M1
        SW[1]    PIN_T8
        SW[2]    PIN_B9
        SW[3]    PIN_M15
    }
    foreach {port pin} $pins {
        set_location_assignment $pin -to $port
        set_instance_assignment -name IO_STANDARD "3.3-V LVTTL" -to $port
    }
    # Unused pins as inputs tri-stated (safe default for the board)
    set_global_assignment -name RESERVE_ALL_UNUSED_PINS_WEAK_PULLUP "AS INPUT TRI-STATED"
    set_global_assignment -name CYCLONEII_RESERVE_NCEO_AFTER_CONFIGURATION "USE AS REGULAR IO"
}
