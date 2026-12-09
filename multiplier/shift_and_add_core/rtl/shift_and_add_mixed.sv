// ============================================================================
// shift_and_add_mixed.sv  -  top level of the "shift_and_add_mixed" ANALYSIS
//                            revision (mixed-width multiplier)
// ----------------------------------------------------------------------------
// Same measurement idea as shift_and_add_core.sv: input registers ->
// combinational multiplier -> output register, data ports VIRTUAL_PIN, so
// the Timing Analyzer reports a clean register-to-register Fmax.
// ============================================================================
module shift_and_add_mixed #(
    parameter int WA        = 32,
    parameter int WB        = 8,
    parameter bit A_SIGNED  = 1'b0,
    parameter bit B_SIGNED  = 1'b0,
    parameter int ARCH      = 1,
    parameter bit AUTO_SWAP = 1'b1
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

    mult_shift_add_mixed #(
        .WA(WA), .WB(WB), .A_SIGNED(A_SIGNED), .B_SIGNED(B_SIGNED),
        .ARCH(ARCH), .AUTO_SWAP(AUTO_SWAP)
    ) u_mult (
        .a(a_q),
        .b(b_q),
        .p(p_comb)
    );

endmodule
