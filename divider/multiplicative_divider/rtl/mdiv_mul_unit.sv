// ============================================================================
// mdiv_mul_unit.sv  -  multiplier unit of the multiplicative dividers
// ----------------------------------------------------------------------------
// Unsigned MW x MW -> 2*MW multiplication behind one start/done interface,
// built from a multiplier of the multiplier phase (reused RTL):
//
//   MULT_ARCH 0 : Dadda tree (multiplier/tree_multiplier/rtl/tree_mult.sv,
//                 TREE = 1) between an input and an output register:
//                 start -> operands registered -> product registered = 2 cycles
//   MULT_ARCH 1 : sequential radix-16 multiplier
//                 (multiplier/sequential_multiplier/rtl, VARIANT 3,
//                 BITS_PER_CYCLE 4): MW/4 + 1 cycles, a fraction of the area
//
// `start` may only be asserted while the unit is idle (the dividers' state
// machines guarantee it); `done` pulses for one cycle when `p` is valid, and
// `p` holds its value until the next start.
// MW must be a multiple of 4 (radix-16 multiplier; the dividers round it up).
// ============================================================================
module mdiv_mul_unit #(
    parameter int MW        = 40,
    parameter int MULT_ARCH = 0
) (
    input  logic            clk,
    input  logic            rst,
    input  logic            start,
    input  logic [MW-1:0]   a,
    input  logic [MW-1:0]   b,
    output logic            done,
    output logic [2*MW-1:0] p
);

    generate
        if (MULT_ARCH == 0) begin : g_tree
            logic [MW-1:0]   a_r, b_r;
            logic [2*MW-1:0] p_comb;
            logic            phase;              // 1: operands registered, product next

            tree_mult #(.WA(MW), .WB(MW), .A_SIGNED(1'b0), .B_SIGNED(1'b0), .TREE(1)) u_tree (
                .a(a_r), .b(b_r), .p(p_comb)
            );

            always_ff @(posedge clk) begin
                if (rst) begin
                    phase <= 1'b0;
                    done  <= 1'b0;
                end else begin
                    done <= phase;
                    if (start) begin
                        a_r   <= a;
                        b_r   <= b;
                        phase <= 1'b1;
                    end else begin
                        phase <= 1'b0;
                    end
                    if (phase) p <= p_comb;
                end
            end
        end else begin : g_seq
            logic            in_ready, out_valid;
            logic [2*MW-1:0] p_seq;

            sequential_multiplier #(
                .WA(MW), .WB(MW), .A_SIGNED(1'b0), .B_SIGNED(1'b0),
                .VARIANT(3), .BITS_PER_CYCLE(4), .AUTO_SWAP(1'b0)
            ) u_seq (
                .clk(clk), .rst(rst), .in_valid(start), .in_ready(in_ready), .a(a), .b(b),
                .out_valid(out_valid), .out_ready(1'b1), .p(p_seq)
            );

            // the sequential multiplier holds p only while out_valid: capture it
            always_ff @(posedge clk) begin
                if (rst) done <= 1'b0;
                else     done <= out_valid;
                if (out_valid) p <= p_seq;
            end
        end
    endgenerate

endmodule
