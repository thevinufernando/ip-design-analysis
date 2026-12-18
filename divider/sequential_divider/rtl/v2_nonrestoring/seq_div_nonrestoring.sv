// ============================================================================
// seq_div_nonrestoring.sv  -  sequential NON-RESTORING divider (unsigned core)
// ----------------------------------------------------------------------------
//     q[WN-1:0] = n / d ,   r[WD-1:0] = n % d        (n: WN bits, d: WD bits)
//
// The restoring divider spends a multiplexer on every bit to undo ("restore")
// a subtraction that did not fit. The non-restoring divider never undoes it:
// it lets the partial remainder R go negative and repairs it in the NEXT step
// by adding the divisor instead of subtracting it:
//
//     R >= 0 :  R <= 2R + bit - D        (same as a restoring trial)
//     R <  0 :  R <= 2R + bit + D        (2(R + D) - D: the restore folded
//                                         into the next subtraction)
//     quotient bit = 1 when the new R >= 0
//
// Invariant -D <= R < D, so R needs WD+1 bits (two's complement) and the
// quotient bits come out directly in binary - they equal the restoring
// divider's bits (R >= 0 exactly when the restoring trial fitted).
//
// Add or subtract with ONE adder: x - D = x + ~D + 1, so the operand is
// XORed with `sub` and `sub` is the carry-in:  x + (D ^ {sub}) + sub.
// `sub` = NOT sign(R) comes straight from the R register, so the XOR merges
// into the LUT in front of the carry chain and there is no multiplexer after
// it (restoring: borrow -> multiplexer on every bit).
//
// After WN steps R may be negative (the last trial "did not fit"): one extra
// cycle adds D back. A separate WD-bit adder does it, so the main adder keeps
// its shifted operand (no input multiplexer on the critical path).
//
// Divide by zero (d = 0): every step subtracts 0, so R just collects the
// dividend bits. Once WN > WD a dividend bit reaches R's sign bit and the
// quotient bits would become 0, so a registered `dzero` flag forces them to 1:
// q = all ones, r = n mod 2^WD, as in the restoring core (the OR shares the LUT
// that already forms the quotient bit).
//
// Timing: L = II = WN + 2 (load + WN iterations + correction).
// Handshake: in_valid/in_ready + n, d -> out_valid/out_ready + q, r.
// ============================================================================
module seq_div_nonrestoring #(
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

    typedef enum logic [1:0] {S_IDLE, S_RUN, S_FIX, S_DONE} state_t;
    state_t st;

    logic [WD:0]   rem;      // partial remainder, two's complement, -D <= rem < D
    logic [WN-1:0] qr;       // dividend bits not yet used | quotient bits
    logic [WD-1:0] dreg;     // divisor
    logic [CW-1:0] cnt;
    logic          last;
    logic          dzero;    // registered: divisor is zero

    wire in_fire = in_valid & in_ready;

    // ---- one non-restoring step ---------------------------------------------
    // x = 2*rem + next dividend bit needs WD+2 bits; the result is back in
    // [-D, D) and fits WD+1 bits, so the top bit of the sum is dropped.
    logic          sub;
    logic [WD+1:0] x, dop, sum;

    assign sub = ~rem[WD];                              // rem >= 0 -> subtract
    assign x   = {rem, qr[WN-1]};
    assign dop = {2'b00, dreg} ^ {(WD+2){sub}};
    assign sum = x + dop + (WD+2)'(sub);

    // ---- correction (separate adder, used in S_FIX only) ---------------------
    logic [WD:0] fixed;
    assign fixed = rem + {1'b0, dreg};

    assign in_ready  = (st == S_IDLE) || (st == S_DONE && out_ready);
    assign out_valid = (st == S_DONE);
    assign q         = qr;
    assign r         = rem[WD-1:0];                     // >= 0 after S_FIX

    always_ff @(posedge clk) begin
        if (rst) begin
            st <= S_IDLE;
        end else if (in_fire) begin
            rem  <= '0;
            qr   <= n;
            dreg <= d;
            dzero <= (d == '0);
            cnt  <= '0;
            last <= (WN == 1);
            st   <= S_RUN;
        end else begin
            case (st)
                S_RUN: begin
                    rem  <= sum[WD:0];
                    qr   <= {qr[WN-2:0], ~sum[WD] | dzero};  // 1 when new rem >= 0
                    cnt  <= cnt + 1'b1;
                    last <= (cnt == CW'(WN - 2));
                    if (last) st <= S_FIX;
                end
                S_FIX: begin
                    if (rem[WD]) rem <= fixed;          // negative -> add D back
                    st <= S_DONE;
                end
                S_DONE: if (out_ready) st <= S_IDLE;
                default: ;
            endcase
        end
    end

endmodule
