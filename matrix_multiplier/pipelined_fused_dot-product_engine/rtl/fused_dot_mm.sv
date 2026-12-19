// ============================================================================
// fused_dot_mm.sv  -  N x N matrix multiplier: pipelined fused dot-product engine
// ----------------------------------------------------------------------------
//     C = A x B        A, B: N x N matrices of W-bit elements (signed or not)
//                      C   : N x N, CW = 2W + clog2(N) bits per element (exact)
//
// Same streaming interface as the systolic array (systolic_mm), so both
// designs share the testbench structure and the on-board bench:
//   input  : one k-slice per transfer, N per matrix: in_a = column k of A
//            (A[i][k] at [i*W +: W]), in_b = row k of B (B[k][j] at [j*W +: W])
//   output : one row of C per transfer, N per matrix (C[i][j] at [j*CW +: CW])
//
// Architecture - ONE dot-product unit computes the N^2 elements one after the
// other, C[i][j] = sum_k A[i][k] * B[k][j], one per clock:
//
//   slices -> LOAD buffer (A by rows, B by columns, element k written by the
//             slice counter)
//          -> COMPUTE buffer when the previous matrix is done (double buffer:
//             the next matrix loads while the current one is computed)
//          -> every cycle: row a_c[0] and column b_c[0] enter fused_dot_core;
//             the B columns rotate by one every cycle, the A rows every N
//             cycles, so element (i, j) = (row i, column j) without any
//             multiplexer: i-major, j-minor order
//          -> fused_dot_core (one merged Dadda tree, pipelined, one CPA)
//          -> row assembly: N results shifted into a row, the row goes out.
//
// Throughput: one element per cycle = one matrix every N^2 cycles (loading
// is hidden: N slice cycles < N^2 compute cycles; the input is not ready while
// the load buffer is full). Arithmetic: the partial products of N
// multiplications in ONE tree (N products per cycle), against the systolic
// array's N^2 multipliers.
// Backpressure: global advance en = !out_valid | out_ready (as systolic_mm).
// ============================================================================
module fused_dot_mm #(
    parameter int N      = 3,                  // matrix dimension (3, 5, 7)
    parameter int W      = 8,                  // element width (8, 16)
    parameter bit SIGNED = 1'b0,
    parameter int P      = 3,                  // tree stages per pipeline segment
    parameter int CW     = 2*W + $clog2(N)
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

    localparam int KW  = (N > 1) ? $clog2(N) : 1;
    localparam int CNW = $clog2(N * N);

    // --------------------------------------------------- global advance
    logic en;
    assign en = !out_valid || out_ready;

    // ---------------------------------------------------------- buffers
    logic [N*W-1:0] a_ld [N];          // load buffer:    A row i   (A[i][k] at k*W)
    logic [N*W-1:0] b_ld [N];          //                 B column j (B[k][j] at k*W)
    logic [N*W-1:0] a_c  [N];          // compute buffer: a_c[0] = current row
    logic [N*W-1:0] b_c  [N];          //                 b_c[0] = current column
    logic [KW-1:0]  k;                 // slice counter
    logic           ld_full;           // load buffer holds a complete matrix
    logic           busy;              // compute buffer being processed
    logic [CNW-1:0] cnt;               // element counter 0 .. N^2-1
    logic [KW-1:0]  jj;                // column counter

    logic in_fire, last_el, row_end, xfer;
    assign in_ready = en && !ld_full;
    assign in_fire  = in_valid && in_ready;
    assign last_el  = busy && (cnt == CNW'(N * N - 1));
    assign row_end  = busy && (jj == KW'(N - 1));
    assign xfer     = ld_full && (!busy || last_el);   // start the next matrix

    always_ff @(posedge clk) begin
        if (rst) begin
            k       <= '0;
            ld_full <= 1'b0;
            busy    <= 1'b0;
            cnt     <= '0;
            jj      <= '0;
        end else if (en) begin
            // ------------------------------------------------ load
            if (in_fire) begin
                for (int i = 0; i < N; i++) a_ld[i][k*W +: W] <= in_a[i*W +: W];
                for (int j = 0; j < N; j++) b_ld[j][k*W +: W] <= in_b[j*W +: W];
                if (k == KW'(N - 1)) begin
                    k       <= '0;
                    ld_full <= 1'b1;
                end else begin
                    k <= k + 1'b1;
                end
            end
            // --------------------------------------------- compute
            if (xfer) begin
                for (int r = 0; r < N; r++) begin
                    a_c[r] <= a_ld[r];
                    b_c[r] <= b_ld[r];
                end
                ld_full <= 1'b0;
                busy    <= 1'b1;
                cnt     <= '0;
                jj      <= '0;
            end else if (busy) begin
                cnt <= cnt + 1'b1;
                jj  <= row_end ? '0 : jj + 1'b1;
                for (int r = 0; r < N; r++)                    // next column
                    b_c[r] <= b_c[(r == N - 1) ? 0 : r + 1];
                if (row_end)                                   // next row
                    for (int r = 0; r < N; r++)
                        a_c[r] <= a_c[(r == N - 1) ? 0 : r + 1];
                if (last_el) busy <= 1'b0;
            end
        end
    end

    // ------------------------------------------------ fused dot product
    logic [CW-1:0] dot;
    logic          dot_v, dot_l;

    fused_dot_core #(.N(N), .W(W), .SIGNED(SIGNED), .P(P)) u_dot (
        .clk(clk), .rst(rst), .en(en),
        .a(a_c[0]), .b(b_c[0]), .v_in(busy), .l_in(row_end),
        .s(dot), .v_out(dot_v), .l_out(dot_l)
    );

    // ---------------------------------------------------- row assembly
    // elements arrive in order j = 0 .. N-1; shift right, newest on top, so
    // after N elements C[i][j] sits at [j*CW +: CW]
    logic [N*CW-1:0] rr;
    logic [N*CW-1:0] rr_next;
    assign rr_next = {dot, rr[N*CW-1:CW]};

    always_ff @(posedge clk) begin
        if (rst) begin
            out_valid <= 1'b0;
        end else if (en) begin
            out_valid <= dot_v && dot_l;
            if (dot_v) rr <= rr_next;
            if (dot_v && dot_l) out_c <= rr_next;
        end
    end

endmodule
