// ============================================================================
// seq_div.sv  -  sequential divider family: variant select + signed wrapper
// ----------------------------------------------------------------------------
//     q[WN-1:0] = a / b ,   r[WD-1:0] = a % b
//     a: dividend, WN bits     b: divisor, WD bits     (WN, WD = 8 ... 128)
//
// VARIANT  core                    cycles per division (L = II)
//   1      seq_div_restoring       WN + 1
//   2      seq_div_nonrestoring    WN + 2   (extra cycle: remainder correction)
//   3      seq_div_radix           ceil(WN / BITS_PER_CYCLE) + 2
//
// SIGNED applies to both operands (C / RISC-V DIV vs DIVU), with the same
// rules as the combinational divider (divider/shift_and_substract_core):
// quotient truncated toward zero, remainder with the dividend's sign,
// b = 0 -> q = all ones, r = dividend (low WD bits); MIN / -1 -> q = MIN, r = 0.
//
// Signed = sign-magnitude around the unsigned core, without extra cycles:
//   * on accept, the core loads |a| and |b|; the signs are registered here
//   * the outputs are the core's registers, negated when needed
// Each conditional negation is (x ^ {W{neg}}) + neg: one adder with a
// carry-in. Signs are captured on in_valid & in_ready, so q and r stay stable
// while out_valid waits for out_ready. For SIGNED = 0 all of this is constant
// and disappears in synthesis.
//
// Standard handshake: in_valid/in_ready + a, b -> out_valid/out_ready + q, r.
// ============================================================================
module seq_div #(
    parameter int WN             = 32,
    parameter int WD             = 32,
    parameter bit SIGNED         = 1'b0,
    parameter int VARIANT        = 1,     // 1 restoring, 2 non-restoring, 3 radix 2^k
    parameter int BITS_PER_CYCLE = 2      // VARIANT 3 only (1, 2, 4, 8)
) (
    input  logic          clk,
    input  logic          rst,
    input  logic          in_valid,
    output logic          in_ready,
    input  logic [WN-1:0] a,
    input  logic [WD-1:0] b,
    output logic          out_valid,
    input  logic          out_ready,
    output logic [WN-1:0] q,
    output logic [WD-1:0] r
);

    // ---- operand magnitudes (combinational, loaded by the core on accept) ----
    logic          a_neg, b_neg;
    logic [WN-1:0] a_mag, qu;
    logic [WD-1:0] b_mag, ru;

    assign a_neg = SIGNED & a[WN-1];
    assign b_neg = SIGNED & b[WD-1];
    assign a_mag = (a ^ {WN{a_neg}}) + WN'(a_neg);
    assign b_mag = (b ^ {WD{b_neg}}) + WD'(b_neg);

    // ---- result signs, registered when the operation is accepted --------------
    // quotient negative when the signs differ (never for b = 0: RISC-V wants -1),
    // remainder takes the dividend's sign
    logic q_neg, r_neg;
    always_ff @(posedge clk) begin
        if (in_valid && in_ready) begin
            q_neg <= (a_neg ^ b_neg) & (b != '0);
            r_neg <= a_neg;
        end
    end

    // ---- unsigned core -------------------------------------------------------
    generate
        if (VARIANT == 1) begin : g_restoring
            seq_div_restoring #(.WN(WN), .WD(WD)) u_core (
                .clk(clk), .rst(rst), .in_valid(in_valid), .in_ready(in_ready),
                .n(a_mag), .d(b_mag),
                .out_valid(out_valid), .out_ready(out_ready), .q(qu), .r(ru)
            );
        end else if (VARIANT == 2) begin : g_nonrestoring
            seq_div_nonrestoring #(.WN(WN), .WD(WD)) u_core (
                .clk(clk), .rst(rst), .in_valid(in_valid), .in_ready(in_ready),
                .n(a_mag), .d(b_mag),
                .out_valid(out_valid), .out_ready(out_ready), .q(qu), .r(ru)
            );
        end else begin : g_radix
            seq_div_radix #(.WN(WN), .WD(WD), .K(BITS_PER_CYCLE)) u_core (
                .clk(clk), .rst(rst), .in_valid(in_valid), .in_ready(in_ready),
                .n(a_mag), .d(b_mag),
                .out_valid(out_valid), .out_ready(out_ready), .q(qu), .r(ru)
            );
        end
    endgenerate

    // ---- signed results --------------------------------------------------------
    assign q = (qu ^ {WN{SIGNED & q_neg}}) + WN'(SIGNED & q_neg);
    assign r = (ru ^ {WD{SIGNED & r_neg}}) + WD'(SIGNED & r_neg);

endmodule
