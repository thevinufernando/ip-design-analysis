// ============================================================================
// fused_dot_engine.sv  -  ANALYSIS revision top
//                         (Quartus project pipelined_fused_dot-product-engine)
// ----------------------------------------------------------------------------
// The engine registers its inputs (load buffer), its dot-product operands
// (compute buffer), the tree's pipeline stages and its output row, so every
// path is register -> logic -> register inside the design and the timing
// analysis reports the true register-to-register Fmax. All ports except clk
// are virtual pins. (Hyphens are not allowed in HDL names, so the top-level
// entity is "fused_dot_engine".)
// ============================================================================
module fused_dot_engine #(
    parameter int N      = 3,
    parameter int W      = 8,
    parameter bit SIGNED = 1'b0,
    parameter int P      = 3,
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
    fused_dot_mm #(.N(N), .W(W), .SIGNED(SIGNED), .P(P)) u_mm (
        .clk(clk), .rst(rst),
        .in_valid(in_valid), .in_ready(in_ready), .in_a(in_a), .in_b(in_b),
        .out_valid(out_valid), .out_ready(out_ready), .out_c(out_c)
    );
endmodule
