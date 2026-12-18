// ============================================================================
// array_divider.sv  -  top level of the ANALYSIS revision
// ----------------------------------------------------------------------------
// div_pipe_array with registers on its operand inputs, so the operand stage's
// |a|, |b| and bit-length logic is register to register and appears in the
// Timing Analyzer's Fmax (q and r are already registers - the result stage).
// All ports except clk are VIRTUAL_PIN in the analysis revision.
// ============================================================================
module array_divider #(
    parameter int WN             = 32,
    parameter int WD             = 32,
    parameter bit SIGNED         = 1'b0,
    parameter int ROWS_PER_STAGE = 1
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

    logic [WN-1:0] a_q;
    logic [WD-1:0] b_q;

    always_ff @(posedge clk) begin
        a_q <= a;
        b_q <= b;
    end

    div_pipe_array #(
        .WN(WN), .WD(WD), .SIGNED(SIGNED), .ROWS_PER_STAGE(ROWS_PER_STAGE)
    ) u_div (
        .clk(clk), .rst(rst), .in_valid(in_valid), .in_ready(in_ready), .a(a_q), .b(b_q),
        .out_valid(out_valid), .out_ready(out_ready), .q(q), .r(r)
    );

endmodule
