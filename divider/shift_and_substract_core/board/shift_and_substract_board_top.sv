// ============================================================================
// shift_and_substract_board_top.sv  -  BOARD revision top level (DE0-Nano)
// ----------------------------------------------------------------------------
//   USB-Blaster --JTAG--> vjtag_bridge --bus--> bench_core --handshake-->
//   comb_handshake --> combinational shift-and-subtract divider
//
// The shared bench (common/rtl/bench) was written for two operands and one
// result. The divider fits it unchanged:
//   operand A = dividend (WN bits), operand B = divisor (WD bits)
//   result    = {remainder, quotient}  (WD + WN bits, quotient in the low bits)
// The bench reports DUT_DIVIDER, so the host (common/host/bench.py) checks
// every result with the division golden model (RISC-V / C rules).
//
// Parameters (set per build by common/scripts/build_board.py, scripts/board.json):
//   WN, WD, SIGNED, ARCH  as in div_shift_sub
//   COMB_CYCLES clock periods given to the combinational divider (multicycle
//               path, written to constraints/generated/board_params.sdc by
//               build_board.py)
//   PROBE       0 = normal bench (comb_handshake)
//               1 = delay measurement: comb_delay_probe + pll_dynphase
//                   (common/host/delay_sweep.py); result = {ref_ok, r, q}
// Instance names u_hs / u_dpll are referenced by the generated constraints.
//
// LEDs: [0] heartbeat  [1] busy  [2] done  [3] error
//       [4] toggles on every host bus write (link activity)  [7:5] COMB_CYCLES
// KEY[0]: reset (active low)
// ============================================================================
module shift_and_substract_board_top #(
    parameter int WN          = 8,
    parameter int WD          = 8,
    parameter bit SIGNED      = 1'b0,
    parameter int ARCH        = 1,
    parameter int COMB_CYCLES = 1,
    parameter bit PROBE       = 1'b0
) (
    input  logic       CLOCK_50,
    input  logic [1:0] KEY,
    output logic [7:0] LED
);
    import bench_pkg::*;

    localparam int WP   = WN + WD;                   // {r, q}
    localparam int OPW  = (WN > WD) ? WN : WD;        // bench operand width
    localparam int RESW = PROBE ? WP + 1 : WP;        // probe adds the reference bit
    // VARIANT: [7:4] design (0 = combinational shift-and-subtract), [3:2] arch, [0] probe
    localparam logic [7:0] VARIANT = {4'd0, 2'(ARCH), 1'b0, PROBE};

    logic clk;
    assign clk = CLOCK_50;

    // ------------------------------------------------------------- reset
    logic rst, dut_rst;
    reset_sync u_rst (.clk(clk), .rst_n_async(KEY[0]), .rst(rst));

    // ---------------------------------------------------------- PC link
    logic        bus_we, bus_re, bus_rvalid;
    logic [15:0] bus_addr;
    logic [31:0] bus_wdata, bus_rdata, bench_rdata, probe_rdata;

    assign bus_rdata = bench_rdata | probe_rdata;

    vjtag_bridge u_link (
        .clk(clk), .rst(rst),
        .bus_we(bus_we), .bus_re(bus_re), .bus_addr(bus_addr), .bus_wdata(bus_wdata),
        .bus_rdata(bus_rdata), .bus_rvalid(bus_rvalid)
    );

    // ------------------------------------------------------------- bench
    logic            in_valid, in_ready, out_valid, out_ready;
    logic [OPW-1:0]  bench_a, bench_b;
    logic [RESW-1:0] res;
    logic            busy, done, error;

    bench_core #(
        .OPW(OPW), .RESW(RESW), .VEC_AW(8), .CLK_HZ(50_000_000),
        .DUT_CODE(DUT_DIVIDER), .VARIANT(VARIANT),
        .DUT_SIGNED(SIGNED), .DUT_WIDTH(WN),
        .DUT_SIGNED_B(SIGNED), .DUT_WIDTH_B(WD),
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
    logic [WN-1:0] core_a;
    logic [WD-1:0] core_b;
    logic [WP-1:0] core_p;

    generate
        if (!PROBE) begin : g_hs
            comb_handshake #(
                .WA(WN), .WB(WD), .WP(WP), .COMB_CYCLES(COMB_CYCLES)
            ) u_hs (
                .clk(clk), .rst(rst | dut_rst),
                .in_valid(in_valid), .in_ready(in_ready),
                .a(bench_a[WN-1:0]), .b(bench_b[WD-1:0]),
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
                .WA(WN), .WB(WD), .WP(WP)
            ) u_probe (
                .clk(clk), .rst(rst | dut_rst),
                .in_valid(in_valid), .in_ready(in_ready),
                .a(bench_a[WN-1:0]), .b(bench_b[WD-1:0]),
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
    logic [WN-1:0] q;
    logic [WD-1:0] r;

    div_shift_sub #(
        .WN(WN), .WD(WD), .SIGNED(SIGNED), .ARCH(ARCH)
    ) u_div (
        .a(core_a), .b(core_b), .q(q), .r(r)
    );

    assign core_p = {r, q};

    // -------------------------------------------------------------- LEDs
    logic [24:0] hb;
    logic        wr_toggle;
    always_ff @(posedge clk) begin
        hb <= hb + 1'b1;
        if (bus_we) wr_toggle <= ~wr_toggle;
    end
    assign LED = {PROBE ? 3'b111 : 3'(COMB_CYCLES), wr_toggle, error, done, busy, hb[24]};

endmodule
