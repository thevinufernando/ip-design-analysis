// ============================================================================
// seq_div_restoring.sv  -  sequential RESTORING divider (unsigned core)
// ----------------------------------------------------------------------------
//     q[WN-1:0] = n / d ,   r[WD-1:0] = n % d        (n: WN bits, d: WD bits)
//
// One stage of the combinational shift-and-subtract array, reused WN times:
//
//      +---------+   +--------------------+
//      | R (WD)  |<--| Q (WN): dividend   |  <- quotient bits enter here
//      +----+----+   +--------------------+
//           | {R, Q[WN-1]}  (bring down the next dividend bit)
//      +----v------------+
//      | x - D  (WD+1 b) |---- borrow ----> fits = ~borrow  (quotient bit)
//      +----+------------+
//           | fits ? diff : x      ("restore" = keep x when D did not fit)
//           v
//      R <= ...,   Q <= {Q[WN-2:0], fits}
//
// Q starts as the dividend: each cycle its MSB moves into the remainder and
// the new quotient bit enters at the bottom, so after WN cycles Q holds the
// quotient and R the remainder (one shift register, no separate dividend).
//
// Datapath per cycle: one (WD+1)-bit subtractor + one WD-bit multiplexer;
// the subtractor's borrow (end of its carry chain) drives every multiplexer
// bit, which is the critical path.
// Divide by zero (d = 0): every trial "fits" -> q = all ones, r = low WD bits
// of n, as in the combinational core (RISC-V result for WN <= WD).
//
// Timing: latency L = initiation interval II = WN + 1 (load + WN iterations).
// Handshake: in_valid/in_ready + n, d -> out_valid/out_ready + q, r.
// ============================================================================
module seq_div_restoring #(
    parameter int WN = 32,
    parameter int WD = 32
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

    localparam int CW = (WN > 1) ? $clog2(WN) : 1;

    typedef enum logic [1:0] {S_IDLE, S_RUN, S_DONE} state_t;
    state_t st;

    logic [WD-1:0] rem;      // partial remainder
    logic [WN-1:0] qr;       // dividend bits not yet used | quotient bits
    logic [WD-1:0] dreg;     // divisor
    logic [CW-1:0] cnt;
    logic          last;     // registered: this is the last iteration

    wire in_fire = in_valid & in_ready;

    // ---- one restoring step -------------------------------------------------
    logic [WD:0]   x;        // shifted partial remainder (WD+1 bits)
    logic [WD+1:0] diff;     // x - d, borrow in the MSB
    logic          fits;

    assign x    = {rem, qr[WN-1]};
    assign diff = {1'b0, x} - {2'b00, dreg};
    assign fits = ~diff[WD+1];

    assign in_ready  = (st == S_IDLE) || (st == S_DONE && out_ready);
    assign out_valid = (st == S_DONE);
    assign q         = qr;
    assign r         = rem;

    always_ff @(posedge clk) begin
        if (rst) begin
            st <= S_IDLE;
        end else if (in_fire) begin
            rem  <= '0;
            qr   <= n;
            dreg <= d;
            cnt  <= '0;
            last <= (WN == 1);
            st   <= S_RUN;
        end else begin
            case (st)
                S_RUN: begin
                    // both candidates are < d, so they fit in WD bits
                    rem  <= fits ? diff[WD-1:0] : x[WD-1:0];
                    qr   <= {qr[WN-2:0], fits};
                    cnt  <= cnt + 1'b1;
                    last <= (cnt == CW'(WN - 2));
                    if (last) st <= S_DONE;
                end
                S_DONE: if (out_ready) st <= S_IDLE;
                default: ;
            endcase
        end
    end

endmodule
