// ============================================================================
// systolic_mm.sv  -  N x N output-stationary systolic matrix multiplier
// ----------------------------------------------------------------------------
//     C = A x B        A, B: N x N matrices of W-bit elements (signed or not)
//                      C   : N x N, CW = 2W + clog2(N) bits per element (exact)
//
// Streaming interface (standard handshake, one transfer per cycle):
//   input  : one "k-slice" per transfer, N transfers per matrix (k = 0..N-1)
//              in_a = column k of A : element i (A[i][k]) at in_a[i*W +: W]
//              in_b = row    k of B : element j (B[k][j]) at in_b[j*W +: W]
//   output : one row of C per transfer, N transfers per matrix (row 0 first)
//              out_c[j*CW +: CW] = C[i][j]
// The product is the sum of N outer products, C = sum_k A[:,k] x B[k,:], which
// is exactly what the array computes: slice k is multiplied by every PE.
//
// Array (N x N sa_pe, PE(i,j) owns C[i][j]):
//   * A values enter row i from the left and move one PE to the right per
//     cycle; B values enter column j from the top and move down one PE per
//     cycle. Row i is delayed by i cycles and column j by j cycles ("skew")
//     so that A[i][k] and B[k][j] meet in PE(i,j) in the same cycle.
//     Every operand is read from the input once and reused by N PEs through
//     short neighbour-to-neighbour wires: no broadcast, no wide fan-out.
//   * The valid / last flags of a slice travel with the A data, so bubbles
//     (in_valid = 0) need no special handling.
//   * PE(i,j) finishes C[i][j] at a fixed offset i + j after the last slice;
//     the rows therefore complete in order, one per cycle (row i when its last
//     PE, (i, N-1), finishes) and a one-hot row multiplexer forms out_c.
//     The finished values stay in each PE's c_res register until the next
//     matrix finishes there (>= N cycles later), which is exactly long enough.
//
// Throughput: one matrix every N cycles (N^2 multiply-accumulates per cycle).
// Backpressure: one global advance signal en = !out_valid | out_ready freezes
// the whole array while the output is not taken (as in the pipelined array
// divider), so no result is ever lost and all relative timings are kept.
// Latency (from the first slice accepted to the last row valid) = 3N + 2
// cycles: input register, N slices, skew 2(N-1), PE pipeline 3, output register.
// ============================================================================
module systolic_mm #(
    parameter int N      = 3,                  // matrix dimension (3, 5, 7)
    parameter int W      = 8,                  // element width (8, 16)
    parameter bit SIGNED = 1'b0,
    parameter int CW     = 2*W + $clog2(N)     // result element width
) (
    input  logic            clk,
    input  logic            rst,

    input  logic            in_valid,
    output logic            in_ready,
    input  logic [N*W-1:0]  in_a,              // column k of A
    input  logic [N*W-1:0]  in_b,              // row k of B

    output logic            out_valid,
    input  logic            out_ready,
    output logic [N*CW-1:0] out_c              // row i of C
);

    localparam int KW = (N > 1) ? $clog2(N) : 1;

    // --------------------------------------------------- global advance
    logic en;
    assign en       = !out_valid || out_ready;
    assign in_ready = en;

    // ------------------------------------------- slice counter (last flag)
    logic [KW-1:0] k;
    logic          in_last;
    assign in_last = (k == KW'(N - 1));

    always_ff @(posedge clk) begin
        if (rst)                    k <= '0;
        else if (in_valid && en)    k <= in_last ? '0 : k + 1'b1;
    end

    // -------------------------------------------------- input registers
    logic [N*W-1:0] a0, b0;
    logic           v0, l0;

    always_ff @(posedge clk) begin
        if (rst) begin
            v0 <= 1'b0;
            l0 <= 1'b0;
        end else if (en) begin
            a0 <= in_a;
            b0 <= in_b;
            v0 <= in_valid;
            l0 <= in_valid & in_last;
        end
    end

    // ------------------------------------------------------------- skew
    // Row i (A data + flags) gets i extra register stages, column j (B data)
    // j extra stages. a_e/v_e/l_e/b_e are the values entering the array edge.
    logic [W-1:0] a_e [N];
    logic         v_e [N];
    logic         l_e [N];
    logic [W-1:0] b_e [N];

    genvar gi, gj;
    generate
        for (gi = 0; gi < N; gi++) begin : g_skew
            if (gi == 0) begin : g_direct
                assign a_e[0] = a0[0 +: W];
                assign v_e[0] = v0;
                assign l_e[0] = l0;
                assign b_e[0] = b0[0 +: W];
            end else begin : g_delay
                logic [W-1:0] ad [gi];
                logic         vd [gi];
                logic         ld [gi];
                logic [W-1:0] bd [gi];
                always_ff @(posedge clk) begin
                    if (rst) begin
                        for (int s = 0; s < gi; s++) begin
                            vd[s] <= 1'b0;
                            ld[s] <= 1'b0;
                        end
                    end else if (en) begin
                        ad[0] <= a0[gi*W +: W];
                        vd[0] <= v0;
                        ld[0] <= l0;
                        bd[0] <= b0[gi*W +: W];
                        for (int s = 1; s < gi; s++) begin
                            ad[s] <= ad[s-1];
                            vd[s] <= vd[s-1];
                            ld[s] <= ld[s-1];
                            bd[s] <= bd[s-1];
                        end
                    end
                end
                assign a_e[gi] = ad[gi-1];
                assign v_e[gi] = vd[gi-1];
                assign l_e[gi] = ld[gi-1];
                assign b_e[gi] = bd[gi-1];
            end
        end
    endgenerate

    // ------------------------------------------------------- PE array
    // a_h[i][j] / v_h / l_h : A data entering PE(i,j) from the left
    // b_v[i][j]             : B data entering PE(i,j) from above
    logic [W-1:0]  a_h [N][N+1];
    logic          v_h [N][N+1];
    logic          l_h [N][N+1];
    logic [W-1:0]  b_v [N+1][N];
    logic [CW-1:0] c_res  [N][N];
    logic          c_done [N][N];

    generate
        for (gi = 0; gi < N; gi++) begin : g_row
            assign a_h[gi][0] = a_e[gi];
            assign v_h[gi][0] = v_e[gi];
            assign l_h[gi][0] = l_e[gi];
            assign b_v[0][gi] = b_e[gi];        // column gi enters at the top
            for (gj = 0; gj < N; gj++) begin : g_col
                sa_pe #(.W(W), .CW(CW), .SIGNED(SIGNED)) u_pe (
                    .clk(clk), .rst(rst), .en(en),
                    .a_in(a_h[gi][gj]), .v_in(v_h[gi][gj]), .l_in(l_h[gi][gj]),
                    .b_in(b_v[gi][gj]),
                    .a_q(a_h[gi][gj+1]), .v_q(v_h[gi][gj+1]), .l_q(l_h[gi][gj+1]),
                    .b_q(b_v[gi+1][gj]),
                    .c_res(c_res[gi][gj]), .c_done(c_done[gi][gj])
                );
            end
        end
    endgenerate

    // ------------------------------------------------ output row select
    // At most one row finishes per cycle (row i when PE(i, N-1) finishes);
    // its N results are still held in the row's c_res registers.
    logic [N*CW-1:0] row_sel;
    logic            row_done;

    always_comb begin
        row_sel  = '0;
        row_done = 1'b0;
        for (int i = 0; i < N; i++) begin
            if (c_done[i][N-1]) begin
                row_done = 1'b1;
                for (int j = 0; j < N; j++)
                    row_sel[j*CW +: CW] = row_sel[j*CW +: CW] | c_res[i][j];
            end
        end
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            out_valid <= 1'b0;
        end else if (en) begin
            out_valid <= row_done;
            out_c     <= row_sel;
        end
    end

endmodule
