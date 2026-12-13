// ============================================================================
// seq_mult_v2.sv  -  sequential shift-and-add multiplier, SINGLE-ADDER version
// ----------------------------------------------------------------------------
// The refined Patterson & Hennessy multiplier.  Two observations shrink v1:
//   1. The multiplicand never needs to move: shift the PRODUCT right instead,
//      so the adder only spans WM+1 bits (the part of the sum that changes).
//   2. The low product bits are final once produced, and the multiplier bits
//      are consumed one per cycle - so the multiplier can live in the low half
//      of the product register and be shifted out as product bits shift in.
//
//      +------------+
//      | multiplicand (WM, fixed)
//      +-----+------+
//            |            lo[0] = add?
//      +-----v------+   <--------------+
//      | (WM+1)-bit |                  |
//      |   adder    |                  |
//      +-----+------+                  |
//            | t                       |
//      +-----v------------+------------+-----+
//      |   hi  (WM bits)  |  lo (WQ bits)    |  -> shifts right by 1 per cycle
//      +------------------+------------------+
//        product[WM+WQ-1:WQ]   starts as the multiplier, ends as product[WQ-1:0]
//
// Each cycle:  t = hi +/- (lo[0] ? multiplicand : 0)           (WM+1 bits)
//              {hi, lo} <= {t, lo[WQ-1:1]}     (t[0] enters lo from the top)
// This is exactly one stage of the combinational RSHIFT array, reused WQ times.
//
// Signed: hi is extended arithmetically when the multiplicand is signed
// (M_SIGNED); the iteration of the multiplier's MSB subtracts (Q_SIGNED).
//
// Timing: latency L = WQ + 1 cycles, initiation interval II = WQ + 1.
// ============================================================================
module seq_mult_v2 #(
    parameter int WM       = 32,
    parameter int WQ       = 8,
    parameter bit M_SIGNED = 1'b0,
    parameter bit Q_SIGNED = 1'b0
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

    localparam int CW = $clog2(WQ);

    typedef enum logic [1:0] {S_IDLE, S_RUN, S_DONE} state_t;
    state_t st;

    logic [WM-1:0] mreg;   // multiplicand
    logic [WM-1:0] hi;     // upper product half (running sum)
    logic [WQ-1:0] lo;     // multiplier bits not yet used | finished product bits
    logic [CW-1:0] cnt;

    // `last` is registered (computed one cycle early) so that `sub` comes
    // straight from a flip-flop and adds no logic level in front of the adder
    logic last;

    wire in_fire = in_valid & in_ready;
    wire sub     = Q_SIGNED && last;

    // the single (WM+1)-bit adder/subtractor
    // Add/subtract with ONE adder: x - y = x + ~y + 1, so invert the addend and
    // feed `sub` in as the carry.  The XOR merges into the LUT that already forms
    // the partial product (AND), so signed support costs almost nothing.
    // (Writing `sub ? x - y : x + y` makes synthesis build an adder AND a
    //  subtractor plus a multiplexer: +30 % LEs, -35 % Fmax for a 32x32 v2.)
    logic [WM:0] op_hi, pp, t;
    assign op_hi = {M_SIGNED & hi[WM-1], hi};
    assign pp    = lo[0] ? {M_SIGNED & mreg[WM-1], mreg} : '0;
    assign t     = op_hi + (pp ^ {(WM+1){sub}}) + (WM+1)'(sub);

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
                last <= (WQ == 1);
                st   <= S_RUN;
            end else begin
                case (st)
                    S_RUN: begin
                        hi  <= t[WM:1];
                        lo   <= {t[0], lo[WQ-1:1]};
                        cnt  <= cnt + 1'b1;
                        last <= (cnt == CW'(WQ - 2));
                        if (last) st <= S_DONE;
                    end
                    S_DONE: if (out_ready) st <= S_IDLE;
                    default: ;
                endcase
            end
        end
    end

endmodule
