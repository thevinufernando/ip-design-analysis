// ============================================================================
// tb_bench_core.sv  -  verifies bench_core through its register bus
// ----------------------------------------------------------------------------
// DUT = tb_dut_model (configurable LATENCY / II).  Checks:
//   1. identification registers + scratch register
//   2. single operations: result and LAT_CYC == LATENCY
//   3. bursts (NVEC vectors and a full-depth burst): every result, and
//      BURST_CYC == (N-1)*II + LATENCY + 1, FIRST_LAT, STALL_CYC
//   4. (LATENCY >= 8) watchdog timeout, spurious-output flag, DUT soft reset
// COMB_CYCLES > 0 replaces the model by comb_handshake + a behavioural
// combinational multiplier; LATENCY and II must then be COMB_CYCLES + 1.
// ============================================================================
`timescale 1ns / 1ps

module tb_bench_core;
    import bench_pkg::*;

    parameter int OPW     = 32;
    parameter int LATENCY = 3;
    parameter int II      = 1;
    parameter bit SIGNED  = 1'b0;
    parameter int NVEC    = 37;
    parameter int COMB_CYCLES = 0;   // >0: DUT = comb_handshake + comb multiplier
    parameter int SEED    = 1;

    localparam int RESW      = 2 * OPW;
    localparam int VEC_AW    = 8;
    localparam int OPW_WORDS = (OPW + 31) / 32;
    localparam int RES_WORDS = (RESW + 31) / 32;

    // --------------------------------------------------------------- clock
    logic clk = 0, rst = 1;
    always #10 clk = ~clk;  // 50 MHz

    // ----------------------------------------------------------------- bus
    logic        bus_we = 0, bus_re = 0;
    logic [15:0] bus_addr = 0;
    logic [31:0] bus_wdata = 0, bus_rdata;
    logic        bus_rvalid;

    // ----------------------------------------------------------------- DUT
    logic            dut_rst, in_valid, in_ready, out_valid, out_ready;
    logic [OPW-1:0]  a, b;
    logic [RESW-1:0] res;
    logic            busy, done, error;

    bench_core #(
        .OPW(OPW), .RESW(RESW), .VEC_AW(VEC_AW), .CLK_HZ(50_000_000),
        .DUT_CODE(DUT_MULTIPLIER), .VARIANT(8'h5A), .DUT_SIGNED(SIGNED), .DUT_WIDTH(OPW)
    ) u_bench (
        .clk(clk), .rst(rst),
        .bus_we(bus_we), .bus_re(bus_re), .bus_addr(bus_addr), .bus_wdata(bus_wdata),
        .bus_rdata(bus_rdata), .bus_rvalid(bus_rvalid),
        .dut_rst(dut_rst), .dut_in_valid(in_valid), .dut_in_ready(in_ready),
        .dut_a(a), .dut_b(b), .dut_out_valid(out_valid), .dut_out_ready(out_ready),
        .dut_res(res), .busy(busy), .done(done), .error(error)
    );

    generate
        if (COMB_CYCLES == 0) begin : g_model
            tb_dut_model #(
                .OPW(OPW), .RESW(RESW), .LATENCY(LATENCY), .II(II), .SIGNED(SIGNED)
            ) u_model (
                .clk(clk), .rst(rst | dut_rst),
                .in_valid(in_valid), .in_ready(in_ready), .a(a), .b(b),
                .out_valid(out_valid), .out_ready(out_ready), .res(res)
            );
        end else begin : g_comb
            logic [OPW-1:0]  core_a, core_b;
            logic [RESW-1:0] core_p;
            comb_handshake #(
                .WA(OPW), .WB(OPW), .WP(RESW), .COMB_CYCLES(COMB_CYCLES)
            ) u_hs (
                .clk(clk), .rst(rst | dut_rst),
                .in_valid(in_valid), .in_ready(in_ready), .a(a), .b(b),
                .out_valid(out_valid), .out_ready(out_ready), .p(res),
                .core_a(core_a), .core_b(core_b), .core_p(core_p)
            );
            assign core_p = golden(core_a, core_b);  // behavioural comb core
        end
    endgenerate

    // ------------------------------------------------------------ helpers
    int unsigned n_checks = 0, n_errors = 0;

    task automatic expect_eq(input string what, input logic [255:0] got, input logic [255:0] exp);
        n_checks++;
        if (got !== exp) begin
            n_errors++;
            if (n_errors <= 20) $display("ERROR %s: got %h expected %h", what, got, exp);
        end
    endtask

    // Drive on the falling edge, the bench samples on the rising edge.
    task automatic bus_write(input logic [15:0] addr, input logic [31:0] data);
        @(negedge clk);
        bus_we = 1; bus_addr = addr; bus_wdata = data;
        @(negedge clk);
        bus_we = 0;
    endtask

    task automatic bus_read(input logic [15:0] addr, output logic [31:0] data);
        @(negedge clk);
        bus_re = 1; bus_addr = addr;
        @(negedge clk);
        bus_re = 0;
        while (!bus_rvalid) @(negedge clk);
        data = bus_rdata;
    endtask

    function automatic logic [RESW-1:0] golden(input logic [OPW-1:0] x, input logic [OPW-1:0] y);
        logic [RESW-1:0] xe, ye;
        xe = SIGNED ? {{(RESW-OPW){x[OPW-1]}}, x} : {{(RESW-OPW){1'b0}}, x};
        ye = SIGNED ? {{(RESW-OPW){y[OPW-1]}}, y} : {{(RESW-OPW){1'b0}}, y};
        return xe * ye;
    endfunction

    function automatic logic [OPW-1:0] rand_op();
        logic [159:0] r;
        for (int k = 0; k < 5; k++) r[k*32+:32] = $urandom();
        return r[OPW-1:0];
    endfunction

    task automatic wait_done(input int max_cycles, output logic [31:0] status);
        int n = 0;
        do begin
            bus_read(A_STATUS, status);
            n++;
        end while (status[0] && n < max_cycles);
    endtask

    // single operation through the A/B/RESULT registers
    task automatic single_op(input logic [OPW-1:0] x, input logic [OPW-1:0] y);
        logic [OPW_WORDS*32-1:0] xw, yw;
        logic [RES_WORDS*32-1:0] r;
        logic [31:0]             d, status;
        xw = {{(OPW_WORDS*32-OPW){1'b0}}, x};
        yw = {{(OPW_WORDS*32-OPW){1'b0}}, y};
        for (int w = 0; w < OPW_WORDS; w++) begin
            bus_write(A_OP_A + w, xw[w*32+:32]);
            bus_write(A_OP_B + w, yw[w*32+:32]);
        end
        bus_write(A_CTRL, 32'h1);
        wait_done(10000, status);
        expect_eq("single status", status[2:0], 3'b010);
        for (int w = 0; w < RES_WORDS; w++) begin
            bus_read(A_RESULT + w, d);
            r[w*32+:32] = d;
        end
        expect_eq($sformatf("single %h*%h", x, y), r[RESW-1:0], golden(x, y));
        bus_read(A_LAT_CYC, d);
        expect_eq("LAT_CYC", d, LATENCY);
    endtask

    // burst of n vectors through the vector RAMs
    task automatic burst(input int n);
        logic [OPW-1:0]          xs [], ys [];
        logic [OPW_WORDS*32-1:0] xw, yw;
        logic [RES_WORDS*32-1:0] r;
        logic [31:0]             d, status;
        xs = new[n];
        ys = new[n];
        for (int i = 0; i < n; i++) begin
            xs[i] = rand_op();
            ys[i] = rand_op();
            xw = {{(OPW_WORDS*32-OPW){1'b0}}, xs[i]};
            yw = {{(OPW_WORDS*32-OPW){1'b0}}, ys[i]};
            for (int w = 0; w < OPW_WORDS; w++) begin
                bus_write(16'h1000 + i*8 + w,     xw[w*32+:32]);
                bus_write(16'h1000 + i*8 + 4 + w, yw[w*32+:32]);
            end
        end
        // operand RAM read-back of the last vector
        bus_read(16'h1000 + (n-1)*8, d);
        expect_eq("opram readback", d, xw[31:0]);

        bus_write(A_BURST_N, n);
        bus_write(A_CTRL, 32'h2);
        wait_done(100000, status);
        expect_eq("burst status", status[3:0], 4'b1010);
        for (int i = 0; i < n; i++) begin
            for (int w = 0; w < RES_WORDS; w++) begin
                bus_read(16'h2000 + i*8 + w, d);
                r[w*32+:32] = d;
            end
            expect_eq($sformatf("burst[%0d]", i), r[RESW-1:0], golden(xs[i], ys[i]));
        end
        bus_read(A_BURST_CYC, d);
        expect_eq("BURST_CYC", d, (n-1)*II + LATENCY + 1);
        bus_read(A_FIRST_LAT, d);
        expect_eq("FIRST_LAT", d, LATENCY);
        bus_read(A_STALL_CYC, d);
        expect_eq("STALL_CYC", d, (n-1)*(II-1));
        $display("  burst N=%0d: BURST_CYC=%0d (%.3f ops/cycle)", n, (n-1)*II + LATENCY + 1,
                 real'(n) / real'((n-1)*II + LATENCY + 1));
    endtask

    // ---------------------------------------------------------------- main
    initial begin
        logic [31:0] d, status;
        void'($urandom(SEED));
        $display("tb_bench_core: OPW=%0d LATENCY=%0d II=%0d SIGNED=%0d", OPW, LATENCY, II, SIGNED);
        repeat (5) @(negedge clk);
        rst = 0;

        // 1. identification
        bus_read(A_ID, d);       expect_eq("ID", d, BENCH_MAGIC);
        bus_read(A_DUT_INFO, d); expect_eq("DUT_INFO", d, {DUT_MULTIPLIER, 8'h5A, SIGNED, 6'd0, 9'(OPW)});
        bus_read(A_CLK_HZ, d);   expect_eq("CLK_HZ", d, 50_000_000);
        bus_read(A_CAPS, d);     expect_eq("CAPS", d, {8'(VEC_AW), 8'(RES_WORDS), 8'(OPW_WORDS), BENCH_VERSION});
        bus_read(A_DUT_INFO2, d); expect_eq("DUT_INFO2", d, {8'd0, 8'h00, SIGNED, 6'd0, 9'(OPW)});
        bus_write(A_SCRATCH, 32'hCAFE_F00D);
        bus_read(A_SCRATCH, d);  expect_eq("SCRATCH", d, 32'hCAFE_F00D);

        // 2. single operations
        single_op('0, '0);
        single_op('1, '1);
        single_op({1'b1, {(OPW-1){1'b0}}}, {1'b1, {(OPW-1){1'b0}}});
        repeat (20) single_op(rand_op(), rand_op());

        // 3. bursts
        burst(NVEC);
        burst(1);
        burst(1 << VEC_AW);

        // 4. watchdog / spurious / soft reset
        if (LATENCY >= 8) begin
            bus_write(A_TIMEOUT, 4);
            bus_write(A_CTRL, 32'h1);
            wait_done(1000, status);
            expect_eq("timeout flag", status[2], 1'b1);
            repeat (LATENCY + 4) @(negedge clk);           // late result arrives
            bus_read(A_STATUS, status);
            expect_eq("spurious flag", status[4], 1'b1);
            bus_write(A_CTRL, 32'hC);                      // clear + DUT reset
            bus_read(A_STATUS, status);
            expect_eq("cleared", status[4:0], 5'b0);
            bus_write(A_TIMEOUT, DEFAULT_TIMEOUT);
            single_op(rand_op(), rand_op());
        end

        if (n_errors == 0)
            $display("TEST PASSED: tb_bench_core OPW=%0d LATENCY=%0d II=%0d vectors=%0d errors=0",
                     OPW, LATENCY, II, n_checks);
        else
            $display("TEST FAILED: tb_bench_core OPW=%0d LATENCY=%0d II=%0d vectors=%0d errors=%0d",
                     OPW, LATENCY, II, n_checks, n_errors);
        $finish;
    end

    initial begin
        #200ms;
        $display("TEST FAILED: tb_bench_core global timeout vectors=0 errors=1");
        $finish;
    end

endmodule
