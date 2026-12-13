// ============================================================================
// seq_mult_radix.sv  -  sequential shift-and-add multiplier, radix 2^K
//                       (K multiplier bits per clock cycle)
// ----------------------------------------------------------------------------
// Version 2 retires ONE multiplier bit per cycle with one adder.  Here the
// add-and-shift step is unrolled K times inside one cycle: K chained
// (WM+1)-bit adders consume K multiplier bits, so the multiplication takes
// WQ/K cycles instead of WQ.
//
//   hi --> [stage 0] --> [stage 1] --> ... --> [stage K-1] --> hi'
//            lo[0]         lo[1]                 lo[K-1]
//   each stage: t = h +/- (lo[j] ? multiplicand : 0);  bit t[0] retires,
//               h_next = t >> 1 (arithmetic when the multiplicand is signed)
//   lo' = {retired bits r[K-1:0], lo[WQ-1:K]}    (shift right by K)
//
// The parameter K spans the whole area/latency trade-off of shift-and-add:
//   K = 1   -> version 2 (one adder, WQ cycles)
//   K = WQ  -> the fully combinational array (WQ adders, 1 cycle)
// More adders per cycle = more area and a longer critical path (lower Fmax)
// but fewer cycles; the sweep shows where the time per product is lowest.
//
// Signed: the subtract of the multiplier's MSB happens in the LAST stage of
// the LAST cycle only.
// Requirement: WQ must be a multiple of K (true for 8/16/32/64/128 and
// K in {1, 2, 4, 8}).
// Timing: latency L = WQ/K + 1 cycles, initiation interval II = WQ/K + 1.
// ============================================================================
module seq_mult_radix #(
    parameter int WM       = 32,
    parameter int WQ       = 8,
    parameter bit M_SIGNED = 1'b0,
    parameter bit Q_SIGNED = 1'b0,
    parameter int K        = 2      // multiplier bits per cycle
) (
    input  logic             clk,
    input  logic             rst,
    input  logic             in_valid,
    output logic             in_ready,
    input  logic [WM-1:0]    m,
    input  logic [WQ-1:0]    q,
    output logic             out_valid,
    input  logic             out_ready,
    output logic [WM+WQ-1:0] p
);

    localparam int NC = WQ / K;                    // cycles per multiplication
    localparam int CW = (NC > 1) ? $clog2(NC) : 1;

    typedef enum logic [1:0] {S_IDLE, S_RUN, S_DONE} state_t;
    state_t st;

    logic [WM-1:0] mreg, hi;
    logic [WQ-1:0] lo;
    logic [CW-1:0] cnt;

    logic last_cycle;           // registered: final cycle of this multiplication

    wire in_fire = in_valid & in_ready;

    // ------------------------------------------- K chained add-shift stages
    logic [WM-1:0] h [0:K];     // running sum entering stage j
    logic [K-1:0]  r;           // bits retired this cycle (r[0] first = least significant)
    logic [WM:0]   m_ext;
    logic [WQ-1:0] lo_next;

    assign h[0]  = hi;
    assign m_ext = {M_SIGNED & mreg[WM-1], mreg};

    genvar j;
    generate
        for (j = 0; j < K; j++) begin : g_stage
            logic [WM:0] op_h, pp, t;
            logic        sub;
            assign sub  = Q_SIGNED && last_cycle && (j == K - 1);
            assign op_h = {M_SIGNED & h[j][WM-1], h[j]};
            assign pp   = lo[j] ? m_ext : '0;
            // one adder with carry-in for add/subtract (see seq_mult_v2.sv)
            assign t    = op_h + (pp ^ {(WM+1){sub}}) + (WM+1)'(sub);
            assign r[j]     = t[0];
            assign h[j+1]   = t[WM:1];
        end

        // lo shifts right by K; the K retired bits enter at the top
        if (K == WQ) begin : g_lo_full
            assign lo_next = r;
        end else begin : g_lo_shift
            assign lo_next = {r, lo[WQ-1:K]};
        end
    endgenerate

    assign in_ready  = (st == S_IDLE) || (st == S_DONE && out_ready);
    assign out_valid = (st == S_DONE);
    assign p         = {hi, lo};

    always_ff @(posedge clk) begin
        if (rst) begin
            st <= S_IDLE;
        end else begin
            if (in_fire) begin
                mreg <= m;
                hi   <= '0;
                lo   <= q;
                cnt  <= '0;
                last_cycle <= (NC == 1);
                st   <= S_RUN;
            end else begin
                case (st)
                    S_RUN: begin
                        hi  <= h[K];
                        lo  <= lo_next;
                        cnt <= cnt + 1'b1;
                        last_cycle <= (cnt == CW'(NC - 2));
                        if (last_cycle) st <= S_DONE;
                    end
                    S_DONE: if (out_ready) st <= S_IDLE;
                    default: ;
                endcase
            end
        end
    end

endmodule
