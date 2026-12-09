// ============================================================================
// mult_shift_add_mixed.sv  -  mixed-width combinational shift-and-add multiplier
// ----------------------------------------------------------------------------
//     p[WA+WB-1:0] = a[WA-1:0] x b[WB-1:0]      (WA, WB in 8/16/32/64/128)
//
// Separate design from the same-width mult_shift_add_comb (left unchanged).
//
// Which operand is the MULTIPLIER matters in shift-and-add:
//   - one adder stage per multiplier bit, stages are chained in series
//     -> critical path grows with the multiplier width
//   - area ~ WA*WB either way
// With AUTO_SWAP = 1 the NARROWER operand is used as the multiplier
// (multiplication is commutative, so the result is identical); with
// AUTO_SWAP = 0, b is always the multiplier.  The Quartus sweep compares both.
//
// A_SIGNED / B_SIGNED select two's complement per operand (all four
// combinations: UxU, SxS, SxU, UxS).
// ============================================================================
module mult_shift_add_mixed #(
    parameter int WA        = 32,
    parameter int WB        = 8,
    parameter bit A_SIGNED  = 1'b0,
    parameter bit B_SIGNED  = 1'b0,
    parameter int ARCH      = 1,     // 0: LSHIFT, 1: RSHIFT (see core)
    parameter bit AUTO_SWAP = 1'b1   // 1: narrower operand becomes the multiplier
) (
    input  logic [WA-1:0]    a,
    input  logic [WB-1:0]    b,
    output logic [WA+WB-1:0] p
);

    // b is the multiplier unless swapping makes a (the narrower one) it
    localparam bit SWAP = AUTO_SWAP && (WA < WB);

    generate
    if (SWAP) begin : g_swapped
        // multiplicand = b, multiplier = a  ->  WA adder stages
        mult_shift_add_mixed_core #(
            .WM(WB), .WQ(WA), .M_SIGNED(B_SIGNED), .Q_SIGNED(A_SIGNED), .ARCH(ARCH)
        ) u_core (
            .m(b), .q(a), .p(p)
        );
    end else begin : g_direct
        // multiplicand = a, multiplier = b  ->  WB adder stages
        mult_shift_add_mixed_core #(
            .WM(WA), .WQ(WB), .M_SIGNED(A_SIGNED), .Q_SIGNED(B_SIGNED), .ARCH(ARCH)
        ) u_core (
            .m(a), .q(b), .p(p)
        );
    end
    endgenerate

endmodule
