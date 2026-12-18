// ============================================================================
// div_shift_sub.sv  -  combinational shift-and-subtract divider, mixed widths,
//                      signed or unsigned (RISC-V / C semantics)
// ----------------------------------------------------------------------------
//     q[WN-1:0] = a / b ,   r[WD-1:0] = a % b
//     a: dividend, WN bits     b: divisor, WD bits     (WN, WD = 8 ... 128)
//
// SIGNED applies to BOTH operands (like C, where both operands of '/' have
// the same type, and like RISC-V DIV/DIVU). Mixing a signed dividend with an
// unsigned divisor (or the reverse) is not offered: the quotient or the
// remainder could then need one extra bit.
//
// Results follow C and the RISC-V M extension:
//   * the quotient is truncated toward zero         (-7 / 2 = -3)
//   * the remainder has the sign of the dividend    (-7 % 2 = -1)
//   * divide by zero : q = all ones (-1 / 2^WN-1), r = dividend (its low WD
//                      bits when WN > WD)
//   * overflow, MIN / -1 (signed): q = MIN, r = 0
//
// Signed division uses sign-magnitude around the unsigned core:
//     |a| / |b|  ->  qu, ru   then   q = +/-qu ,  r = +/-ru
// Each conditional negation is written as  (x ^ {W{neg}}) + neg  : one adder
// with a carry-in (invert and add one), not a subtractor plus a multiplexer.
// For SIGNED = 0 the neg signals are constant 0 and synthesis removes them.
// Special cases fall out without extra logic, except one:
//   * MIN / -1 : |MIN| = 2^(WN-1) is still representable as an UNSIGNED WN-bit
//     number, qu = 2^(WN-1) and both signs are negative -> q = MIN, r = 0.
//   * b = 0    : the core gives qu = all ones; that must NOT be negated (the
//     RISC-V result is -1, not +1), hence the b_zero term on q_neg.
// ============================================================================
module div_shift_sub #(
    parameter int WN     = 32,
    parameter int WD     = 32,
    parameter bit SIGNED = 1'b0,
    parameter int ARCH   = 1          // see div_shift_sub_core
) (
    input  logic [WN-1:0] a,          // dividend
    input  logic [WD-1:0] b,          // divisor
    output logic [WN-1:0] q,          // quotient
    output logic [WD-1:0] r           // remainder
);

    // ---- operand signs and magnitudes -------------------------------------
    logic          a_neg, b_neg, b_zero, q_neg;
    logic [WN-1:0] a_mag, qu;
    logic [WD-1:0] b_mag, ru;

    assign a_neg  = SIGNED & a[WN-1];
    assign b_neg  = SIGNED & b[WD-1];
    assign b_zero = (b == '0);

    assign a_mag = (a ^ {WN{a_neg}}) + WN'(a_neg);     // |a|
    assign b_mag = (b ^ {WD{b_neg}}) + WD'(b_neg);     // |b|

    // ---- unsigned division of the magnitudes -------------------------------
    div_shift_sub_core #(
        .WN(WN), .WD(WD), .ARCH(ARCH)
    ) u_core (
        .n(a_mag), .d(b_mag), .q(qu), .r(ru)
    );

    // ---- signs of the results ------------------------------------------------
    // quotient negative when the operand signs differ (never for b = 0),
    // remainder takes the sign of the dividend
    assign q_neg = (a_neg ^ b_neg) & ~b_zero;

    assign q = (qu ^ {WN{q_neg}}) + WN'(q_neg);
    assign r = (ru ^ {WD{a_neg}}) + WD'(a_neg);

endmodule
