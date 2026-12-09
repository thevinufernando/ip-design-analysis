// ============================================================================
// tb_jtag_bridge.sv  -  end-to-end test: JTAG scans -> bridge -> bench -> DUT
// ----------------------------------------------------------------------------
// Emulates what the quartus_stp host script does through the USB-Blaster:
// virtual IR scans select ADDR / WRITE / READ, 32-bit DR scans move data.
// TCK (6 MHz, like a USB-Blaster) is asynchronous to the 50 MHz bench clock,
// so this also exercises the clock-domain crossing in jtag_reg_bridge.
// ============================================================================
`timescale 1ns / 1ps

module tb_jtag_bridge;
    import bench_pkg::*;

    parameter int OPW     = 32;
    parameter int LATENCY = 5;
    parameter int II      = 5;
    parameter bit SIGNED  = 1'b1;
    parameter int SEED    = 1;

    localparam int RESW      = 2 * OPW;
    localparam int OPW_WORDS = (OPW + 31) / 32;
    localparam int RES_WORDS = (RESW + 31) / 32;
    localparam real TCK_HALF = 83.3;  // ~6 MHz
    localparam logic [1:0] IR_ID = 0, IR_ADDR = 1, IR_WRITE = 2, IR_READ = 3;

    logic clk = 0, rst = 1;
    always #10 clk = ~clk;

    // JTAG side
    logic       tck = 0, tdi = 0, tdo;
    logic [1:0] ir  = IR_ID;
    logic       cdr = 0, sdr = 0, udr = 0;

    // bus
    logic        bus_we, bus_re, bus_rvalid;
    logic [15:0] bus_addr;
    logic [31:0] bus_wdata, bus_rdata;

    // DUT
    logic            dut_rst, in_valid, in_ready, out_valid, out_ready;
    logic [OPW-1:0]  a, b;
    logic [RESW-1:0] res;
    logic            busy, done, error;

    jtag_reg_bridge u_bridge (
        .tck(tck), .tdi(tdi), .tdo(tdo), .ir_in(ir),
        .st_cdr(cdr), .st_sdr(sdr), .st_udr(udr),
        .clk(clk), .rst(rst),
        .bus_we(bus_we), .bus_re(bus_re), .bus_addr(bus_addr), .bus_wdata(bus_wdata),
        .bus_rdata(bus_rdata), .bus_rvalid(bus_rvalid)
    );

    bench_core #(
        .OPW(OPW), .RESW(RESW), .VEC_AW(8), .CLK_HZ(50_000_000),
        .DUT_CODE(DUT_MULTIPLIER), .VARIANT(8'h00), .DUT_SIGNED(SIGNED), .DUT_WIDTH(OPW)
    ) u_bench (
        .clk(clk), .rst(rst),
        .bus_we(bus_we), .bus_re(bus_re), .bus_addr(bus_addr), .bus_wdata(bus_wdata),
        .bus_rdata(bus_rdata), .bus_rvalid(bus_rvalid),
        .dut_rst(dut_rst), .dut_in_valid(in_valid), .dut_in_ready(in_ready),
        .dut_a(a), .dut_b(b), .dut_out_valid(out_valid), .dut_out_ready(out_ready),
        .dut_res(res), .busy(busy), .done(done), .error(error)
    );

    tb_dut_model #(
        .OPW(OPW), .RESW(RESW), .LATENCY(LATENCY), .II(II), .SIGNED(SIGNED)
    ) u_model (
        .clk(clk), .rst(rst | dut_rst),
        .in_valid(in_valid), .in_ready(in_ready), .a(a), .b(b),
        .out_valid(out_valid), .out_ready(out_ready), .res(res)
    );

    // ------------------------------------------------------- JTAG driver
    // TAP-like behaviour: state signals change after the falling edge and are
    // acted upon at the rising edge, as in the real sld_virtual_jtag.
    task automatic tck_cycle();
        #(TCK_HALF) tck = 1;
        #(TCK_HALF) tck = 0;
    endtask

    task automatic ir_scan(input logic [1:0] v);
        repeat (6) tck_cycle();   // Select-DR, Select-IR, Capture-IR, Shift-IR ...
        ir = v;
        repeat (6) tck_cycle();   // ... Exit1-IR, Update-IR, Run-Test/Idle
    endtask

    task automatic dr_scan(input logic [31:0] din, output logic [31:0] dout);
        tck_cycle();                         // Select-DR
        cdr = 1; tck_cycle(); cdr = 0;       // Capture-DR
        sdr = 1;
        for (int i = 0; i < 32; i++) begin   // Shift-DR, LSB first
            tdi     = din[i];
            dout[i] = tdo;
            tck_cycle();
        end
        sdr = 0;
        tck_cycle();                         // Exit1-DR
        udr = 1; tck_cycle(); udr = 0;       // Update-DR
        tck_cycle();                         // Run-Test/Idle
    endtask

    task automatic jtag_write_burst(input logic [15:0] addr, input logic [31:0] data []);
        logic [31:0] dummy;
        ir_scan(IR_ADDR);  dr_scan({16'd0, addr}, dummy);
        ir_scan(IR_WRITE);
        foreach (data[i]) dr_scan(data[i], dummy);
    endtask

    task automatic jtag_read_burst(input logic [15:0] addr, input int n, output logic [31:0] data []);
        logic [31:0] dummy;
        data = new[n];
        ir_scan(IR_ADDR);  dr_scan({16'd0, addr}, dummy);
        ir_scan(IR_READ);
        foreach (data[i]) dr_scan(32'd0, data[i]);
    endtask

    task automatic jtag_write(input logic [15:0] addr, input logic [31:0] d);
        logic [31:0] q [] = '{d};
        jtag_write_burst(addr, q);
    endtask

    task automatic jtag_read(input logic [15:0] addr, output logic [31:0] d);
        logic [31:0] q [];
        jtag_read_burst(addr, 1, q);
        d = q[0];
    endtask

    // ---------------------------------------------------------- checking
    int unsigned n_checks = 0, n_errors = 0;

    task automatic expect_eq(input string what, input logic [255:0] got, input logic [255:0] exp);
        n_checks++;
        if (got !== exp) begin
            n_errors++;
            if (n_errors <= 20) $display("ERROR %s: got %h expected %h", what, got, exp);
        end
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

    // -------------------------------------------------------------- main
    initial begin
        logic [31:0] d, status;
        logic [31:0] q [];
        logic [OPW-1:0] xs [8], ys [8];
        logic [OPW_WORDS*32-1:0] xw, yw;
        logic [RES_WORDS*32-1:0] r;

        void'($urandom(SEED));
        $display("tb_jtag_bridge: OPW=%0d LATENCY=%0d II=%0d SIGNED=%0d", OPW, LATENCY, II, SIGNED);
        repeat (5) @(posedge clk);
        rst = 0;

        // bridge identification (IR_ID capture)
        ir_scan(IR_ID);
        dr_scan(32'd0, d);
        expect_eq("BRIDGE_MAGIC", d, 32'h7A61_0001);

        // bench registers through the bridge
        jtag_read(A_ID, d);        expect_eq("BENCH_MAGIC", d, BENCH_MAGIC);
        jtag_write(A_SCRATCH, 32'h1234_5678);
        jtag_read(A_SCRATCH, d);   expect_eq("SCRATCH", d, 32'h1234_5678);

        // auto-increment read of 4 consecutive registers (ID..CAPS)
        jtag_read_burst(A_ID, 4, q);
        expect_eq("burst rd ID",   q[0], BENCH_MAGIC);
        expect_eq("burst rd INFO", q[1], {DUT_MULTIPLIER, 8'h00, SIGNED, 6'd0, 9'(OPW)});
        expect_eq("burst rd CLK",  q[2], 50_000_000);

        // single op: write A and B with one auto-increment burst (A then B)
        xs[0] = rand_op(); ys[0] = rand_op();
        xw = {{(OPW_WORDS*32-OPW){1'b0}}, xs[0]};
        yw = {{(OPW_WORDS*32-OPW){1'b0}}, ys[0]};
        q = new[8];
        for (int w = 0; w < 4; w++) begin
            q[w]     = (w < OPW_WORDS) ? xw[w*32+:32] : 32'd0;
            q[4 + w] = (w < OPW_WORDS) ? yw[w*32+:32] : 32'd0;
        end
        jtag_write_burst(A_OP_A, q);
        jtag_write(A_CTRL, 32'h1);
        do jtag_read(A_STATUS, status); while (status[0]);
        expect_eq("single status", status[2:0], 3'b010);
        jtag_read_burst(A_RESULT, RES_WORDS, q);
        for (int w = 0; w < RES_WORDS; w++) r[w*32+:32] = q[w];
        expect_eq("single result", r[RESW-1:0], golden(xs[0], ys[0]));
        jtag_read(A_LAT_CYC, d);   expect_eq("LAT_CYC", d, LATENCY);

        // burst of 8 vectors: one JTAG write burst for the whole operand RAM
        q = new[8 * 8];
        foreach (xs[i]) begin
            xs[i] = rand_op(); ys[i] = rand_op();
            xw = {{(OPW_WORDS*32-OPW){1'b0}}, xs[i]};
            yw = {{(OPW_WORDS*32-OPW){1'b0}}, ys[i]};
            for (int w = 0; w < 4; w++) begin
                q[i*8 + w]     = (w < OPW_WORDS) ? xw[w*32+:32] : 32'd0;
                q[i*8 + 4 + w] = (w < OPW_WORDS) ? yw[w*32+:32] : 32'd0;
            end
        end
        jtag_write_burst(16'h1000, q);
        jtag_write(A_BURST_N, 8);
        jtag_write(A_CTRL, 32'h2);
        do jtag_read(A_STATUS, status); while (status[0]);
        expect_eq("burst status", status[3:0], 4'b1010);
        jtag_read_burst(16'h2000, 8 * 8, q);
        foreach (xs[i]) begin
            for (int w = 0; w < RES_WORDS; w++) r[w*32+:32] = q[i*8 + w];
            expect_eq($sformatf("burst[%0d]", i), r[RESW-1:0], golden(xs[i], ys[i]));
        end
        jtag_read(A_BURST_CYC, d); expect_eq("BURST_CYC", d, 7*II + LATENCY + 1);

        if (n_errors == 0)
            $display("TEST PASSED: tb_jtag_bridge OPW=%0d vectors=%0d errors=0", OPW, n_checks);
        else
            $display("TEST FAILED: tb_jtag_bridge OPW=%0d vectors=%0d errors=%0d", OPW, n_checks, n_errors);
        $finish;
    end

    initial begin
        #500ms;
        $display("TEST FAILED: tb_jtag_bridge global timeout vectors=0 errors=1");
        $finish;
    end

endmodule
