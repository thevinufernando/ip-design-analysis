// ============================================================================
// sequential_board_top.sv  -  BOARD revision top level (DE0-Nano)
// ----------------------------------------------------------------------------
//   USB-Blaster --JTAG--> vjtag_bridge --bus--> bench_core --handshake-->
//   sequential_multiplier (v1 / v2 / radix 2^k)
//
// The sequential multipliers implement the standard handshake themselves, so
// they connect to the bench directly (no comb_handshake / multicycle path):
// every path is a normal single-cycle path at the 50 MHz board clock.
//
// Reported to the host:
//   DUT_INFO  variant byte = {VARIANT[3:0], log2(BITS_PER_CYCLE)[2:0], AUTO_SWAP}
//   DUT_INFO2 DUT_PARAM    = expected latency L (= II) in cycles
// LEDs: [0] heartbeat [1] busy [2] done [3] error [4] bus-write toggle [7:5] VARIANT
// ============================================================================
module sequential_board_top #(
    parameter int WA             = 32,
    parameter int WB             = 32,
    parameter bit A_SIGNED       = 1'b0,
    parameter bit B_SIGNED       = 1'b0,
    parameter int VARIANT        = 2,
    parameter int BITS_PER_CYCLE = 1,
    parameter bit AUTO_SWAP      = 1'b1
) (
    input  logic       CLOCK_50,
    input  logic [1:0] KEY,
    output logic [7:0] LED
);
    import bench_pkg::*;

    localparam int WP   = WA + WB;
    localparam int OPW  = (WA > WB) ? WA : WB;
    localparam int WQ   = (AUTO_SWAP && WA < WB) ? WA : WB;      // multiplier width
    localparam int KB   = (VARIANT == 3) ? BITS_PER_CYCLE : 1;
    localparam int LAT  = WQ / KB + 1;
    localparam logic [7:0] VARIANT_CODE = {4'(VARIANT), 3'($clog2(KB)), AUTO_SWAP};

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
        .DUT_CODE(DUT_MULTIPLIER), .VARIANT(VARIANT_CODE),
        .DUT_SIGNED(A_SIGNED), .DUT_WIDTH(WA),
        .DUT_SIGNED_B(B_SIGNED), .DUT_WIDTH_B(WB),
        .DUT_PARAM(8'(LAT))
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
    sequential_multiplier #(
        .WA(WA), .WB(WB), .A_SIGNED(A_SIGNED), .B_SIGNED(B_SIGNED),
        .VARIANT(VARIANT), .BITS_PER_CYCLE(BITS_PER_CYCLE), .AUTO_SWAP(AUTO_SWAP)
    ) u_mult (
        .clk(clk), .rst(rst | dut_rst),
        .in_valid(in_valid), .in_ready(in_ready),
        .a(bench_a[WA-1:0]), .b(bench_b[WB-1:0]),
        .out_valid(out_valid), .out_ready(out_ready), .p(res)
    );

    // -------------------------------------------------------------- LEDs
    logic [24:0] hb;
    logic        wr_toggle;
    always_ff @(posedge clk) begin
        hb <= hb + 1'b1;
        if (bus_we) wr_toggle <= ~wr_toggle;
    end
    assign LED = {3'(VARIANT), wr_toggle, error, done, busy, hb[24]};

endmodule
