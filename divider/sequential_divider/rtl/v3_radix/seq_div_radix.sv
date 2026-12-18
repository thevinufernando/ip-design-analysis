// ============================================================================
// seq_div_radix.sv  -  sequential radix-2^K divider: K NON-RESTORING steps
//                      chained in ONE clock cycle (unsigned core)
// ----------------------------------------------------------------------------
//     q[WN-1:0] = n / d ,   r[WD-1:0] = n % d        (n: WN bits, d: WD bits)
//
// Same step as seq_div_nonrestoring, replicated K times per cycle:
//
//     rs[0] = R (register)
//     for j = 0 .. K-1:                         (combinational chain)
//         sub     = NOT sign(rs[j])             (+D if negative, -D otherwise)
//         rs[j+1] = 2*rs[j] + next dividend bit -/+ D
//         qbit[j] = NOT sign(rs[j+1])
//     R <= rs[K];  Q <= {Q << K, qbits}
//
// K quotient bits per cycle -> ceil(WN / K) iterations instead of WN, at the
// cost of K adders and a K-times longer critical path (each step's add/sub
// choice waits for the sign at the END of the previous step's carry chain).
// K = 1 is the plain non-restoring divider. This is the divider analogue of
// the radix-2^k sequential multiplier.
//
// When WN is not a multiple of K the dividend is zero-extended at the top to
// ITER*K bits: the extra leading zero bits produce leading zero quotient bits.
// Divide by zero: a registered dzero flag forces the quotient bits to 1 (see
// seq_div_nonrestoring.sv), r = n mod 2^WD.
// Final correction: one extra cycle adds D back when R ended negative.
//
// Timing: L = II = ceil(WN / K) + 2 (load + iterations + correction).
// ============================================================================
module seq_div_radix #(
    parameter int WN = 32,
    parameter int WD = 32,
    parameter int K  = 2            // quotient bits per cycle (1, 2, 4, 8)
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

    localparam int ITER = (WN + K - 1) / K;          // iterations
    localparam int WNP  = ITER * K;                  // padded dividend width
    localparam int CW   = (ITER > 1) ? $clog2(ITER) : 1;

    typedef enum logic [1:0] {S_IDLE, S_RUN, S_FIX, S_DONE} state_t;
    state_t st;

    logic [WD:0]    rem;     // partial remainder, two's complement
    logic [WNP-1:0] qr;      // dividend bits not yet used | quotient bits
    logic [WD-1:0]  dreg;
    logic [CW-1:0]  cnt;
    logic           last;
    logic           dzero;

    wire in_fire = in_valid & in_ready;

    // ---- K chained non-restoring steps --------------------------------------
    // One generate block per step, each with its own 1-bit `sub`. NOTE: the
    // carry-in must be a separate 1-bit signal: a cast like (WD+2)'(~x[WD])
    // makes its operand context-determined, so x[WD] is widened to WD+2 bits
    // BEFORE the inversion and ~0 becomes all ones (-1) instead of 1.
    logic [WD:0]  rs [0:K];      // partial remainder entering / leaving each step
    logic [K-1:0] qb;            // quotient bits of this cycle, MSB first

    assign rs[0] = rem;

    genvar j;
    generate
        for (j = 0; j < K; j++) begin : g_step
            logic          sub;
            logic [WD+1:0] x, dop, sum;
            assign sub   = ~rs[j][WD];                   // rs >= 0 -> subtract D
            assign x     = {rs[j], qr[WNP-1-j]};         // 2*rs + next dividend bit
            assign dop   = {2'b00, dreg} ^ {(WD+2){sub}};
            assign sum   = x + dop + (WD+2)'(sub);        // x -/+ D, one adder
            assign rs[j+1]   = sum[WD:0];
            assign qb[K-1-j] = ~sum[WD] | dzero;         // 1 when new rs >= 0
        end
    endgenerate

    // ---- correction (separate adder, S_FIX only) ------------------------------
    logic [WD:0] fixed;
    assign fixed = rem + {1'b0, dreg};

    // next value of the dividend/quotient shift register
    logic [WNP-1:0] qr_next;
    generate
        if (WNP == K) begin : g_one_iter
            assign qr_next = qb;
        end else begin : g_shift
            assign qr_next = {qr[WNP-K-1:0], qb};
        end
    endgenerate

    assign in_ready  = (st == S_IDLE) || (st == S_DONE && out_ready);
    assign out_valid = (st == S_DONE);
    assign q         = qr[WN-1:0];
    assign r         = rem[WD-1:0];

    always_ff @(posedge clk) begin
        if (rst) begin
            st <= S_IDLE;
        end else if (in_fire) begin
            rem   <= '0;
            qr    <= WNP'(n);               // zero-extended to ITER*K bits
            dreg  <= d;
            dzero <= (d == '0);
            cnt   <= '0;
            last  <= (ITER == 1);
            st    <= S_RUN;
        end else begin
            case (st)
                S_RUN: begin
                    rem  <= rs[K];
                    qr   <= qr_next;
                    cnt  <= cnt + 1'b1;
                    last <= (cnt == CW'(ITER - 2));
                    if (last) st <= S_FIX;
                end
                S_FIX: begin
                    if (rem[WD]) rem <= fixed;
                    st <= S_DONE;
                end
                S_DONE: if (out_ready) st <= S_IDLE;
                default: ;
            endcase
        end
    end

endmodule
