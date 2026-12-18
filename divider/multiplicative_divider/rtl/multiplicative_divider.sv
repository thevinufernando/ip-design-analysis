// ============================================================================
// multiplicative_divider.sv  -  top level of the ANALYSIS revision
// ----------------------------------------------------------------------------
// mdiv between registers on its DATA ports: the operand registers feed the
// |a|, |b| negations (loaded by the core on accept) and the result registers
// take the sign-corrected q, r - so every path, including the signed
// wrapper's adders, is register to register and appears in the Timing
// Analyzer's Fmax. (The divider core's own registers already capture the
// iteration path.) Data and handshake ports are VIRTUAL_PIN in the analysis
// revision (setup_project.tcl).
//
// The extra 2*(WN+WD) registers are the same measurement overhead as in the
// other dividers' analysis tops, so the divider designs compare fairly.
// ============================================================================
module multiplicative_divider #(
    parameter int WN             = 32,
    parameter int WD             = 32,
    parameter bit SIGNED         = 1'b0,
    parameter int ALGO           = 0,
    parameter int MULT_ARCH      = 0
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

    logic [WN-1:0] a_q, q_d;
    logic [WD-1:0] b_q, r_d;

    always_ff @(posedge clk) begin
        a_q <= a;
        b_q <= b;
        q   <= q_d;
        r   <= r_d;
    end

    mdiv #(
        .WN(WN), .WD(WD), .SIGNED(SIGNED), .ALGO(ALGO), .MULT_ARCH(MULT_ARCH)
    ) u_div (
        .clk(clk), .rst(rst), .in_valid(in_valid), .in_ready(in_ready), .a(a_q), .b(b_q),
        .out_valid(out_valid), .out_ready(out_ready), .q(q_d), .r(r_d)
    );

endmodule
