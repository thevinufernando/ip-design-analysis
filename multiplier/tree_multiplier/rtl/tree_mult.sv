// ============================================================================
// tree_mult.sv  -  Wallace / Dadda tree multiplier with mixed operand widths
// ----------------------------------------------------------------------------
//     p[WA+WB-1:0] = a[WA-1:0] x b[WB-1:0]      (WA, WB in 8/16/32/64/128)
//
// TREE = 0 Wallace, 1 Dadda.  A_SIGNED / B_SIGNED select two's complement per
// operand (Baugh-Wooley).  No operand swap: the dot diagram has the same
// column heights whichever operand is the multiplier.
// ============================================================================
module tree_mult #(
    parameter int WA       = 32,
    parameter int WB       = 32,
    parameter bit A_SIGNED = 1'b0,
    parameter bit B_SIGNED = 1'b0,
    parameter int TREE     = 0
) (
    input  logic [WA-1:0]    a,
    input  logic [WB-1:0]    b,
    output logic [WA+WB-1:0] p
);

    tree_mult_core #(
        .WM(WA), .WQ(WB), .M_SIGNED(A_SIGNED), .Q_SIGNED(B_SIGNED), .TREE(TREE)
    ) u_core (
        .m(a), .q(b), .p(p)
    );

endmodule
