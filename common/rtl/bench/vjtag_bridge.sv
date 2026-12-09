// ============================================================================
// vjtag_bridge.sv  -  PC link over the DE0-Nano's on-board USB-Blaster
// ----------------------------------------------------------------------------
// Instantiates Altera's Virtual JTAG primitive (sld_virtual_jtag, part of
// altera_mf - no Platform Designer needed) and the protocol/CDC logic in
// jtag_reg_bridge.sv.  The Quartus JTAG hub connects this "virtual" TAP to the
// real device TAP; the host reaches it with quartus_stp Tcl commands
// (device_virtual_ir_shift / device_virtual_dr_shift), see common/host/.
//
// Constrain the JTAG clock in the board SDC (common/constraints/jtag.sdc).
// Simulation: use jtag_reg_bridge directly (sld_virtual_jtag's simulation
// model is not practical for testbenches).
// ============================================================================
module vjtag_bridge #(
    parameter int SLD_INSTANCE = 0   // host selects it with -instance_index
) (
    input  logic        clk,
    input  logic        rst,
    output logic        bus_we,
    output logic        bus_re,
    output logic [15:0] bus_addr,
    output logic [31:0] bus_wdata,
    input  logic [31:0] bus_rdata,
    input  logic        bus_rvalid
);

    logic       tck, tdi, tdo;
    logic [1:0] ir_in;
    logic       st_cdr, st_sdr, st_udr;

    sld_virtual_jtag #(
        .sld_auto_instance_index("NO"),
        .sld_instance_index     (SLD_INSTANCE),
        .sld_ir_width           (2),
        .sld_sim_action         (""),
        .sld_sim_n_scan         (0),
        .sld_sim_total_length   (0),
        .lpm_type               ("sld_virtual_jtag")
    ) u_vjtag (
        .tck               (tck),
        .tdi               (tdi),
        .tdo               (tdo),
        .ir_in             (ir_in),
        .ir_out            (2'b00),
        .virtual_state_cdr (st_cdr),
        .virtual_state_sdr (st_sdr),
        .virtual_state_e1dr(),
        .virtual_state_pdr (),
        .virtual_state_e2dr(),
        .virtual_state_udr (st_udr),
        .virtual_state_cir (),
        .virtual_state_uir (),
        .jtag_state_tlr    (),
        .jtag_state_rti    (),
        .jtag_state_sdrs   (),
        .jtag_state_cdr    (),
        .jtag_state_sdr    (),
        .jtag_state_e1dr   (),
        .jtag_state_pdr    (),
        .jtag_state_e2dr   (),
        .jtag_state_udr    (),
        .jtag_state_sirs   (),
        .jtag_state_cir    (),
        .jtag_state_sir    (),
        .jtag_state_e1ir   (),
        .jtag_state_pir    (),
        .jtag_state_e2ir   (),
        .jtag_state_uir    (),
        .tms               ()
    );

    jtag_reg_bridge u_bridge (
        .tck       (tck),
        .tdi       (tdi),
        .tdo       (tdo),
        .ir_in     (ir_in),
        .st_cdr    (st_cdr),
        .st_sdr    (st_sdr),
        .st_udr    (st_udr),
        .clk       (clk),
        .rst       (rst),
        .bus_we    (bus_we),
        .bus_re    (bus_re),
        .bus_addr  (bus_addr),
        .bus_wdata (bus_wdata),
        .bus_rdata (bus_rdata),
        .bus_rvalid(bus_rvalid)
    );

endmodule
