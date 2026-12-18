// ============================================================================
// sa_pe.sv  -  processing element of the output-stationary systolic array
// ----------------------------------------------------------------------------
// PE(i, j) owns the output element C[i][j]. Every cycle (en = 1):
//   * it registers the A element arriving from the left and the B element
//     arriving from the top (a_q, b_q), and passes both on to its right /
//     lower neighbour through those same registers (one cycle per hop);
//   * it multiplies the pair it holds (Dadda tree multiplier REUSED from
//     multiplier/tree_multiplier, one product per cycle) into p_q;
//   * it adds the product into its accumulator. On the last pair of a matrix
//     (flag l travels with the A data) the finished sum goes to c_res and the
//     accumulator restarts at 0 for the next matrix, so matrices can follow
//     each other back to back (c_res holds C[i][j] while the next one is
//     being accumulated).
//
//   a_in ->[a_q]-> a_out (to the right)      b_in (from above)
//             \                                 |
//              tree_mult(a_q, b_q) -> [p_q] -> acc + p -> [acc] / [c_res]
//                                                 |
//                                     b_out = b_q (downwards)
//
// Pipeline inside the PE: operands (1) -> product (2) -> accumulate (3).
// The valid / last flags follow the same registers, so the PE needs no
// knowledge of where it sits in the array.
//
// Accumulator width CW = 2W + clog2(N): N products of 2W bits can never
// overflow it (unsigned: N(2^W-1)^2; signed: N * 2^(2W-2) for MIN * MIN).
// Signed (SIGNED = 1): Baugh-Wooley inside tree_mult, product sign-extended.
// ============================================================================
module sa_pe #(
    parameter int W      = 8,
    parameter int CW     = 18,
    parameter bit SIGNED = 1'b0
) (
    input  logic          clk,
    input  logic          rst,
    input  logic          en,          // global advance (stall when 0)

    input  logic [W-1:0]  a_in,        // A element from the left
    input  logic          v_in,        // ... valid
    input  logic          l_in,        // ... last pair of a matrix
    input  logic [W-1:0]  b_in,        // B element from above

    output logic [W-1:0]  a_q,         // to the right neighbour
    output logic          v_q,
    output logic          l_q,
    output logic [W-1:0]  b_q,         // to the neighbour below

    output logic [CW-1:0] c_res,       // finished C[i][j]
    output logic          c_done       // 1 for one (advancing) cycle after c_res changed
);

    // ------------------------------------------------- multiplier (reused)
    logic [2*W-1:0] p;
    tree_mult #(
        .WA(W), .WB(W), .A_SIGNED(SIGNED), .B_SIGNED(SIGNED), .TREE(1)   // Dadda
    ) u_mul (
        .a(a_q), .b(b_q), .p(p)
    );

    // ------------------------------------------- product and accumulator
    logic [2*W-1:0] p_q;
    logic           pv, pl;            // valid / last of the registered product
    logic [CW-1:0]  acc, p_ext, sum;

    // sign- or zero-extension of the product to the accumulator width
    assign p_ext = {{(CW - 2*W){SIGNED & p_q[2*W-1]}}, p_q};
    assign sum   = acc + p_ext;        // ONE adder: accumulates, or finishes C

    always_ff @(posedge clk) begin
        if (rst) begin
            v_q    <= 1'b0;
            l_q    <= 1'b0;
            pv     <= 1'b0;
            pl     <= 1'b0;
            acc    <= '0;
            c_done <= 1'b0;
        end else if (en) begin
            a_q    <= a_in;
            b_q    <= b_in;
            v_q    <= v_in;
            l_q    <= l_in & v_in;
            p_q    <= p;
            pv     <= v_q;
            pl     <= l_q;
            c_done <= pv & pl;
            if (pv) begin
                if (pl) begin
                    c_res <= sum;      // last pair: C[i][j] is complete
                    acc   <= '0;       // the next matrix starts from 0
                end else begin
                    acc   <= sum;
                end
            end
        end
    end

endmodule
