// ============================================================================
// systolic_array.sv  -  ANALYSIS revision top (Quartus project 2d_systolic_array)
// ----------------------------------------------------------------------------
// The systolic multiplier already registers its inputs (a0/b0) and its output
// row (out_c), so every data path from port to port goes register -> logic ->
// register inside the design and the timing analysis reports its true
// register-to-register Fmax. All ports except clk are virtual pins.
// (A SystemVerilog name cannot start with a digit, so the revision is
//  "2d_systolic_array" and its top-level entity is "systolic_array".)
// ============================================================================
module systolic_array #(
    parameter int N      = 3,
    parameter int W      = 8,
    parameter bit SIGNED = 1'b0,
    parameter int CW     = 2*W + $clog2(N)
) (
    input  logic            clk,
    input  logic            rst,
    input  logic            in_valid,
    output logic            in_ready,
    input  logic [N*W-1:0]  in_a,
    input  logic [N*W-1:0]  in_b,
    output logic            out_valid,
    input  logic            out_ready,
    output logic [N*CW-1:0] out_c
);
    systolic_mm #(.N(N), .W(W), .SIGNED(SIGNED)) u_mm (
        .clk(clk), .rst(rst),
        .in_valid(in_valid), .in_ready(in_ready), .in_a(in_a), .in_b(in_b),
        .out_valid(out_valid), .out_ready(out_ready), .out_c(out_c)
    );
endmodule
