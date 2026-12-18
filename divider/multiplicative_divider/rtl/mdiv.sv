// ============================================================================
// mdiv.sv  -  multiplicative divider family: algorithm select + signed wrapper
// ----------------------------------------------------------------------------
//     q[WN-1:0] = a / b ,   r[WD-1:0] = a % b
//     a: dividend, WN bits     b: divisor, WD bits     (WN, WD = 8 ... 128)
//
// ALGO       core       multiplier units
//   0        mdiv_nr    1 (Newton-Raphson: X <- X*(2 - D*X), dependent products)
//   1        mdiv_gs    2 (Goldschmidt: N*F and D*F in parallel)
// MULT_ARCH  0 = Dadda tree (reused tree_mult), 1 = sequential radix-16
//            (reused sequential_multiplier)
//
// SIGNED applies to both operands, with the RISC-V / C rules of all dividers:
// quotient truncated toward zero, remainder with the dividend's sign,
// b = 0 -> q = all ones, r = dividend (low WD bits); MIN / -1 -> q = MIN, r = 0.
// Signed = sign-magnitude around the unsigned core (as in the sequential
// dividers): |a| and |b| are loaded on accept, the result signs are registered
// then, and the outputs are the core's registers negated when needed (no extra
// cycles).
//
// Standard handshake: in_valid/in_ready + a, b -> out_valid/out_ready + q, r.
// ============================================================================
module mdiv #(
    parameter int WN        = 32,
    parameter int WD        = 32,
    parameter bit SIGNED    = 1'b0,
    parameter int ALGO      = 0,      // 0 Newton-Raphson, 1 Goldschmidt
    parameter int MULT_ARCH = 0       // 0 Dadda tree, 1 sequential radix-16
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
        if (ALGO == 0) begin : g_nr
            mdiv_nr #(.WN(WN), .WD(WD), .MULT_ARCH(MULT_ARCH)) u_core (
                .clk(clk), .rst(rst), .in_valid(in_valid), .in_ready(in_ready),
                .n(a_mag), .d(b_mag),
                .out_valid(out_valid), .out_ready(out_ready), .q(qu), .r(ru)
            );
        end else begin : g_gs
            mdiv_gs #(.WN(WN), .WD(WD), .MULT_ARCH(MULT_ARCH)) u_core (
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
