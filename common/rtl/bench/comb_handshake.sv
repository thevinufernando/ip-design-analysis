// ============================================================================
// comb_handshake.sv  -  standard-handshake wrapper for a COMBINATIONAL core
// ----------------------------------------------------------------------------
// Lets any purely combinational datapath (shift-and-add, later Wallace/Dadda
// trees, ...) be driven by bench_core.  The core sits OUTSIDE this module,
// between core_a/core_b and core_p, so the wrapper is reusable:
//
//     in_valid/a/b --> [a_q, b_q] --core_a/core_b--> (comb core) --core_p--> [p_q] --> out_valid/p
//
// Multicycle path
//   A wide combinational multiplier is much slower than the 50 MHz bench
//   clock (64-bit shift-and-add: ~100 ns).  Instead of slowing the clock,
//   the result register p_q is loaded COMB_CYCLES clock edges after a_q/b_q
//   were loaded, and the SDC tells the Timing Analyzer so:
//       set_multicycle_path -setup COMB_CYCLES  a_q/b_q -> p_q
//       set_multicycle_path -hold  COMB_CYCLES-1
//   (see the board SDC).  a_q/b_q are only loaded on an accept, so they are
//   stable for the whole COMB_CYCLES window.
//
// Timing seen by the bench (single, non-pipelined unit):
//   latency L  = COMB_CYCLES + 1 cycles (accept edge -> out_valid)
//   interval II = COMB_CYCLES + 1 cycles (a new input is accepted in the
//                 cycle the result is taken)
// ============================================================================
module comb_handshake #(
    parameter int WA          = 32,  // operand A width
    parameter int WB          = 32,  // operand B width
    parameter int WP          = 64,  // result width
    parameter int COMB_CYCLES = 1    // clock periods allowed for the comb core (>= 1)
) (
    input  logic          clk,
    input  logic          rst,
    // standard handshake (to bench_core)
    input  logic          in_valid,
    output logic          in_ready,
    input  logic [WA-1:0] a,
    input  logic [WB-1:0] b,
    output logic          out_valid,
    input  logic          out_ready,
    output logic [WP-1:0] p,
    // combinational core
    output logic [WA-1:0] core_a,
    output logic [WB-1:0] core_b,
    input  logic [WP-1:0] core_p
);

    // Register names a_q, b_q, p_q are used by the multicycle constraint.
    logic [WA-1:0] a_q;
    logic [WB-1:0] b_q;
    logic [WP-1:0] p_q;

    typedef enum logic [1:0] {S_IDLE, S_BUSY, S_OUT} state_t;
    state_t st;
    logic [7:0] cnt;  // edges left until p_q captures

    wire in_fire  = in_valid & in_ready;
    wire out_fire = out_valid & out_ready;

    assign in_ready  = (st == S_IDLE) || (st == S_OUT && out_ready);
    assign out_valid = (st == S_OUT);
    assign core_a    = a_q;
    assign core_b    = b_q;
    assign p         = p_q;

    always_ff @(posedge clk) begin
        if (in_fire) begin
            a_q <= a;
            b_q <= b;
        end
        if (st == S_BUSY && cnt == 8'd1)
            p_q <= core_p;  // COMB_CYCLES edges after a_q/b_q were loaded
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            st  <= S_IDLE;
            cnt <= '0;
        end else begin
            case (st)
                S_IDLE: if (in_fire) begin
                    st  <= S_BUSY;
                    cnt <= 8'(COMB_CYCLES);
                end
                S_BUSY: begin
                    cnt <= cnt - 1'b1;
                    if (cnt == 8'd1) st <= S_OUT;
                end
                S_OUT: begin
                    if (in_fire) begin          // take result and next input together
                        st  <= S_BUSY;
                        cnt <= 8'(COMB_CYCLES);
                    end else if (out_fire) begin
                        st <= S_IDLE;
                    end
                end
                default: st <= S_IDLE;
            endcase
        end
    end

endmodule
