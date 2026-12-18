// ============================================================================
// mdiv_nr.sv  -  NEWTON-RAPHSON multiplicative divider (unsigned core)
// ----------------------------------------------------------------------------
//     q[WN-1:0] = n / d ,   r[WD-1:0] = n % d        (n: WN bits, d: WD bits)
//
// Division as multiplication by the reciprocal, q ~ n * (1/d):
//
//   1. normalize  s = leading zeros of d, dn = d << s  -> D = dn / 2^WD in [0.5, 1)
//                 D kept with F = WN + G fraction bits (rounded UP when F < WD,
//                 so 1/D is never overestimated)
//   2. table      X ~ 1/D from the P bits of D below its leading one
//                 (2^P entries, about P+1 correct bits)
//   3. iterate    X <- X * (2 - D*X)   - each step doubles the correct bits;
//                 IT steps until they cover the quotient (8 -> 16 -> 32 -> ...)
//                 2 multiplications per step, the second needs the first
//   4. estimate   q' = (n/2^WN) * X * 2^(WN+s-WD)  (truncated: never too large
//                 by more than the rounding of the last product)
//   5. correct    r = n - q'*d; while r < 0: q'--, r += d;
//                 while r >= d: q'++, r -= d  -> exact q and r for every input
//                 (the bit-accurate model scripts/mdiv_model.py needs at most
//                 one step on all tested inputs)
//
// All values are unsigned fixed-point integers with F fraction bits; every
// product is truncated back to F fraction bits. One multiplier unit
// (mdiv_mul_unit, MULT_ARCH 0 Dadda tree / 1 sequential radix-16) is shared by
// all IT*2 + 2 multiplications. The same arithmetic, step by step, is in
// scripts/mdiv_model.py (function divide, algo "nr").
//
// Divide by zero: q = all ones, r = n mod 2^WD (bypass, as the other dividers).
// Handshake: in_valid/in_ready + n, d -> out_valid/out_ready + q, r.
// Latency depends on the multiplier and on the 0-1 correction steps.
// ============================================================================
module mdiv_nr #(
    parameter int WN        = 32,
    parameter int WD        = 32,
    parameter int MULT_ARCH = 0,
    parameter int G         = 4,          // guard bits
    parameter int P         = 8           // table index bits
) (
    input  logic          clk,
    input  logic          rst,
    input  logic          in_valid,
    output logic          in_ready,
    input  logic [WN-1:0] n,
    input  logic [WD-1:0] d,
    output logic          out_valid,
    input  logic          out_ready,
    output logic [WN-1:0] q,
    output logic [WD-1:0] r
);

    // ---- derived widths --------------------------------------------------------
    localparam int F   = WN + G;                          // fraction bits
    localparam int XW  = F + 2;                           // values in [0, 4)
    localparam int MW0 = (F + 2 > WN + 1) ? ((F + 2 > WD) ? F + 2 : WD) : ((WN + 1 > WD) ? WN + 1 : WD);
    localparam int MW  = (MW0 + 3) / 4 * 4;               // multiple of 4 (radix-16 multiplier)
    localparam int TB  = P + 2;                           // table fraction bits
    localparam int SW  = $clog2(WD + 1);                  // leading-zero count width
    localparam int QW  = WN + 2;                          // quotient estimate width
    localparam int RW  = ((WN > WD) ? WN : WD) + 3;       // signed remainder width

    // iterations: the table gives ~P+1 bits, each step doubles them (minus one)
    function automatic int iterations();
        int bits, it;
        bits = P + 1;
        it   = 0;
        while (bits < WN + 1) begin
            bits = 2 * bits - 1;
            it   = it + 1;
        end
        return it;
    endfunction
    localparam int IT = iterations();

    // ---- reciprocal table, computed at ELABORATION time ----------------------------
    // X0[i] = round(2^TB / Dmid), Dmid = midpoint of the i-th interval of D:
    //       = round(2^(TB+P+2) / (2^(P+1) + 2i + 1)).
    // The integer division below runs in the compiler on constants (a constant
    // function with a genvar argument): no divider hardware is built.
    function automatic int x0_value(input int i);
        return ((2 ** (TB + P + 3)) / (2 ** (P + 1) + 2 * i + 1) + 1) / 2;
    endfunction

    logic [TB:0] rom [0:(2**P)-1];
    genvar gi;
    generate
        for (gi = 0; gi < 2 ** P; gi++) begin : g_rom
            assign rom[gi] = (TB+1)'(x0_value(gi));
        end
    endgenerate

    function automatic logic [SW-1:0] lzc(input logic [WD-1:0] v);   // leading zeros
        lzc = SW'(WD);
        for (int i = 0; i < WD; i++)
            if (v[i]) lzc = SW'(WD - 1 - i);
    endfunction

    // ---- state ---------------------------------------------------------------------
    typedef enum logic [3:0] {
        S_IDLE, S_LZC, S_NORM, S_PREP, S_ISSUE, S_WAIT, S_QSH, S_REM, S_CORR, S_DONE
    } state_t;
    typedef enum logic [1:0] {OP_DX, OP_XE, OP_NX, OP_QD} op_t;

    state_t st;
    op_t    op;
    logic [7:0]    it_cnt;
    logic [WN-1:0] n_r;
    logic [WD-1:0] d_r, dn;
    logic [SW-1:0] s_r;
    logic [F:0]    df;                 // D with F fraction bits (<= 1.0)
    logic [XW-1:0] x, e;               // reciprocal, correction factor 2 - D*X
    logic [QW-1:0] qe;                 // quotient (estimate, then exact)
    logic [RW-1:0] rem;                // signed remainder during correction

    wire in_fire = in_valid & in_ready;

    // ---- multiplier unit -------------------------------------------------------------
    logic            m_start, m_done;
    logic [MW-1:0]   m_a, m_b;
    logic [2*MW-1:0] m_p;

    mdiv_mul_unit #(.MW(MW), .MULT_ARCH(MULT_ARCH)) u_mul (
        .clk(clk), .rst(rst), .start(m_start), .a(m_a), .b(m_b), .done(m_done), .p(m_p)
    );

    // operands of the current multiplication
    logic [F-1:0] nf;
    assign nf = F'(n_r) << G;                            // n / 2^WN, F fraction bits

    always_comb begin
        m_a = '0;
        m_b = '0;
        case (op)
            OP_DX: begin m_a = MW'(df);  m_b = MW'(x); end
            OP_XE: begin m_a = MW'(x);   m_b = MW'(e); end
            OP_NX: begin m_a = MW'(nf);  m_b = MW'(x); end
            OP_QD: begin m_a = MW'(qe);  m_b = MW'(d_r); end
            default: ;
        endcase
    end
    assign m_start = (st == S_ISSUE);

    // product truncated back to F fraction bits
    logic [XW-1:0] p_f;
    assign p_f = m_p[F +: XW];

    // ---- normalization helpers -----------------------------------------------------------
    // D with F fraction bits from dn (WD bits, MSB set); round up when bits are lost
    logic [F:0]   df_next;
    logic [P-1:0] idx;
    generate
        if (F >= WD) begin : g_df_exact
            assign df_next = (F+1)'(dn) << (F - WD);
        end else begin : g_df_round
            assign df_next = (F+1)'(dn >> (WD - F)) + (F+1)'(|dn[WD-F-1:0]);
        end
        if (WD - 1 >= P) begin : g_idx
            assign idx = dn[WD-2 -: P];                  // P bits below the leading one
        end else begin : g_idx_pad
            assign idx = P'(dn[WD-2:0]) << (P - (WD - 1));
        end
    endgenerate

    // quotient estimate: product >> (2F - WN + WD - s), done in two parts
    localparam int QBASE = 2 * F - WN + 1;              // shift for s = WD - 1
    logic [QW-1:0] q_shifted;
    assign q_shifted = QW'((m_p >> QBASE) >> (WD - 1 - s_r));

    // ---- control ---------------------------------------------------------------------------
    assign in_ready  = (st == S_IDLE) || (st == S_DONE && out_ready);
    assign out_valid = (st == S_DONE);
    assign q         = qe[WN-1:0];
    assign r         = rem[WD-1:0];

    always_ff @(posedge clk) begin
        if (rst) begin
            st <= S_IDLE;
        end else if (in_fire) begin
            n_r <= n;
            d_r <= d;
            if (d == '0) begin                            // RISC-V divide by zero
                qe  <= '1;
                rem <= RW'(n[(WN < WD ? WN : WD)-1:0]);
                st  <= S_DONE;
            end else begin
                st <= S_LZC;
            end
        end else begin
            case (st)
                S_LZC:  begin s_r <= lzc(d_r);  st <= S_NORM; end
                S_NORM: begin dn  <= d_r << s_r; st <= S_PREP; end
                S_PREP: begin
                    df     <= df_next;
                    x      <= XW'(rom[idx]) << (F - TB);
                    it_cnt <= '0;
                    op     <= (IT == 0) ? OP_NX : OP_DX;
                    st     <= S_ISSUE;
                end
                S_ISSUE: st <= S_WAIT;
                S_WAIT: if (m_done) begin
                    case (op)
                        OP_DX: begin                              // e = 2 - D*X
                            e  <= (XW'(2) << F) - p_f;
                            op <= OP_XE;
                            st <= S_ISSUE;
                        end
                        OP_XE: begin                              // x = x * e
                            x      <= p_f;
                            it_cnt <= it_cnt + 1'b1;
                            op     <= (it_cnt == 8'(IT - 1)) ? OP_NX : OP_DX;
                            st     <= S_ISSUE;
                        end
                        OP_NX: st <= S_QSH;                       // q' = n * x, scaled
                        OP_QD: st <= S_REM;                       // product q' * d
                        default: ;
                    endcase
                end
                S_QSH: begin
                    qe <= q_shifted;
                    op <= OP_QD;
                    st <= S_ISSUE;
                end
                S_REM: begin                                      // r = n - q'*d
                    rem <= RW'(n_r) - m_p[RW-1:0];
                    st  <= S_CORR;
                end
                S_CORR: begin                                     // one step per cycle
                    if (rem[RW-1]) begin
                        qe  <= qe - 1'b1;
                        rem <= rem + RW'(d_r);
                    end else if (rem >= RW'(d_r)) begin
                        qe  <= qe + 1'b1;
                        rem <= rem - RW'(d_r);
                    end else begin
                        st <= S_DONE;
                    end
                end
                S_DONE: if (out_ready) st <= S_IDLE;
                default: ;
            endcase
        end
    end

endmodule
