// ============================================================================
// array_mult.sv  -  array multiplier with mixed operand widths
// ----------------------------------------------------------------------------
//     p[WA+WB-1:0] = a[WA-1:0] x b[WB-1:0]      (WA, WB in 8/16/32/64/128)
//
// The array has one full-adder row per MULTIPLIER bit, so the number of rows
// (and the length of the carry-save part of the critical path) is the
// multiplier width.  With AUTO_SWAP = 1 the narrower operand becomes the
// multiplier (the product is identical - multiplication is commutative).
// A_SIGNED / B_SIGNED select two's complement per operand (Baugh-Wooley).
// ============================================================================
module array_mult #(
    parameter int WA          = 32,
    parameter int WB          = 32,
    parameter bit A_SIGNED    = 1'b0,
    parameter bit B_SIGNED    = 1'b0,
    parameter int FINAL_ADDER = 0,     // 0 carry chain, 1 LUT ripple-carry
    parameter bit AUTO_SWAP   = 1'b1
) (
    input  logic [WA-1:0]    a,
    input  logic [WB-1:0]    b,
    output logic [WA+WB-1:0] p
);

    localparam bit SWAP = AUTO_SWAP && (WA < WB);

    generate
        if (SWAP) begin : g_swapped
            array_mult_core #(.WM(WB), .WQ(WA), .M_SIGNED(B_SIGNED), .Q_SIGNED(A_SIGNED),
                              .FINAL_ADDER(FINAL_ADDER)) u_core (.m(b), .q(a), .p(p));
        end else begin : g_direct
            array_mult_core #(.WM(WA), .WQ(WB), .M_SIGNED(A_SIGNED), .Q_SIGNED(B_SIGNED),
                              .FINAL_ADDER(FINAL_ADDER)) u_core (.m(a), .q(b), .p(p));
        end
    endgenerate

endmodule
  