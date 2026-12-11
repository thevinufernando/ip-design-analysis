// ============================================================================
// pll_phase_ctrl.sv  -  drives the PLL dynamic-phase-shift handshake
// ----------------------------------------------------------------------------
// Runs on the PLL's scanclk (= the 50 MHz bench clock). On `start` it
// performs `steps` single-tap shifts of counter COUNTER_SEL in direction
// `up`, one at a time:
//
//   set phasecounterselect/phaseupdown -> raise phasestep for 4 scanclk
//   cycles (the PLL needs >= 2; one assertion = exactly one step)
//   -> drop phasestep -> wait until phasedone is high again -> pos +/- 1
// phasedone's low pulse can be as short as half a scanclk period, so the
// FSM does not rely on seeing it; it only waits for phasedone = 1.
//
// `pos` tracks the absolute position modulo TAPS (1024 = one full 160 ns
// turn of the capture clock).  A watchdog flags `error` if the PLL never
// answers (e.g. wrong counter select).
// ============================================================================
module pll_phase_ctrl #(
    parameter logic [2:0] COUNTER_SEL = 3'b011,  // C1
    parameter int         TAPS        = 1024     // steps per full turn
) (
    input  logic        clk,           // = PLL scanclk
    input  logic        rst,
    input  logic        start,         // pulse: begin a stepping sequence
    input  logic        up,            // direction
    input  logic [15:0] steps,         // number of single-tap steps
    output logic        busy,
    output logic        error,
    output logic [15:0] pos,           // current position (mod TAPS)
    // PLL dynamic phase ports
    output logic [2:0]  phasecounterselect,
    output logic        phaseupdown,
    output logic        phasestep,
    input  logic        phasedone
);

    typedef enum logic [2:0] {S_IDLE, S_SETUP, S_STEP, S_WAIT_LOW, S_WAIT_HIGH, S_GAP} state_t;  // S_WAIT_LOW = settle
    state_t st;

    logic [15:0] left;
    logic [11:0] wdog;
    logic [3:0]  gap;
    logic        dir;
    logic [1:0]  done_sync;

    assign busy               = (st != S_IDLE);
    assign phasecounterselect = COUNTER_SEL;
    assign phaseupdown        = dir;

    always_ff @(posedge clk) done_sync <= {done_sync[0], phasedone};
    wire done_s = done_sync[1];

    always_ff @(posedge clk) begin
        if (rst) begin
            st        <= S_IDLE;
            phasestep <= 1'b0;
            left      <= '0;
            pos       <= '0;
            dir       <= 1'b1;
            error     <= 1'b0;
            wdog      <= '0;
            gap       <= '0;
        end else begin
            case (st)
                S_IDLE: begin
                    phasestep <= 1'b0;
                    if (start && steps != 0) begin
                        left  <= steps;
                        dir   <= up;
                        error <= 1'b0;
                        st    <= S_SETUP;
                    end
                end
                S_SETUP: begin                // select/direction stable 1 cycle first
                    wdog <= '0;
                    st   <= S_STEP;
                end
                S_STEP: begin                 // phasestep high for 4 cycles
                    phasestep <= 1'b1;
                    wdog      <= wdog + 1'b1;
                    if (wdog[1:0] == 2'd3) begin
                        phasestep <= 1'b0;
                        wdog      <= '0;
                        st        <= S_WAIT_LOW;
                    end
                end
                S_WAIT_LOW: begin             // settle time after the pulse
                    wdog <= wdog + 1'b1;
                    if (wdog[2:0] == 3'd7) begin
                        wdog <= '0;
                        st   <= S_WAIT_HIGH;
                    end
                end
                S_WAIT_HIGH: begin            // shift applied: phasedone high
                    wdog <= wdog + 1'b1;
                    if (done_s) begin
                        pos  <= dir ? ((pos == TAPS - 1) ? 16'd0 : pos + 1'b1)
                                    : ((pos == 0) ? 16'(TAPS - 1) : pos - 1'b1);
                        left <= left - 1'b1;
                        gap  <= '0;
                        st   <= S_GAP;
                    end else if (&wdog) begin
                        error <= 1'b1;
                        st    <= S_IDLE;
                    end
                end
                S_GAP: begin                  // keep pulses well apart
                    gap <= gap + 1'b1;
                    if (&gap) begin
                        wdog <= '0;
                        st   <= (left == 0) ? S_IDLE : S_STEP;
                    end
                end
                default: st <= S_IDLE;
            endcase
        end
    end

endmodule
