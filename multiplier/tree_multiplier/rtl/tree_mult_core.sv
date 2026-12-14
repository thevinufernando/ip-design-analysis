// ============================================================================
// tree_mult_core.sv  -  WALLACE / DADDA tree multiplier
// ----------------------------------------------------------------------------
//     p[WM+WQ-1:0] = m[WM-1:0] x q[WQ-1:0]
//
// 1. Partial products (as in the array multiplier): every bit m_i & q_j is a
//    "dot" in column c = i + j; signed operands use modified Baugh-Wooley
//    (inverted negative-weight bits + one correction constant whose 1-bits
//    are extra dots).  Column heights rise to min(WM, WQ) in the middle.
//
// 2. Reduction tree: stages of full adders (3 dots of a column -> 1 sum dot in
//    the same column + 1 carry dot in the next) and half adders (2 -> 2),
//    all adders of a stage working IN PARALLEL, until every column holds at
//    most 2 dots.  Each stage cuts the tallest column to about 2/3, so the
//    number of stages grows with log(W) - the array multiplier instead needs
//    W-1 rows in series.
//
//      TREE = 0  WALLACE (greedy): every column gets floor(h/3) full adders
//                and a half adder if 2 dots remain, in every stage.
//      TREE = 1  DADDA (lazy): stage targets ..., 13, 9, 6, 4, 3, 2; each
//                column is reduced only as much as needed to reach the
//                target (counting the carries arriving from the column on
//                its right).  Same number of stages, fewer half adders,
//                but the two final rows are longer.
//
// 3. Final carry-propagate adder (FPGA carry chain) adds the last two rows.
//
// The schedule (column heights, #full adders and #half adders per column and
// stage) is computed at elaboration time by constant functions - a mirror of
// scripts/tree_schedule.py - and stored in packed tables of 8-bit entries;
// generate loops then wire the adders.  No '*' operator is used.
//
// A tree's dot diagram is the same whichever operand is the multiplier, so
// there is no operand-swap option (unlike the array multiplier).
// ============================================================================
module tree_mult_core #(
    parameter int WM       = 16,
    parameter int WQ       = 16,
    parameter bit M_SIGNED = 1'b0,
    parameter bit Q_SIGNED = 1'b0,
    parameter int TREE     = 0      // 0 Wallace, 1 Dadda
) (
    input  logic [WM-1:0]    m,
    input  logic [WQ-1:0]    q,
    output logic [WM+WQ-1:0] p
);

    localparam int PW   = WM + WQ;
    localparam int MAXS = 16;          // upper bound on reduction stages
    localparam int HB   = 8;           // bits per table entry (values <= 255)
    localparam int TW   = MAXS * PW * HB;

    // ====================================================== Baugh-Wooley
    function automatic bit negative(input int i, input int j);
        return (M_SIGNED && i == WM - 1) != (Q_SIGNED && j == WQ - 1);
    endfunction

    function automatic logic [PW-1:0] bw_constant();
        logic [PW-1:0] cst;
        cst = '0;
        for (int jj = 0; jj < WQ; jj++)
            for (int ii = 0; ii < WM; ii++)
                if (negative(ii, jj)) cst = cst - (PW'(1) << (ii + jj));
        return cst;
    endfunction

    localparam logic [PW-1:0] BW_CONST = bw_constant();

    // number of partial-product dots in column cc, and the first row index
    function automatic int npp(input int cc);
        int n;
        n = 0;
        for (int jj = 0; jj < WQ; jj++)
            if (cc - jj >= 0 && cc - jj < WM) n++;
        return n;
    endfunction

    function automatic int jmin(input int cc);
        return (cc - WM + 1 > 0) ? cc - WM + 1 : 0;
    endfunction

    function automatic int dadda_d(input int k);   // 2, 3, 4, 6, 9, 13, ...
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
        logic [PW*HB-1:0] h, nh, fa, ha;
        int s, cc, mx, d, k, cin, ex, hc, f, hh;
        t = '0;
        for (cc = 0; cc < PW; cc++)
            h[cc*HB +: HB] = HB'(npp(cc) + int'(BW_CONST[cc]));
        s = 0;
        mx = 0;
        for (cc = 0; cc < PW; cc++) if (int'(h[cc*HB +: HB]) > mx) mx = int'(h[cc*HB +: HB]);
        while (mx > 2 && s < MAXS - 1) begin
            d = 2;                                      // Dadda target: largest d < mx
            for (k = 0; k < 16; k++) if (dadda_d(k) < mx) d = dadda_d(k);
            fa = '0;
            ha = '0;
            for (cc = 0; cc < PW; cc++) begin
                hc = int'(h[cc*HB +: HB]);
                if (TREE == 0) begin                    // Wallace: greedy
                    f  = hc / 3;
                    hh = (hc % 3 == 2) ? 1 : 0;
                end else begin                          // Dadda: just enough
                    cin = (cc > 0) ? int'(fa[(cc-1)*HB +: HB]) + int'(ha[(cc-1)*HB +: HB]) : 0;
                    ex  = hc + cin - d;
                    f   = (ex > 0) ? ex / 2 : 0;
                    hh  = (ex > 0) ? ex % 2 : 0;
                end
                fa[cc*HB +: HB] = HB'(f);
                ha[cc*HB +: HB] = HB'(hh);
            end
            for (cc = 0; cc < PW; cc++) begin
                t[(s*PW+cc)*HB +: HB] = (what == 0) ? h[cc*HB +: HB] :
                                        (what == 1) ? fa[cc*HB +: HB] : ha[cc*HB +: HB];
                nh[cc*HB +: HB] = HB'(int'(h[cc*HB +: HB]) - 2 * int'(fa[cc*HB +: HB]) - int'(ha[cc*HB +: HB])
                                  + ((cc > 0) ? int'(fa[(cc-1)*HB +: HB]) + int'(ha[(cc-1)*HB +: HB]) : 0));
            end
            h  = nh;
            s  = s + 1;
            mx = 0;
            for (cc = 0; cc < PW; cc++) if (int'(h[cc*HB +: HB]) > mx) mx = int'(h[cc*HB +: HB]);
        end
        for (cc = 0; cc < PW; cc++)                     // final heights (<= 2)
            if (what == 0) t[(s*PW+cc)*HB +: HB] = h[cc*HB +: HB];
        if (what == 3) t = TW'(s);
        return t;
    endfunction

    localparam logic [TW-1:0] HT  = sched(0);
    localparam logic [TW-1:0] NFA = sched(1);
    localparam logic [TW-1:0] NHA = sched(2);
    localparam int            NS  = int'(sched(3));     // number of stages

    function automatic int max_h0();
        int mx;
        mx = 1;
        for (int cc = 0; cc < PW; cc++) if (int'(HT[cc*HB +: HB]) > mx) mx = int'(HT[cc*HB +: HB]);
        return mx;
    endfunction
    localparam int MAXH = max_h0();                     // tallest column (stage 0)

    // ============================================================ datapath
    // col[s][c]: the dots of column c entering stage s (zero-filled above
    // its height).  fs/fc/hs/hc: sums/carries of the full/half adders.
    logic [MAXH-1:0] col [0:NS][0:PW-1];
    logic [MAXH-1:0] fs  [0:NS-1][0:PW-1];
    logic [MAXH-1:0] fc  [0:NS-1][0:PW-1];
    logic [MAXH-1:0] hs  [0:NS-1][0:PW-1];
    logic [MAXH-1:0] hc  [0:NS-1][0:PW-1];

    genvar s, c, b, k, j;
    generate
        // -------------------------------- stage 0: the partial-product dots
        for (c = 0; c < PW; c++) begin : g_pp
            localparam int H0 = int'(HT[c*HB +: HB]);
            for (j = 0; j < WQ; j++) begin : g_row
                if (c - j >= 0 && c - j < WM) begin : g_dot
                    if (negative(c - j, j)) begin : g_inv
                        assign col[0][c][j - jmin(c)] = ~(m[c - j] & q[j]);
                    end else begin : g_pos
                        assign col[0][c][j - jmin(c)] = m[c - j] & q[j];
                    end
                end
            end
            if (BW_CONST[c]) begin : g_const
                assign col[0][c][npp(c)] = 1'b1;
            end
            if (H0 < MAXH) begin : g_zero               // empty slots above the dots
                assign col[0][c][MAXH-1:H0] = '0;
            end
        end

        // ----------------------------------------------- reduction stages
        for (s = 0; s < NS; s++) begin : g_stage
            for (c = 0; c < PW; c++) begin : g_col
                localparam int H  = int'(HT [(s*PW+c)*HB +: HB]);
                localparam int F  = int'(NFA[(s*PW+c)*HB +: HB]);
                localparam int A  = int'(NHA[(s*PW+c)*HB +: HB]);
                localparam int FP = (c > 0) ? int'(NFA[(s*PW+c-1)*HB +: HB]) : 0;
                localparam int AP = (c > 0) ? int'(NHA[(s*PW+c-1)*HB +: HB]) : 0;
                localparam int NP = H - 3 * F - 2 * A;      // dots passed through

                for (k = 0; k < F; k++) begin : g_fa        // full adders
                    wire x0 = col[s][c][3*k];
                    wire x1 = col[s][c][3*k+1];
                    wire x2 = col[s][c][3*k+2];
                    assign fs[s][c][k] = x0 ^ x1 ^ x2;
                    assign fc[s][c][k] = (x0 & x1) | (x0 & x2) | (x1 & x2);
                end
                for (k = 0; k < A; k++) begin : g_ha        // half adders
                    wire y0 = col[s][c][3*F+2*k];
                    wire y1 = col[s][c][3*F+2*k+1];
                    assign hs[s][c][k] = y0 ^ y1;
                    assign hc[s][c][k] = y0 & y1;
                end
                // unused adder outputs are 0 (F, A < MAXH always)
                assign fs[s][c][MAXH-1:F] = '0;
                assign fc[s][c][MAXH-1:F] = '0;
                assign hs[s][c][MAXH-1:A] = '0;
                assign hc[s][c][MAXH-1:A] = '0;

                // next column, packed from the bottom:
                //   [pass-through dots | FA sums | HA sums | FA carries | HA carries]
                //   (carries come from column c-1).  Every piece is zero above its
                //   own length, so shifting each into place and OR-ing them is pure
                //   wiring - one statement per column instead of one generate
                //   block per bit (which made elaboration very slow).
                if (c > 0) begin : g_next
                    assign col[s+1][c] = (col[s][c] >> (3*F + 2*A))
                                       | (fs[s][c]   << NP)
                                       | (hs[s][c]   << (NP + F))
                                       | (fc[s][c-1] << (NP + F + A))
                                       | (hc[s][c-1] << (NP + F + A + FP));
                end else begin : g_next0
                    assign col[s+1][c] = (col[s][c] >> (3*F + 2*A))
                                       | (fs[s][c]   << NP)
                                       | (hs[s][c]   << (NP + F));
                end
            end
        end
    endgenerate

    // ------------------------------------------ final carry-propagate adder
    logic [PW-1:0] row_x, row_y;
    generate
        for (c = 0; c < PW; c++) begin : g_final
            assign row_x[c] = col[NS][c][0];
            if (MAXH > 1) begin : g_y
                assign row_y[c] = col[NS][c][1];
            end else begin : g_y0
                assign row_y[c] = 1'b0;
            end
        end
    endgenerate

    assign p = row_x + row_y;

endmodule
