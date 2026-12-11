// ============================================================================
// tb_delay_probe.sv  -  comb_delay_probe + REAL altpll model (altera_mf)
// ----------------------------------------------------------------------------
// The combinational core is a behavioural multiplier with a known delay:
//     assign #(CORE_DELAY_NS) core_p = core_a * core_b;
// The test sweeps the capture phase through the PLL's dynamic phase shift
// (exactly as the host will on the board) and checks that the probe reports
//   * errors for windows shorter than CORE_DELAY_NS,
//   * no errors (and correct products) for longer windows,
// i.e. that the measured threshold equals the known delay within one sweep
// step.  Also checks phase stepping in both directions and the registers.
// Needs:  vsim -L altera_mf_ver
// ============================================================================
`timescale 1ps / 1ps

module tb_delay_probe;

    parameter int  WA            = 16;
    parameter int  WB            = 16;
    parameter int  CORE_DELAY_PS = 37000;
    parameter int  SWEEP_STEP    = 16;   // phase taps per sweep point (2.5 ns)
    parameter int  NVEC          = 12;   // vectors per sweep point
    parameter int  SEED          = 1;

    localparam int  WP      = WA + WB;
    localparam real STEP_NS = 0.15625;

    // ------------------------------------------------------------ clocks
    logic clk = 0, rst = 1;
    always #10000 clk = ~clk;   // 50 MHz

    logic       clk_launch, clk_cap, locked, phasestep, phaseupdown, phasedone;
    logic [2:0] phasecounterselect;

    pll_dynphase u_pll (
        .inclk(clk), .areset(1'b0),
        .clk_launch(clk_launch), .clk_cap(clk_cap), .locked(locked),
        .phasecounterselect(phasecounterselect), .phaseupdown(phaseupdown),
        .phasestep(phasestep), .phasedone(phasedone)
    );

    // ------------------------------------------------------------- probe
    logic           in_valid = 0, in_ready, out_valid;
    logic [WA-1:0]  a = 0;
    logic [WB-1:0]  b = 0;
    logic [WP:0]    p;
    logic [WA-1:0]  core_a;
    logic [WB-1:0]  core_b;
    logic [WP-1:0]  core_p;
    logic           bus_we = 0, bus_re = 0;
    logic [15:0]    bus_addr = 0;
    logic [31:0]    bus_wdata = 0, probe_rdata;

    comb_delay_probe #(.WA(WA), .WB(WB), .WP(WP)) dut (
        .clk(clk), .rst(rst),
        .in_valid(in_valid), .in_ready(in_ready), .a(a), .b(b),
        .out_valid(out_valid), .out_ready(1'b1), .p(p),
        .core_a(core_a), .core_b(core_b), .core_p(core_p),
        .clk_launch(clk_launch), .clk_cap(clk_cap), .pll_locked(locked),
        .phasecounterselect(phasecounterselect), .phaseupdown(phaseupdown),
        .phasestep(phasestep), .phasedone(phasedone),
        .bus_we(bus_we), .bus_re(bus_re), .bus_addr(bus_addr), .bus_wdata(bus_wdata),
        .probe_rdata(probe_rdata)
    );

    // behavioural core with a known propagation delay
    assign #(CORE_DELAY_PS) core_p = {{WB{1'b0}}, core_a} * {{WA{1'b0}}, core_b};

    // ------------------------------------------------------------ helpers
    int unsigned n_checks = 0, n_errors = 0;
    task automatic expect_true(input string what, input bit ok);
        n_checks++;
        if (!ok) begin
            n_errors++;
            if (n_errors <= 20) $display("ERROR: %s", what);
        end
    endtask

    task automatic bus_write(input logic [15:0] addr, input logic [31:0] d);
        @(negedge clk); bus_we = 1; bus_addr = addr; bus_wdata = d;
        @(negedge clk); bus_we = 0;
    endtask

    task automatic bus_read(input logic [15:0] addr, output logic [31:0] d);
        @(negedge clk); bus_re = 1; bus_addr = addr;
        @(negedge clk); bus_re = 0;
        @(negedge clk);              // data valid 2 cycles after bus_re
        d = probe_rdata;
    endtask

    task automatic phase_step(input int n, input bit up);
        logic [31:0] st;
        bus_write(16'h3003, {15'd0, up, 16'(n)});
        do bus_read(16'h3001, st); while (st[1]);
        expect_true("phase error flag", !st[2]);
    endtask

    task automatic send(input logic [WA-1:0] x, input logic [WB-1:0] y, output logic [WP:0] r);
        @(negedge clk); in_valid = 1; a = x; b = y;
        do @(posedge clk); while (!in_ready);
        @(negedge clk); in_valid = 0;
        while (!out_valid) @(negedge clk);
        r = p;
        @(negedge clk);
    endtask

    // ----------------------------------------------------------------- main
    initial begin
        logic [31:0] d, err, ref_err, vec, pos;
        logic [WP:0] r;
        int          first_pass, last_fail;
        real         thr_ns;

        void'($urandom(SEED));
        first_pass = -1;
        last_fail  = -1;
        $display("tb_delay_probe: %0dx%0d, core delay %.3f ns, sweep step %.3f ns",
                 WA, WB, CORE_DELAY_PS / 1000.0, SWEEP_STEP * STEP_NS);
        repeat (5) @(negedge clk);
        rst = 0;
        wait (locked === 1'b1);
        repeat (20) @(negedge clk);

        bus_read(16'h3000, d); expect_true("probe magic", d == 32'h9A5E_0001);
        bus_read(16'h3008, d); expect_true("TAPS", d == 1024);
        bus_read(16'h3001, d); expect_true("PLL locked flag", d[0]);

        // ------------------------------------------------ phase sweep
        for (int ps = 0; ps < 1024; ps += SWEEP_STEP) begin
            if (ps > 0) phase_step(SWEEP_STEP, 1'b1);
            bus_read(16'h3002, pos);
            expect_true($sformatf("PHASE_POS %0d != %0d", pos, ps), pos == ps);
            bus_write(16'h3004, 0);                         // clear counters
            for (int v = 0; v < NVEC; v++) begin
                logic [WA-1:0] x;
                logic [WB-1:0] y;
                x = WA'($urandom());
                y = WB'($urandom());
                send(x, y, r);
                if (ps * STEP_NS > CORE_DELAY_PS / 1000.0 + 2.0)  // clearly long enough
                    expect_true($sformatf("product at phase %0d", ps),
                                r[WP-1:0] == WP'(x) * WP'(y) && r[WP]);
            end
            bus_read(16'h3005, vec);
            bus_read(16'h3006, err);
            bus_read(16'h3007, ref_err);
            expect_true("VEC_CNT", vec == NVEC);
            if (err == 0 && first_pass < 0) first_pass = ps;
            if (err != 0) last_fail = ps;
            if (ps % 128 == 0 || (err == 0) != (first_pass >= 0 && ps > first_pass))
                $display("  phase %4d (%7.3f ns): errors %0d/%0d ref_err %0d",
                         ps, ps * STEP_NS, err, vec, ref_err);
        end

        // threshold: pass from first_pass on, fail at last_fail just below
        thr_ns = first_pass * STEP_NS;
        $display("  first passing window %.3f ns, last failing %.3f ns (core delay %.3f ns)",
                 thr_ns, last_fail * STEP_NS, CORE_DELAY_PS / 1000.0);
        expect_true("monotonic: last fail < first pass", last_fail < first_pass);
        expect_true("threshold within one sweep step of the real delay",
                    thr_ns >= CORE_DELAY_PS / 1000.0 &&
                    thr_ns <= CORE_DELAY_PS / 1000.0 + SWEEP_STEP * STEP_NS + 0.5);

        // ------------------------------------------ step back down
        phase_step(48, 1'b0);
        bus_read(16'h3002, pos);
        expect_true("step down position", pos == (1024 - SWEEP_STEP - 48 + 1024) % 1024);

        if (n_errors == 0)
            $display("TEST PASSED: tb_delay_probe WA=%0d WB=%0d vectors=%0d errors=0", WA, WB, n_checks);
        else
            $display("TEST FAILED: tb_delay_probe WA=%0d WB=%0d vectors=%0d errors=%0d",
                     WA, WB, n_checks, n_errors);
        $finish;
    end

    initial begin
        #50ms;
        $display("TEST FAILED: tb_delay_probe global timeout vectors=0 errors=1");
        $finish;
    end

endmodule
