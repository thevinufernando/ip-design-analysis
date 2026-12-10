// ============================================================================
// shift_and_add_core.sv  -  top level of the ANALYSIS revision
// ----------------------------------------------------------------------------
// Wraps the combinational multiplier between an input and an output register
// stage so that the Timing Analyzer measures a clean register-to-register
// path:   a_q/b_q (launch)  ->  mult_shift_add_comb  ->  p (capture)
// Fmax of this wrapper = 1 / (tCO + combinational delay + tSU + skew).
//
// All data ports are made VIRTUAL_PIN (see scripts/setup_project.tcl): a
// 128-bit multiplier needs 512 data I/Os, far more than the F17 package has,
// and we want to measure the core, not the I/O ring.
// ============================================================================
module shift_and_add_core #(
    parameter int WIDTH  = 8,
    parameter bit SIGNED = 1'b0,
    parameter int ARCH   = 1
) (
    input  logic               clk,
    input  logic [WIDTH-1:0]   a,
    input  logic [WIDTH-1:0]   b,
    output logic [2*WIDTH-1:0] p
);

    logic [WIDTH-1:0]   a_q, b_q;
    logic [2*WIDTH-1:0] p_comb;

    always_ff @(posedge clk) begin
        a_q <= a;
        b_q <= b;
        p   <= p_comb;
    end

    mult_shift_add_comb #(
        .WIDTH (WIDTH),
        .SIGNED(SIGNED),
        .ARCH  (ARCH)
    ) u_mult (
        .a(a_q),
        .b(b_q),
        .p(p_comb)
    );

endmodule
