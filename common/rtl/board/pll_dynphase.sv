// ============================================================================
// pll_dynphase.sv  -  Cyclone IV PLL with a runtime-shiftable capture clock
// ----------------------------------------------------------------------------
// Used by the delay measurement (comb_delay_probe.sv):
//
//   inclk (50 MHz) --> PLL, VCO = 800 MHz (vco_phase_shift_step = 156 ps)
//       clk_launch = VCO / 128 = 6.25 MHz, phase 0        (launch registers)
//       clk_cap    = VCO / 128 = 6.25 MHz, phase DYNAMIC  (capture registers)
//
// Dynamic phase shifting (Cyclone IV "dynamic phase configuration"):
//   phasecounterselect = 3'b011 selects counter C1 (= clk_cap)
//   one pulse on phasestep (high for >= 2 scanclk edges) moves clk_cap by one
//   VCO tap = 1/8 VCO period = 156.25 ps, up or down (phaseupdown);
//   phasedone goes low while the shift is applied.
// 160 ns launch period / 156.25 ps = 1024 steps for a full turn, so the
// capture edge can be placed anywhere in the 160 ns after a launch edge.
//
// Direct altpll instantiation (altera_mf), equivalent to the ALTPLL wizard.
// ============================================================================
module pll_dynphase (
    input  logic       inclk,            // 50 MHz board clock (also scanclk)
    input  logic       areset,
    output logic       clk_launch,
    output logic       clk_cap,
    output logic       locked,
    // dynamic phase shift (synchronous to scanclk = inclk)
    input  logic [2:0] phasecounterselect,
    input  logic       phaseupdown,
    input  logic       phasestep,
    output logic       phasedone
);

    logic [4:0] clk;

    altpll #(
        .intended_device_family ("Cyclone IV E"),
        .lpm_type               ("altpll"),
        .lpm_hint               ("CBX_MODULE_PREFIX=pll_dynphase"),
        .operation_mode         ("NORMAL"),
        .pll_type               ("AUTO"),
        .compensate_clock       ("CLK0"),
        .bandwidth_type         ("AUTO"),
        .inclk0_input_frequency (20000),          // ps
        .clk0_multiply_by       (1),
        .clk0_divide_by         (8),               // 6.25 MHz
        .clk0_duty_cycle        (50),
        .clk0_phase_shift       ("0"),
        .clk1_multiply_by       (1),
        .clk1_divide_by         (8),               // 6.25 MHz
        .clk1_duty_cycle        (50),
        .clk1_phase_shift       ("0"),
        .vco_frequency_control  ("MANUAL_PHASE"),  // fix the VCO so the step is known
        .vco_phase_shift_step   (156),             // ps -> VCO 800 MHz
        .width_clock            (5),
        .width_phasecounterselect (3),
        .port_clk0              ("PORT_USED"),
        .port_clk1              ("PORT_USED"),
        .port_clk2              ("PORT_UNUSED"),
        .port_clk3              ("PORT_UNUSED"),
        .port_clk4              ("PORT_UNUSED"),
        .port_clk5              ("PORT_UNUSED"),
        .port_inclk0            ("PORT_USED"),
        .port_inclk1            ("PORT_UNUSED"),
        .port_areset            ("PORT_USED"),
        .port_locked            ("PORT_USED"),
        .port_scanclk           ("PORT_USED"),
        .port_phasecounterselect("PORT_USED"),
        .port_phaseupdown       ("PORT_USED"),
        .port_phasestep         ("PORT_USED"),
        .port_phasedone         ("PORT_USED"),
        .port_activeclock       ("PORT_UNUSED"),
        .port_clkbad0           ("PORT_UNUSED"),
        .port_clkbad1           ("PORT_UNUSED"),
        .port_clkloss           ("PORT_UNUSED"),
        .port_clkswitch         ("PORT_UNUSED"),
        .port_configupdate      ("PORT_UNUSED"),
        .port_fbin              ("PORT_UNUSED"),
        .port_pfdena            ("PORT_UNUSED"),
        .port_pllena            ("PORT_UNUSED"),
        .port_scanaclr          ("PORT_UNUSED"),
        .port_scanclkena        ("PORT_UNUSED"),
        .port_scandata          ("PORT_UNUSED"),
        .port_scandataout       ("PORT_UNUSED"),
        .port_scandone          ("PORT_UNUSED"),
        .port_scanread          ("PORT_UNUSED"),
        .port_scanwrite         ("PORT_UNUSED"),
        .port_clkena0           ("PORT_UNUSED"),
        .port_clkena1           ("PORT_UNUSED"),
        .port_clkena2           ("PORT_UNUSED"),
        .port_clkena3           ("PORT_UNUSED"),
        .port_clkena4           ("PORT_UNUSED"),
        .port_clkena5           ("PORT_UNUSED"),
        .port_extclk0           ("PORT_UNUSED"),
        .port_extclk1           ("PORT_UNUSED"),
        .port_extclk2           ("PORT_UNUSED"),
        .port_extclk3           ("PORT_UNUSED"),
        .self_reset_on_loss_lock("OFF")
    ) u_pll (
        .inclk             ({1'b0, inclk}),
        .areset            (areset),
        .clk               (clk),
        .locked            (locked),
        .scanclk           (inclk),
        .phasecounterselect(phasecounterselect),
        .phaseupdown       (phaseupdown),
        .phasestep         (phasestep),
        .phasedone         (phasedone)
    );

    assign clk_launch = clk[0];
    assign clk_cap    = clk[1];

endmodule
