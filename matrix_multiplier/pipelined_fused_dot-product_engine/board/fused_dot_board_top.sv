// ============================================================================
// fused_dot_board_top.sv  -  BOARD revision top level (DE0-Nano)
// ----------------------------------------------------------------------------
//   USB-Blaster --JTAG--> vjtag_bridge --bus--> bench_core --handshake-->
//   fused_dot_mm (pipelined fused dot-product engine)
//
// Same interface as the systolic array. The unmodified bench streams VECTORS; one vector
// is one k-slice (column k of A in operand A, row k of B in operand B) and one
// result is one row of C, so a burst of M*N vectors multiplies M matrix pairs
// back to back (common/host/bench.py, matrix mode for DUT_MATMUL):
//   OPW  = N*W   <= 112 bits  (bench limit 128)
//   RESW = N*CW  <= 245 bits  (bench limit 256), CW = 2W + clog2(N)
// Every path is an ordinary single-cycle path at the 50 MHz board clock.
//
// Reported to the host:
//   DUT_INFO  code DUT_MATMUL, variant 0x02 (fused dot-product engine), A signed, W
//   DUT_INFO2 B signed, W, DUT_PARAM = N
// LEDs: [0] heartbeat [1] busy [2] done [3] error [4] bus-write toggle
// ============================================================================
module fused_dot_board_top #(
    parameter int N      = 3,
    parameter int W      = 8,
    parameter bit SIGNED = 1'b0,
    parameter int P      = 3
) (
    input  logic       CLOCK_50,
    input  logic [1:0] KEY,
    output logic [7:0] LED
);
    import bench_pkg::*;

    localparam int CW   = 2*W + $clog2(N);
    localparam int OPW  = N * W;
    localparam int RESW = N * CW;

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
    logic            in_valid, in_ready, out_valid, out_ready;
    logic [OPW-1:0]  slice_a, slice_b;
    logic [RESW-1:0] row_c;
    logic            busy, done, error;

    bench_core #(
        .OPW(OPW), .RESW(RESW), .VEC_AW(8), .CLK_HZ(50_000_000),
        .DUT_CODE(DUT_MATMUL), .VARIANT(8'h02),
        .DUT_SIGNED(SIGNED), .DUT_WIDTH(W),
        .DUT_SIGNED_B(SIGNED), .DUT_WIDTH_B(W),
        .DUT_PARAM(8'(N))
    ) u_bench (
        .clk(clk), .rst(rst),
        .bus_we(bus_we), .bus_re(bus_re), .bus_addr(bus_addr), .bus_wdata(bus_wdata),
        .bus_rdata(bus_rdata), .bus_rvalid(bus_rvalid),
        .dut_rst(dut_rst), .dut_in_valid(in_valid), .dut_in_ready(in_ready),
        .dut_a(slice_a), .dut_b(slice_b),
        .dut_out_valid(out_valid), .dut_out_ready(out_ready), .dut_res(row_c),
        .busy(busy), .done(done), .error(error)
    );

    // --------------------------------------------- the design under test
    fused_dot_mm #(.N(N), .W(W), .SIGNED(SIGNED), .P(P)) u_mm (
        .clk(clk), .rst(rst | dut_rst),
        .in_valid(in_valid), .in_ready(in_ready), .in_a(slice_a), .in_b(slice_b),
        .out_valid(out_valid), .out_ready(out_ready), .out_c(row_c)
    );

    // -------------------------------------------------------------- LEDs
    logic [24:0] hb;
    logic        wr_toggle;
    always_ff @(posedge clk) begin
        hb <= hb + 1'b1;
        if (bus_we) wr_toggle <= ~wr_toggle;
    end
    assign LED = {3'b000, wr_toggle, error, done, busy, hb[24]};

endmodule
