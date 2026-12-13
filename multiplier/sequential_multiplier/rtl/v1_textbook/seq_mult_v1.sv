// ============================================================================
// seq_mult_v1.sv  -  sequential shift-and-add multiplier, TEXTBOOK version
// ----------------------------------------------------------------------------
// The first hardware multiplier of Patterson & Hennessy, generalised to
// different operand widths.  One multiplier bit is processed per clock:
//
//      +-------------------+        +--------------+
//      | multiplicand (PW) |--<<1   | multiplier   |-->>1
//      +---------+---------+        +------+-------+
//                |                         | bit 0 = add?
//            +---v---+                     |
//            |  PW-bit adder  <-----------+
//            +---+---+
//                |
//      +---------v---------+
//      |   product  (PW)   |
//      +-------------------+          PW = WM + WQ
//
// Every cycle: if multiplier[0] then product += multiplicand;
//              multiplicand <<= 1; multiplier >>= 1.
// WQ iterations.  The multiplicand register and the adder are both PW =
// WM+WQ bits wide, although at most WM+1 of the adder bits do useful work in
// any cycle - the waste that version 2 removes.
//
// Signed (two's complement): the multiplicand is sign-extended to PW bits
// (M_SIGNED); the iteration of the multiplier's MSB SUBTRACTS (Q_SIGNED).
//
// Timing (standard handshake): the accept edge loads the registers, then WQ
// iteration cycles, then the result is held with out_valid = 1.
//     latency L = WQ + 1 cycles,  initiation interval II = WQ + 1
// (a new operand pair is accepted in the cycle the result is taken).
// ============================================================================
module seq_mult_v1 #(
    parameter int WM       = 32,   // multiplicand width
    parameter int WQ       = 8,    // multiplier width = number of iterations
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

    localparam int PW = WM + WQ;
    localparam int CW = $clog2(WQ);        // iteration counter width

    typedef enum logic [1:0] {S_IDLE, S_RUN, S_DONE} state_t;
    state_t st;

    logic [PW-1:0] mcand, prod;
    logic [WQ-1:0] mplier;
    logic [CW-1:0] cnt;

    logic last;                              // this is the final iteration (registered)

    wire in_fire = in_valid & in_ready;
    wire sub     = Q_SIGNED && last;        // MSB of a signed multiplier: weight -2^(WQ-1)

    // one PW-bit adder/subtractor
    // Add/subtract with ONE adder: x - y = x + ~y + 1, so invert the addend and
    // feed `sub` in as the carry.  The XOR merges into the LUT that already forms
    // the partial product (AND), so signed support costs almost nothing.
    // (Writing `sub ? x - y : x + y` makes synthesis build an adder AND a
    //  subtractor plus a multiplexer: +30 % LEs, -35 % Fmax for a 32x32 v2; v1 behaves the same.)
    // The add is only needed when multiplier[0] = 1; otherwise the product
    // register simply holds (mapped onto the register's clock enable - free).
    logic [PW-1:0] sum;
    assign sum = prod + (mcand ^ {PW{sub}}) + PW'(sub);

    assign in_ready  = (st == S_IDLE) || (st == S_DONE && out_ready);
    assign out_valid = (st == S_DONE);
    assign p         = prod;

    always_ff @(posedge clk) begin
        if (rst) begin
            st <= S_IDLE;
        end else begin
            if (in_fire) begin                               // load (from IDLE or DONE)
                mcand  <= {{WQ{M_SIGNED & m[WM-1]}}, m};
                mplier <= q;
                prod   <= '0;
                cnt    <= '0;
                last   <= (WQ == 1);
                st     <= S_RUN;
            end else begin
                case (st)
                    S_RUN: begin                             // one iteration per cycle
                        if (mplier[0]) prod <= sum;
                        mcand  <= mcand << 1;
                        mplier <= mplier >> 1;
                        cnt    <= cnt + 1'b1;
                        last   <= (cnt == CW'(WQ - 2));   // next iteration is the last
                        if (last) st <= S_DONE;
                    end
                    S_DONE: if (out_ready) st <= S_IDLE;
                    default: ;
                endcase
            end
        end
    end

endmodule
