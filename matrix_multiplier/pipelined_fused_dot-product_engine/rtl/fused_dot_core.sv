// ============================================================================
// fused_dot_core.sv  -  pipelined FUSED dot product, one merged Dadda tree
// ----------------------------------------------------------------------------
//     s[CW-1:0] = sum_{k=0..N-1} a_k * b_k        (exact, CW = 2W + clog2(N))
//
// A conventional dot-product unit uses N multipliers (each a tree plus its
// own final carry-propagate adder) followed by an adder tree. Here the
// partial-product dots of ALL N multiplications are placed in the same
// columns of ONE dot diagram and reduced together by ONE Dadda tree, then a
// single carry-propagate adder (CPA) produces the sum: N - 1 CPAs and the
// whole adder tree disappear into the compressor tree.
//
// Adapted from multiplier/tree_multiplier/rtl/tree_mult_core.sv (same
// schedule algorithm and column wiring), with three changes:
//   * column c holds N times the dots of one multiplication (k = 0..N-1);
//   * signed (Baugh-Wooley): each product's negative-weight dots are inverted
//     and ONE constant is added for all N products. The identity used is
//       -x * 2^c = (~x) * 2^c - 2^c      (x a single dot)
//     so the constant is  -N * sum(2^c over the negative positions)  taken
//     modulo 2^CW - exact, because the true sum fits in CW bits;
//   * pipelining: the dots are registered after every P reduction stages and
//     before the CPA (stage boundaries), and the sum after the CPA; the valid
//     and "last element of a row" flags travel through the same registers.
//     Latency LAT = (number of boundaries) + 1 cycles; a new dot product can
//     enter every cycle.
// Column heights reach N*W + 1 (113 for 7 x 16 bit), so the tree has more
// stages than one multiplier: 9 for N*W = 56, 11 for N*W = 112.
// No '*' operator: the schedule is computed by constant functions.
// ============================================================================
module fused_dot_core #(
    parameter int N      = 3,
    parameter int W      = 8,
    parameter bit SIGNED = 1'b0,
    parameter int P      = 3,                   // reduction stages per pipeline segment
    parameter int CW     = 2*W + $clog2(N)
) (
    input  logic            clk,
    input  logic            rst,
    input  logic            en,                 // global advance
    input  logic [N*W-1:0]  a,                  // a_k at [k*W +: W]
    input  logic [N*W-1:0]  b,                  // b_k at [k*W +: W]
    input  logic            v_in,               // a, b valid
    input  logic            l_in,               // last element of a row of C
    output logic [CW-1:0]   s,                  // registered sum
    output logic            v_out,
    output logic            l_out
);

    localparam int MAXS = 16;                   // upper bound on reduction stages
    localparam int HB   = 8;                    // bits per table entry (values <= 255)
    localparam int TW   = MAXS * CW * HB;

    // ====================================================== Baugh-Wooley
    function automatic bit negative(input int i, input int j);
        return SIGNED && ((i == W - 1) != (j == W - 1));
    endfunction

    // -N * sum(2^(i+j) over negative positions), modulo 2^CW
    function automatic logic [CW-1:0] bw_constant();
        logic [CW-1:0] cst;
        cst = '0;
        for (int kk = 0; kk < N; kk++)
            for (int jj = 0; jj < W; jj++)
                for (int ii = 0; ii < W; ii++)
                    if (negative(ii, jj)) cst = cst - (CW'(1) << (ii + jj));
        return cst;
    endfunction

    localparam logic [CW-1:0] BW_CONST = bw_constant();

    // dots of ONE product in column cc, and the first j index in that column
    function automatic int npp(input int cc);
        int n;
        n = 0;
        for (int jj = 0; jj < W; jj++)
            if (cc - jj >= 0 && cc - jj < W) n++;
        return n;
    endfunction

    function automatic int jmin(input int cc);
        return (cc - W + 1 > 0) ? cc - W + 1 : 0;
    endfunction

    function automatic int dadda_d(input int k);    // 2, 3, 4, 6, 9, 13, ...
        int d;
        d = 2;
        for (int n = 0; n < k; n++) d = (d * 3) / 2;
        return d;
    endfunction

    // ================================================== schedule tables
    // what = 0: column heights entering each stage (and after the last)
    //        1: full adders per column/stage, 2: half adders, 3: #stages
    function automatic logic [TW-1:0] sched(input int what);
        logic [TW-1:0]    t;
        logic [CW*HB-1:0] h, nh, fa, ha;
        int st, cc, mx, d, k, cin, ex, hc, f, hh;
        t = '0;
        for (cc = 0; cc < CW; cc++)
            h[cc*HB +: HB] = HB'(N * npp(cc) + int'(BW_CONST[cc]));
        st = 0;
        mx = 0;
        for (cc = 0; cc < CW; cc++) if (int'(h[cc*HB +: HB]) > mx) mx = int'(h[cc*HB +: HB]);
        while (mx > 2 && st < MAXS - 1) begin
            d = 2;                                       // Dadda target: largest d < mx
            for (k = 0; k < 16; k++) if (dadda_d(k) < mx) d = dadda_d(k);
            fa = '0;
            ha = '0;
            for (cc = 0; cc < CW; cc++) begin
                hc  = int'(h[cc*HB +: HB]);
                cin = (cc > 0) ? int'(fa[(cc-1)*HB +: HB]) + int'(ha[(cc-1)*HB +: HB]) : 0;
                ex  = hc + cin - d;
                f   = (ex > 0) ? ex / 2 : 0;
                hh  = (ex > 0) ? ex % 2 : 0;
                fa[cc*HB +: HB] = HB'(f);
                ha[cc*HB +: HB] = HB'(hh);
            end
            for (cc = 0; cc < CW; cc++) begin
                t[(st*CW+cc)*HB +: HB] = (what == 0) ? h[cc*HB +: HB] :
                                         (what == 1) ? fa[cc*HB +: HB] : ha[cc*HB +: HB];
                nh[cc*HB +: HB] = HB'(int'(h[cc*HB +: HB]) - 2 * int'(fa[cc*HB +: HB]) - int'(ha[cc*HB +: HB])
                                  + ((cc > 0) ? int'(fa[(cc-1)*HB +: HB]) + int'(ha[(cc-1)*HB +: HB]) : 0));
            end
            h  = nh;
            st = st + 1;
            mx = 0;
            for (cc = 0; cc < CW; cc++) if (int'(h[cc*HB +: HB]) > mx) mx = int'(h[cc*HB +: HB]);
        end
        for (cc = 0; cc < CW; cc++)                      // final heights (<= 2)
            if (what == 0) t[(st*CW+cc)*HB +: HB] = h[cc*HB +: HB];
        if (what == 3) t = TW'(st);
        return t;
    endfunction

    localparam logic [TW-1:0] HT  = sched(0);
    localparam logic [TW-1:0] NFA = sched(1);
    localparam logic [TW-1:0] NHA = sched(2);
    localparam int            NS  = int'(sched(3));      // number of reduction stages
    localparam int            MAXH = N * W + 1;          // tallest column (stage 0)

    // ============================================================ datapath
    // col[st][c]  : dots of column c leaving stage st-1 (combinational)
    // colin[st][c]: dots entering stage st (registered at a boundary)
    logic [MAXH-1:0] col   [0:NS][0:CW-1];
    logic [MAXH-1:0] colin [0:NS][0:CW-1];
    logic [MAXH-1:0] fs    [0:NS-1][0:CW-1];
    logic [MAXH-1:0] fc    [0:NS-1][0:CW-1];
    logic [MAXH-1:0] hs    [0:NS-1][0:CW-1];
    logic [MAXH-1:0] hc    [0:NS-1][0:CW-1];
    logic            vat   [0:NS];                       // flags aligned with colin
    logic            lat   [0:NS];

    genvar st, c, k, j, kk;
    generate
        // -------------------------- stage 0: the dots of all N products
        for (c = 0; c < CW; c++) begin : g_pp
            localparam int H0 = int'(HT[c*HB +: HB]);
            localparam int NP1 = npp(c);
            for (kk = 0; kk < N; kk++) begin : g_prod
                for (j = 0; j < W; j++) begin : g_row
                    if (c - j >= 0 && c - j < W) begin : g_dot
                        if (negative(c - j, j)) begin : g_inv
                            assign col[0][c][kk*NP1 + j - jmin(c)] = ~(a[kk*W + c - j] & b[kk*W + j]);
                        end else begin : g_pos
                            assign col[0][c][kk*NP1 + j - jmin(c)] = a[kk*W + c - j] & b[kk*W + j];
                        end
                    end
                end
            end
            if (BW_CONST[c]) begin : g_const
                assign col[0][c][N*NP1] = 1'b1;
            end
            if (H0 < MAXH) begin : g_zero
                assign col[0][c][MAXH-1:H0] = '0;
            end
            assign colin[0][c] = col[0][c];
        end
        assign vat[0] = v_in;
        assign lat[0] = l_in;

        // ----------------------------------------------- reduction stages
        for (st = 0; st < NS; st++) begin : g_stage
            for (c = 0; c < CW; c++) begin : g_col
                localparam int H  = int'(HT [(st*CW+c)*HB +: HB]);
                localparam int F  = int'(NFA[(st*CW+c)*HB +: HB]);
                localparam int A  = int'(NHA[(st*CW+c)*HB +: HB]);
                localparam int FP = (c > 0) ? int'(NFA[(st*CW+c-1)*HB +: HB]) : 0;
                localparam int AP = (c > 0) ? int'(NHA[(st*CW+c-1)*HB +: HB]) : 0;
                localparam int NP = H - 3 * F - 2 * A;       // dots passed through

                for (k = 0; k < F; k++) begin : g_fa
                    wire x0 = colin[st][c][3*k];
                    wire x1 = colin[st][c][3*k+1];
                    wire x2 = colin[st][c][3*k+2];
                    assign fs[st][c][k] = x0 ^ x1 ^ x2;
                    assign fc[st][c][k] = (x0 & x1) | (x0 & x2) | (x1 & x2);
                end
                for (k = 0; k < A; k++) begin : g_ha
                    wire y0 = colin[st][c][3*F+2*k];
                    wire y1 = colin[st][c][3*F+2*k+1];
                    assign hs[st][c][k] = y0 ^ y1;
                    assign hc[st][c][k] = y0 & y1;
                end
                assign fs[st][c][MAXH-1:F] = '0;
                assign fc[st][c][MAXH-1:F] = '0;
                assign hs[st][c][MAXH-1:A] = '0;
                assign hc[st][c][MAXH-1:A] = '0;

                // next column: [pass-through | FA sums | HA sums | FA carries | HA carries]
                if (c > 0) begin : g_next
                    assign col[st+1][c] = (colin[st][c] >> (3*F + 2*A))
                                        | (fs[st][c]   << NP)
                                        | (hs[st][c]   << (NP + F))
                                        | (fc[st][c-1] << (NP + F + A))
                                        | (hc[st][c-1] << (NP + F + A + FP));
                end else begin : g_next0
                    assign col[st+1][c] = (colin[st][c] >> (3*F + 2*A))
                                        | (fs[st][c]   << NP)
                                        | (hs[st][c]   << (NP + F));
                end
            end

            // ------------- pipeline boundary after this stage (every P stages
            //               and always before the CPA)
            if (((st + 1) % P == 0) || (st + 1 == NS)) begin : g_reg
                logic [MAXH-1:0] colr [0:CW-1];
                logic            vr, lr;
                always_ff @(posedge clk) begin
                    if (rst) begin
                        vr <= 1'b0;
                        lr <= 1'b0;
                    end else if (en) begin
                        vr <= vat[st];
                        lr <= lat[st];
                        for (int cc = 0; cc < CW; cc++) colr[cc] <= col[st+1][cc];
                    end
                end
                for (c = 0; c < CW; c++) begin : g_cr
                    assign colin[st+1][c] = colr[c];
                end
                assign vat[st+1] = vr;
                assign lat[st+1] = lr;
            end else begin : g_wire
                for (c = 0; c < CW; c++) begin : g_cw
                    assign colin[st+1][c] = col[st+1][c];
                end
                assign vat[st+1] = vat[st];
                assign lat[st+1] = lat[st];
            end
        end
    endgenerate

    // --------------------------------- final carry-propagate adder + register
    logic [CW-1:0] row_x, row_y;
    generate
        for (c = 0; c < CW; c++) begin : g_final
            assign row_x[c] = colin[NS][c][0];
            assign row_y[c] = colin[NS][c][1];
        end
    endgenerate

    always_ff @(posedge clk) begin
        if (rst) begin
            v_out <= 1'b0;
            l_out <= 1'b0;
        end else if (en) begin
            s     <= row_x + row_y;
            v_out <= vat[NS];
            l_out <= lat[NS];
        end
    end

endmodule
