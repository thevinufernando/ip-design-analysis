// ============================================================================
// sequential_multiplier.sv  -  top of the sequential shift-and-add family
// ----------------------------------------------------------------------------
//     p[WA+WB-1:0] = a[WA-1:0] x b[WB-1:0]    (WA, WB in 8/16/32/64/128)
//
// Selects one of three micro-architectures (VARIANT):
//   1  seq_mult_v1     textbook: shifting multiplicand, (WA+WB)-bit adder
//   2  seq_mult_v2     single (W+1)-bit adder, multiplier in the product register
//   3  seq_mult_radix  BITS_PER_CYCLE multiplier bits per cycle (radix 2^k)
//
// AUTO_SWAP = 1 makes the NARROWER operand the multiplier.  In a sequential
// multiplier the number of cycles equals (multiplier width / bits per cycle),
// so this directly cuts the latency (e.g. 128 x 8: 9 instead of 129 cycles).
//
// Standard handshake: in_valid/in_ready + a, b -> out_valid/out_ready + p.
// Latency L = initiation interval II = ceil(W_multiplier / bits per cycle) + 1.
//
// This module is also the top level of the ANALYSIS revision: every port but
// clk is a virtual pin there, and all paths of interest are register to
// register (operands are captured on accept, the product is a register).
// ============================================================================
module sequential_multiplier #(
    parameter int WA             = 32,
    parameter int WB             = 32,
    parameter bit A_SIGNED       = 1'b0,
    parameter bit B_SIGNED       = 1'b0,
    parameter int VARIANT        = 1,     // 1 textbook, 2 single adder, 3 radix 2^k
    parameter int BITS_PER_CYCLE = 2,     // VARIANT 3 only (1, 2, 4, 8)
    parameter bit AUTO_SWAP      = 1'b1
) (
    input  logic             clk,
    input  logic             rst,
    input  logic             in_valid,
    output logic             in_ready,
    input  logic [WA-1:0]    a,
    input  logic [WB-1:0]    b,
    output logic             out_valid,
    input  logic             out_ready,
    output logic [WA+WB-1:0] p
);

    localparam bit SWAP = AUTO_SWAP && (WA < WB);
    localparam int WM   = SWAP ? WB : WA;           // multiplicand width
    localparam int WQ   = SWAP ? WA : WB;           // multiplier width
    localparam bit MS   = SWAP ? B_SIGNED : A_SIGNED;
    localparam bit QS   = SWAP ? A_SIGNED : B_SIGNED;

    logic [WM-1:0] m;
    logic [WQ-1:0] q;

    generate
        if (SWAP) begin : g_swap
            assign m = b;
            assign q = a;
        end else begin : g_direct
            assign m = a;
            assign q = b;
        end

        if (VARIANT == 1) begin : g_v1
            seq_mult_v1 #(.WM(WM), .WQ(WQ), .M_SIGNED(MS), .Q_SIGNED(QS)) u_mult (
                .clk(clk), .rst(rst), .in_valid(in_valid), .in_ready(in_ready), .m(m), .q(q),
                .out_valid(out_valid), .out_ready(out_ready), .p(p)
            );
        end else if (VARIANT == 2) begin : g_v2
            seq_mult_v2 #(.WM(WM), .WQ(WQ), .M_SIGNED(MS), .Q_SIGNED(QS)) u_mult (
                .clk(clk), .rst(rst), .in_valid(in_valid), .in_ready(in_ready), .m(m), .q(q),
                .out_valid(out_valid), .out_ready(out_ready), .p(p)
            );
        end else begin : g_radix
            seq_mult_radix #(.WM(WM), .WQ(WQ), .M_SIGNED(MS), .Q_SIGNED(QS),
                             .K(BITS_PER_CYCLE)) u_mult (
                .clk(clk), .rst(rst), .in_valid(in_valid), .in_ready(in_ready), .m(m), .q(q),
                .out_valid(out_valid), .out_ready(out_ready), .p(p)
            );
        end
    endgenerate

endmodule
