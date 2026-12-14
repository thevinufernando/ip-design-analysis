// ============================================================================
// tree_multiplier.sv  -  top level of the ANALYSIS revision
// ----------------------------------------------------------------------------
// input registers -> combinational tree multiplier -> output register, data
// ports VIRTUAL_PIN: the Timing Analyzer reports the register-to-register Fmax
// of the tree itself (same method as the other multiplier projects).
// ============================================================================
module tree_multiplier #(
    parameter int WA       = 32,
    parameter int WB       = 32,
    parameter bit A_SIGNED = 1'b0,
    parameter bit B_SIGNED = 1'b0,
    parameter int TREE     = 0
) (
    input  logic             clk,
    input  logic [WA-1:0]    a,
    input  logic [WB-1:0]    b,
    output logic [WA+WB-1:0] p
);

    logic [WA-1:0]    a_q;
    logic [WB-1:0]    b_q;
    logic [WA+WB-1:0] p_comb;

    always_ff @(posedge clk) begin
        a_q <= a;
        b_q <= b;
        p   <= p_comb;
    end

    tree_mult #(
        .WA(WA), .WB(WB), .A_SIGNED(A_SIGNED), .B_SIGNED(B_SIGNED), .TREE(TREE)
    ) u_mult (
        .a(a_q), .b(b_q), .p(p_comb)
    );

endmodule
