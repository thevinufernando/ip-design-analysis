// ============================================================================
// tb_dut_model.sv  -  behavioural multiplier with configurable timing
// ----------------------------------------------------------------------------
// Speaks the standard IP handshake. Used to verify bench_core independently
// of any real design.
//   LATENCY : cycles from accept to out_valid (0 = combinational, needs II=1)
//   II      : initiation interval; after an accept in_ready is low II-1 cycles
//             (II = LATENCY mimics a non-pipelined sequential multiplier,
//              II = 1 a fully pipelined one)
// The product is computed with '*' (testbench only).
// ============================================================================
`timescale 1ns / 1ps

module tb_dut_model #(
    parameter int OPW     = 32,
    parameter int RESW    = 2 * OPW,
    parameter int LATENCY = 3,
    parameter int II      = 1,
    parameter bit SIGNED  = 1'b0
) (
    input  logic            clk,
    input  logic            rst,
    input  logic            in_valid,
    output logic            in_ready,
    input  logic [OPW-1:0]  a,
    input  logic [OPW-1:0]  b,
    output logic            out_valid,
    input  logic            out_ready,
    output logic [RESW-1:0] res
);

    function automatic logic [RESW-1:0] mul(input logic [OPW-1:0] x, input logic [OPW-1:0] y);
        logic [RESW-1:0] xe, ye;
        xe = SIGNED ? {{(RESW-OPW){x[OPW-1]}}, x} : {{(RESW-OPW){1'b0}}, x};
        ye = SIGNED ? {{(RESW-OPW){y[OPW-1]}}, y} : {{(RESW-OPW){1'b0}}, y};
        return xe * ye;
    endfunction

    generate
        if (LATENCY == 0) begin : g_comb
            assign in_ready  = !rst;
            assign out_valid = in_valid && in_ready;
            assign res       = mul(a, b);
        end else begin : g_seq
            localparam int QD = 64;  // result FIFO depth
            logic [RESW-1:0] q_res [QD];
            longint          q_t   [QD];
            int              head, tail, count, cool;
            longint          cyc;

            assign in_ready  = !rst && (cool == 0) && (count < QD);
            assign out_valid = (count > 0) && (q_t[head] <= cyc);
            assign res       = q_res[head];

            always_ff @(posedge clk) begin
                if (rst) begin
                    head <= 0; tail <= 0; count <= 0; cool <= 0; cyc <= 0;
                end else begin
                    automatic int c = count;
                    cyc <= cyc + 1;
                    if (out_valid && out_ready) begin
                        head <= (head + 1) % QD;
                        c--;
                    end
                    if (in_valid && in_ready) begin
                        q_res[tail] <= mul(a, b);
                        q_t[tail]   <= cyc + LATENCY;
                        tail        <= (tail + 1) % QD;
                        c++;
                        cool <= II - 1;
                    end else if (cool > 0) begin
                        cool <= cool - 1;
                    end
                    count <= c;
                end
            end
        end
    endgenerate

endmodule
