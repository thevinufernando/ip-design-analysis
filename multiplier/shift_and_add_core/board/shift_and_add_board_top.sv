// ============================================================================
// shift_and_add_board_top.sv  -  BOARD revision top level (DE0-Nano)
// ----------------------------------------------------------------------------
//   USB-Blaster --JTAG--> vjtag_bridge --bus--> bench_core --handshake-->
//   comb_handshake --> combinational multiplier (same-width or mixed-width)
//
// Parameters (set per build by common/scripts/build_board.py, scripts/board.json):
//   DESIGN      0 = mult_shift_add_comb  (WA x WA, SIGNED = A_SIGNED)
//               1 = mult_shift_add_mixed (WA x WB, per-operand signedness)
//   COMB_CYCLES clock periods given to the combinational core (multicycle
//               path, must match constraints/generated/board_params.sdc,
//               which build_board.py writes)
//   PROBE       0 = normal bench (comb_handshake)
//               1 = delay measurement: comb_delay_probe + pll_dynphase
//                   (launch/capture clocks, capture phase moved at runtime,
//                   see common/host/delay_sweep.py); result = {ref_ok, p}
// Everything runs on the 50 MHz board clock.
//
// LEDs: [0] heartbeat  [1] busy  [2] done  [3] error
//       [4] toggles on every host bus write (link activity)  [7:5] COMB_CYCLES
// KEY[0]: reset (active low)
// ============================================================================
module shift_and_add_board_top #(
    parameter int DESIGN      = 0,
    parameter int WA          = 8,
    parameter int WB          = 8,     // ignored for DESIGN 0 (= WA)
    parameter bit A_SIGNED    = 1'b0,
    parameter bit B_SIGNED    = 1'b0,  // ignored for DESIGN 0 (= A_SIGNED)
    parameter int ARCH        = 1,
    parameter bit AUTO_SWAP   = 1'b1,
    parameter int COMB_CYCLES = 1,
    parameter bit PROBE       = 1'b0
) (
    input  logic       CLOCK_50,
    input  logic [1:0] KEY,
    output logic [7:0] LED
);
    import bench_pkg::*;

    // effective operand description
    localparam int EWB      = (DESIGN == 0) ? WA : WB;
    localparam bit EB_SIGN  = (DESIGN == 0) ? A_SIGNED : B_SIGNED;
    localparam int WP       = WA + EWB;
    localparam int OPW      = (WA > EWB) ? WA : EWB;   // bench operand width
    localparam int RESW     = PROBE ? WP + 1 : WP;      // probe adds the reference bit
    // VARIANT: [7:4] design, [3:2] arch, [1] auto-swap, [0] probe build
    localparam logic [7:0] VARIANT = {4'(DESIGN), 2'(ARCH), AUTO_SWAP, PROBE};

    logic clk;
    assign clk = CLOCK_50;

    // ------------------------------------------------------------- reset
    logic rst, dut_rst;
    reset_sync u_rst (.clk(clk), .rst_n_async(KEY[0]), .rst(rst));

    // ---------------------------------------------------------- PC link
    logic        bus_we, bus_re, bus_rvalid;
    logic [15:0] bus_addr;
    logic [31:0] bus_wdata, bus_rdata, bench_rdata, probe_rdata;

    // bench and probe answer with the same read timing; the one not addressed returns 0
    assign bus_rdata = bench_rdata | probe_rdata;

    vjtag_bridge u_link (
        .clk(clk), .rst(rst),
        .bus_we(bus_we), .bus_re(bus_re), .bus_addr(bus_addr), .bus_wdata(bus_wdata),
        .bus_rdata(bus_rdata), .bus_rvalid(bus_rvalid)
    );

    // ------------------------------------------------------------- bench
    logic           in_valid, in_ready, out_valid, out_ready;
    logic [OPW-1:0] bench_a, bench_b;
    logic [RESW-1:0] res;
    logic           busy, done, error;

    bench_core #(
        .OPW(OPW), .RESW(RESW), .VEC_AW(8), .CLK_HZ(50_000_000),
        .DUT_CODE(DUT_MULTIPLIER), .VARIANT(VARIANT),
        .DUT_SIGNED(A_SIGNED), .DUT_WIDTH(WA),
        .DUT_SIGNED_B(EB_SIGN), .DUT_WIDTH_B(EWB),
        .DUT_PARAM(PROBE ? 8'd0 : 8'(COMB_CYCLES))
    ) u_bench (
        .clk(clk), .rst(rst),
        .bus_we(bus_we), .bus_re(bus_re), .bus_addr(bus_addr), .bus_wdata(bus_wdata),
        .bus_rdata(bench_rdata), .bus_rvalid(bus_rvalid),
        .dut_rst(dut_rst), .dut_in_valid(in_valid), .dut_in_ready(in_ready),
        .dut_a(bench_a), .dut_b(bench_b),
        .dut_out_valid(out_valid), .dut_out_ready(out_ready), .dut_res(res),
        .busy(busy), .done(done), .error(error)
    );

    // --------------------------- handshake (normal) or delay probe (PROBE)
    logic [WA-1:0]  core_a;
    logic [EWB-1:0] core_b;
    logic [WP-1:0]  core_p;

    generate
        if (!PROBE) begin : g_hs
            comb_handshake #(
                .WA(WA), .WB(EWB), .WP(WP), .COMB_CYCLES(COMB_CYCLES)
            ) u_hs (
                .clk(clk), .rst(rst | dut_rst),
                .in_valid(in_valid), .in_ready(in_ready),
                .a(bench_a[WA-1:0]), .b(bench_b[EWB-1:0]),
                .out_valid(out_valid), .out_ready(out_ready), .p(res),
                .core_a(core_a), .core_b(core_b), .core_p(core_p)
            );
            assign probe_rdata = 32'd0;
        end else begin : g_probe
            logic       clk_launch, clk_cap, pll_locked, phasestep, phaseupdown, phasedone;
            logic [2:0] phasecounterselect;

            pll_dynphase u_dpll (
                .inclk(CLOCK_50), .areset(~KEY[0]),
                .clk_launch(clk_launch), .clk_cap(clk_cap), .locked(pll_locked),
                .phasecounterselect(phasecounterselect), .phaseupdown(phaseupdown),
                .phasestep(phasestep), .phasedone(phasedone)
            );

            comb_delay_probe #(
                .WA(WA), .WB(EWB), .WP(WP)
            ) u_probe (
                .clk(clk), .rst(rst | dut_rst),
                .in_valid(in_valid), .in_ready(in_ready),
                .a(bench_a[WA-1:0]), .b(bench_b[EWB-1:0]),
                .out_valid(out_valid), .out_ready(out_ready), .p(res),
                .core_a(core_a), .core_b(core_b), .core_p(core_p),
                .clk_launch(clk_launch), .clk_cap(clk_cap), .pll_locked(pll_locked),
                .phasecounterselect(phasecounterselect), .phaseupdown(phaseupdown),
                .phasestep(phasestep), .phasedone(phasedone),
                .bus_we(bus_we), .bus_re(bus_re), .bus_addr(bus_addr), .bus_wdata(bus_wdata),
                .probe_rdata(probe_rdata)
            );
        end
    endgenerate

    // --------------------------------------------- the design under test
    generate
        if (DESIGN == 0) begin : g_same
            mult_shift_add_comb #(
                .WIDTH(WA), .SIGNED(A_SIGNED), .ARCH(ARCH)
            ) u_mult (
                .a(core_a), .b(core_b), .p(core_p)
            );
        end else begin : g_mixed
            mult_shift_add_mixed #(
                .WA(WA), .WB(WB), .A_SIGNED(A_SIGNED), .B_SIGNED(B_SIGNED),
                .ARCH(ARCH), .AUTO_SWAP(AUTO_SWAP)
            ) u_mult (
                .a(core_a), .b(core_b), .p(core_p)
            );
        end
    endgenerate

    // -------------------------------------------------------------- LEDs
    logic [24:0] hb;
    logic        wr_toggle;
    always_ff @(posedge clk) begin
        hb <= hb + 1'b1;
        if (bus_we) wr_toggle <= ~wr_toggle;
    end
    assign LED = {PROBE ? 3'b111 : 3'(COMB_CYCLES), wr_toggle, error, done, busy, hb[24]};

endmodule
