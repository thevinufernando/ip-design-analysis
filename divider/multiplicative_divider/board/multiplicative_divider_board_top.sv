// ============================================================================
// multiplicative_divider_board_top.sv  -  BOARD revision top level (DE0-Nano)
// ----------------------------------------------------------------------------
//   USB-Blaster --JTAG--> vjtag_bridge --bus--> bench_core --handshake-->
//   mdiv (Newton-Raphson / Goldschmidt, Dadda tree or sequential multiplier)
//
// The multiplicative dividers implement the standard handshake themselves, so
// they connect to the bench directly (no comb_handshake / multicycle path): every
// path is a normal single-cycle path at the 50 MHz board clock.
// Operand A = dividend (WN), B = divisor (WD), result = {r, q} (q in the low bits).
//
// Reported to the host:
//   DUT_INFO  code DUT_DIVIDER, variant byte = {4'd3 (multiplicative), 2'b0, ALGO, MULT_ARCH}
//   DUT_INFO2 DUT_PARAM = 0 (latency depends on the data; measured by the bench)
// LEDs: [0] heartbeat [1] busy [2] done [3] error [4] bus-write toggle [6:5] {ALGO, MULT_ARCH}
// ============================================================================
module multiplicative_divider_board_top #(
    parameter int WN             = 32,
    parameter int WD             = 32,
    parameter bit SIGNED         = 1'b0,
    parameter int ALGO           = 0,
    parameter int MULT_ARCH      = 0
) (
    input  logic       CLOCK_50,
    input  logic [1:0] KEY,
    output logic [7:0] LED
);
    import bench_pkg::*;

    localparam int WP  = WN + WD;
    localparam int OPW = (WN > WD) ? WN : WD;
    localparam logic [7:0] VARIANT_CODE = {4'd3, 2'b00, 1'(ALGO), 1'(MULT_ARCH)};

    logic clk;
    assign clk = CLOCK_50;

    logic rst, dut_rst;
    reset_sync u_rst (.clk(clk), .rst_n_async(KEY[0]), .rst(rst));

    // ---------------------------------------------------------- PC link
    logic        bus_we, bus_re, bus_rvalid;
    logic [15:0] bus_addr;
    logic [31:0] bus_wdata, bus_rdata;

    vjtag_bridge u_link (
        .clk(clk), .rst(rst),
        .bus_we(bus_we), .bus_re(bus_re), .bus_addr(bus_addr), .bus_wdata(bus_wdata),
        .bus_rdata(bus_rdata), .bus_rvalid(bus_rvalid)
    );

    // ------------------------------------------------------------- bench
    logic           in_valid, in_ready, out_valid, out_ready;
    logic [OPW-1:0] bench_a, bench_b;
    logic [WP-1:0]  res;
    logic           busy, done, error;

    bench_core #(
        .OPW(OPW), .RESW(WP), .VEC_AW(8), .CLK_HZ(50_000_000),
        .DUT_CODE(DUT_DIVIDER), .VARIANT(VARIANT_CODE),
        .DUT_SIGNED(SIGNED), .DUT_WIDTH(WN),
        .DUT_SIGNED_B(SIGNED), .DUT_WIDTH_B(WD),
        .DUT_PARAM(8'd0)
    ) u_bench (
        .clk(clk), .rst(rst),
        .bus_we(bus_we), .bus_re(bus_re), .bus_addr(bus_addr), .bus_wdata(bus_wdata),
        .bus_rdata(bus_rdata), .bus_rvalid(bus_rvalid),
        .dut_rst(dut_rst), .dut_in_valid(in_valid), .dut_in_ready(in_ready),
        .dut_a(bench_a), .dut_b(bench_b),
        .dut_out_valid(out_valid), .dut_out_ready(out_ready), .dut_res(res),
        .busy(busy), .done(done), .error(error)
    );

    // --------------------------------------------- the design under test
    logic [WN-1:0] q;
    logic [WD-1:0] r;

    mdiv #(
        .WN(WN), .WD(WD), .SIGNED(SIGNED), .ALGO(ALGO), .MULT_ARCH(MULT_ARCH)
    ) u_div (
        .clk(clk), .rst(rst | dut_rst),
        .in_valid(in_valid), .in_ready(in_ready),
        .a(bench_a[WN-1:0]), .b(bench_b[WD-1:0]),
        .out_valid(out_valid), .out_ready(out_ready), .q(q), .r(r)
    );

    assign res = {r, q};

    // -------------------------------------------------------------- LEDs
    logic [24:0] hb;
    logic        wr_toggle;
    always_ff @(posedge clk) begin
        hb <= hb + 1'b1;
        if (bus_we) wr_toggle <= ~wr_toggle;
    end
    assign LED = {1'b0, 1'(ALGO), 1'(MULT_ARCH), wr_toggle, error, done, busy, hb[24]};

endmodule
