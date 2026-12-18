// ============================================================================
// shift_and_substract_core.sv  -  top level of the ANALYSIS revision
// ----------------------------------------------------------------------------
// Input registers -> combinational divider -> output registers, so the
// Timing Analyzer reports a clean register-to-register Fmax for the divider
// alone. Data ports are VIRTUAL_PIN (setup_project.tcl): 128/128-bit operands
// would need far more pins than the package has.
// (Project/folder name spelled as created: shift_and_substract_core.)
// ============================================================================
module shift_and_substract_core #(
    parameter int WN     = 32,
    parameter int WD     = 32,
    parameter bit SIGNED = 1'b0,
    parameter int ARCH   = 1
) (
    input  logic          clk,
    input  logic [WN-1:0] a,
    input  logic [WD-1:0] b,
    output logic [WN-1:0] q,
    output logic [WD-1:0] r
);

    logic [WN-1:0] a_q, q_comb;
    logic [WD-1:0] b_q, r_comb;

    always_ff @(posedge clk) begin
        a_q <= a;
        b_q <= b;
        q   <= q_comb;
        r   <= r_comb;
    end

    div_shift_sub #(
        .WN(WN), .WD(WD), .SIGNED(SIGNED), .ARCH(ARCH)
    ) u_div (
        .a(a_q), .b(b_q), .q(q_comb), .r(r_comb)
    );

endmodule
