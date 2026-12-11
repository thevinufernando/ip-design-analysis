// ============================================================================
// comb_delay_probe.sv  -  measures the REAL propagation delay of a
//                         combinational core on the FPGA
// ----------------------------------------------------------------------------
// Drop-in replacement for comb_handshake (same standard handshake towards
// bench_core).  Idea: launch a new input vector on a clock edge, capture the
// core output with a second clock whose phase phi can be moved at runtime,
// and check whether the capture was already correct.  Sweeping phi finds the
// smallest window that gives correct results = measured delay.
//
//   clk_launch (6.25 MHz)   ___|^^^^^^^|_______________|^^^^^^ ...  edge L
//   clk_cap    (phase phi)  _______|^^^^^^^|_______________|^^^ ...  edge L+phi
//   a_l/b_l --> combinational core --> p_c captured at L+phi
//
//   window = phi (0 .. 160 ns, steps of 156.25 ps, see pll_dynphase.sv)
//
// Per vector (all bookkeeping in the 50 MHz bench clock domain `clk`):
//   1. accept a, b -> a_next/b_next, toggle t_next
//   2. the next clk_launch edge L loads a_l/b_l/t_l (launch registers)
//   3. clk sees t_l change at edge L+20 ns (STA-checked related clocks), so
//      it knows exactly when L was
//   4. sample1: at clk edge L + 20*M the capture register p_c holds the value
//      captured at L+phi  (M = floor(phi/20 ns) + 3 -> 40..60 ns after the
//      capture edge, far from any change of p_c)
//   5. sample2: 160 ns later, p_c holds the value captured at L+phi+160 ns,
//      which is certainly settled (core delay < 160 ns, inputs unchanged)
//   6. sample1 != sample2  ->  error for this vector (counted on-chip)
//
// Reference path: the toggle t_l is captured by the same capture clock
// (t_c) through no logic at all, i.e. tCO + routing + tSU + clock skew only.
// Its pass/fail threshold is the measurement OFFSET; the core's own logic
// delay ~ threshold(core) - threshold(reference).
//
// Each vector is launched from the previous one, so delays are measured for
// realistic input transitions (the delay depends on which bits toggle).
//
// Result returned to the bench: {ref_ok, sample1}  (WP+1 bits).
// Registers (word addresses, region 0x3xxx of the bench bus):
//   0x3000 ID        R  0x9A5E0001
//   0x3001 STATUS    R  [0] PLL locked [1] phase busy [2] phase error [3] probe busy
//   0x3002 PHASE_POS R  capture phase position, 0..TAPS-1 (step = STEP_FS)
//   0x3003 PHASE_CMD W  [15:0] steps, [16] 1 = later (+), 0 = earlier (-)
//   0x3004 CLEAR     W  clear the counters below
//   0x3005 VEC_CNT   R  vectors measured since CLEAR
//   0x3006 ERR_CNT   R  vectors with sample1 != sample2
//   0x3007 REF_ERR   R  vectors whose reference bit was not yet captured
//   0x3008 TAPS      R  steps per launch period (1024)
//   0x3009 STEP_FS   R  phase step in femtoseconds (156250)
//   0x3010.. ERR_MASK R  OR of (sample1 ^ sample2): which product bits failed
// Timing constraints (board SDC): clk_launch -> clk_cap and clk_cap -> clk
// are false paths (phi is dynamic; the protocol above guarantees margins).
// ============================================================================
module comb_delay_probe #(
    parameter int WA      = 32,
    parameter int WB      = 32,
    parameter int WP      = 64,
    parameter int TAPS    = 1024,
    parameter int STEP_FS = 156250
) (
    input  logic          clk,           // 50 MHz bench clock (= PLL scanclk)
    input  logic          rst,
    // standard handshake (bench side)
    input  logic          in_valid,
    output logic          in_ready,
    input  logic [WA-1:0] a,
    input  logic [WB-1:0] b,
    output logic          out_valid,
    input  logic          out_ready,
    output logic [WP:0]   p,             // {ref_ok, captured product}
    // combinational core
    output logic [WA-1:0] core_a,
    output logic [WB-1:0] core_b,
    input  logic [WP-1:0] core_p,
    // PLL
    input  logic          clk_launch,
    input  logic          clk_cap,
    input  logic          pll_locked,
    output logic [2:0]    phasecounterselect,
    output logic          phaseupdown,
    output logic          phasestep,
    input  logic          phasedone,
    // bench bus (read data timed like bench_core: valid 2 cycles after bus_re)
    input  logic          bus_we,
    input  logic          bus_re,
    input  logic [15:0]   bus_addr,
    input  logic [31:0]   bus_wdata,
    output logic [31:0]   probe_rdata
);

    localparam logic [31:0] PROBE_MAGIC = 32'h9A5E_0001;
    localparam int          MW = (WP + 31) / 32;   // ERR_MASK words

    // ================================================== launch domain
    logic [WA-1:0] a_next, a_l;
    logic [WB-1:0] b_next, b_l;
    logic          t_next, t_l;

    always_ff @(posedge clk_launch) begin
        a_l <= a_next;
        b_l <= b_next;
        t_l <= t_next;
    end
    assign core_a = a_l;
    assign core_b = b_l;

    // ================================================= capture domain
    logic [WP-1:0] p_c;
    logic          t_c;

    always_ff @(posedge clk_cap) begin
        p_c <= core_p;
        t_c <= t_l;      // reference path: no logic
    end

    // ===================================================== clk domain
    // ---------------------------------------------------- phase control
    logic        ph_start, ph_up, ph_busy, ph_err;
    logic [15:0] ph_steps, ph_pos;

    pll_phase_ctrl #(.COUNTER_SEL(3'b011), .TAPS(TAPS)) u_phase (
        .clk(clk), .rst(rst),
        .start(ph_start), .up(ph_up), .steps(ph_steps),
        .busy(ph_busy), .error(ph_err), .pos(ph_pos),
        .phasecounterselect(phasecounterselect), .phaseupdown(phaseupdown),
        .phasestep(phasestep), .phasedone(phasedone)
    );

    // --------------------------------------------------- measurement FSM
    typedef enum logic [1:0] {S_IDLE, S_LAUNCH, S_MEAS, S_OUT} state_t;
    state_t st;

    logic          t_l_s;            // t_l seen by clk (related clocks, STA checked)
    logic [4:0]    kc, m_sample;     // clk edges since launch edge L
    logic [WP-1:0] s1_p, s2_p;
    logic          s1_t;
    logic [31:0]   vec_cnt, err_cnt, ref_err;
    logic [MW*32-1:0] err_mask;
    logic [1:0]    lock_sync;

    always_ff @(posedge clk) begin
        t_l_s     <= t_l;
        lock_sync <= {lock_sync[0], pll_locked};
    end

    // sample1 at L + 20 ns * (floor(phi / 20 ns) + 3); 20 ns = TAPS/8 steps
    always_ff @(posedge clk)
        m_sample <= 5'(ph_pos / (TAPS / 8)) + 5'd3;

    assign in_ready  = (st == S_IDLE);
    assign out_valid = (st == S_OUT);

    wire clear_wr = bus_we && bus_addr == 16'h3004;

    always_ff @(posedge clk) begin
        if (rst) begin
            st       <= S_IDLE;
            t_next   <= 1'b0;
            kc       <= '0;
            vec_cnt  <= '0;
            err_cnt  <= '0;
            ref_err  <= '0;
            err_mask <= '0;
        end else begin
            case (st)
                S_IDLE: if (in_valid) begin
                    a_next <= a;
                    b_next <= b;
                    t_next <= ~t_next;
                    st     <= S_LAUNCH;
                end
                S_LAUNCH: if (t_l_s == t_next) begin   // this edge = L + 40 ns
                    kc <= 5'd3;
                    st <= S_MEAS;
                end
                S_MEAS: begin
                    kc <= kc + 1'b1;
                    if (kc == m_sample) begin
                        s1_p <= p_c;
                        s1_t <= t_c;
                    end
                    if (kc == m_sample + 5'd8) begin      // 160 ns later
                        s2_p <= p_c;
                        st   <= S_OUT;
                    end
                end
                S_OUT: if (out_ready) begin
                    vec_cnt <= vec_cnt + 1'b1;
                    if (s1_p != s2_p)   err_cnt <= err_cnt + 1'b1;
                    if (s1_t != t_next) ref_err <= ref_err + 1'b1;
                    err_mask <= err_mask | {{(MW*32-WP){1'b0}}, s1_p ^ s2_p};
                    st <= S_IDLE;
                end
                default: st <= S_IDLE;
            endcase
            if (clear_wr) begin
                vec_cnt  <= '0;
                err_cnt  <= '0;
                ref_err  <= '0;
                err_mask <= '0;
            end
        end
    end

    assign p = {s1_t == t_next, s1_p};

    // --------------------------------------------------------- registers
    assign ph_start = bus_we && bus_addr == 16'h3003;
    assign ph_steps = bus_wdata[15:0];
    assign ph_up    = bus_wdata[16];

    logic [31:0] reg_q;
    logic        re_d1;
    logic [15:0] addr_d1;

    always_ff @(posedge clk) begin
        reg_q <= '0;
        case (bus_addr)
            16'h3000: reg_q <= PROBE_MAGIC;
            16'h3001: reg_q <= {28'd0, st != S_IDLE, ph_err, ph_busy, lock_sync[1]};
            16'h3002: reg_q <= {16'd0, ph_pos};
            16'h3005: reg_q <= vec_cnt;
            16'h3006: reg_q <= err_cnt;
            16'h3007: reg_q <= ref_err;
            16'h3008: reg_q <= 32'(TAPS);
            16'h3009: reg_q <= 32'(STEP_FS);
            default:
                if (bus_addr[15:4] == 12'h301 && bus_addr[3:0] < MW)
                    reg_q <= err_mask[bus_addr[3:0]*32+:32];
        endcase
        re_d1       <= bus_re;
        addr_d1     <= bus_addr;
        probe_rdata <= (re_d1 && addr_d1[15:12] == 4'h3) ? reg_q : 32'd0;
    end

endmodule
