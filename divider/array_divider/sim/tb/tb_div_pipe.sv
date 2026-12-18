// ============================================================================
// tb_div_pipe.sv  -  self-checking testbench for div_pipe_array (pipelined divider)
// ----------------------------------------------------------------------------
// Phases (same structure as the sequential divider testbench):
//   1. single operations (idle between them): results + EXACT latency
//   2. back-to-back stream, out_ready = 1: results + initiation interval (1)
//      (exhaustive for 8 / 8, 81 corner pairs + NUM_RANDOM random otherwise)
//   3. random in_valid gaps and random out_ready backpressure: results stay
//      correct and in order; q, r, out_valid stay stable while not accepted
//   4. reset in the middle of an operation, then normal operation again
// Golden model: SystemVerilog '/' and '%' on 130-bit signed values (testbench
// only) plus the RISC-V special cases (b = 0, MIN / -1), as for the
// combinational divider. Random operands: uniform or with a random bit length
// (and sign), so every quotient size is exercised.
// Expected latency, computed here independently of the RTL:
//   L = ceil(WN / ROWS_PER_STAGE) + 2  (operand + row stages + result), II = 1
// Phase 3 also checks that results keep their order while several divisions
// are in flight and the output stalls.
// ============================================================================
`timescale 1ns / 1ps

module tb_div_pipe;

    parameter int WN             = 16;
    parameter int WD             = 8;
    parameter bit SIGNED         = 1'b0;
    parameter int ROWS_PER_STAGE = 1;
    parameter int NUM_RANDOM     = 2000;
    parameter int SEED           = 1;

    localparam int PW    = WN + WD;
    localparam int K_E    = ROWS_PER_STAGE;
    localparam int L_EXP  = (WN + K_E - 1) / K_E + 2;
    localparam int II_EXP = 1;

    logic clk = 0, rst = 1;
    always #5 clk = ~clk;

    logic          in_valid = 0, in_ready, out_valid, out_ready = 1;
    logic [WN-1:0] a = 0, q;
    logic [WD-1:0] b = 0, r;
    logic [PW-1:0] p;                     // {r, q} as on the board
    assign p = {r, q};

    div_pipe_array #(
        .WN(WN), .WD(WD), .SIGNED(SIGNED), .ROWS_PER_STAGE(ROWS_PER_STAGE)
    ) dut (
        .clk(clk), .rst(rst), .in_valid(in_valid), .in_ready(in_ready), .a(a), .b(b),
        .out_valid(out_valid), .out_ready(out_ready), .q(q), .r(r)
    );

    // ------------------------------------------------------------ golden
    function automatic logic signed [129:0] ext(input logic [127:0] v, input int w);
        logic [129:0] e;
        e = '0;
        e[127:0] = v;
        if (w < 128) e[127:0] = v & ((128'd1 << w) - 1);
        if (SIGNED && v[w-1])
            for (int i = w; i < 130; i++) e[i] = 1'b1;
        return $signed(e);
    endfunction

    function automatic logic [PW-1:0] golden(input logic [WN-1:0] x, input logic [WD-1:0] y);
        logic signed [129:0] xs, ys, qs, rs;
        logic [WN-1:0] qe;
        logic [WD-1:0] re;
        xs = ext(128'(x), WN);
        ys = ext(128'(y), WD);
        if (ys == 0) begin
            qe = '1;                        // RISC-V: divide by zero
            re = WD'(xs);
        end else begin
            qs = xs / ys;                   // truncates toward zero
            rs = xs % ys;                   // sign of the dividend
            qe = WN'(qs);                   // MIN / -1 wraps to MIN
            re = WD'(rs);
        end
        return {re, qe};
    endfunction

    function automatic logic [127:0] rand128();
        logic [127:0] v;
        for (int k = 0; k < 4; k++) v[k*32+:32] = $urandom();
        return v;
    endfunction

    function automatic logic [127:0] rand_operand(input int w);
        logic [127:0] v, ones;
        int len;
        ones = (w == 128) ? '1 : ((128'd1 << w) - 1);
        v = rand128();
        if ($urandom_range(1, 0)) begin
            len = $urandom_range(w, 1);
            v = v >> (128 - len);
            if (SIGNED && $urandom_range(1, 0)) v = -v;
        end
        return v & ones;
    endfunction

    function automatic logic [127:0] corner(input int k, input int w);
        logic [127:0] ones, v;
        ones = (w == 128) ? '1 : ((128'd1 << w) - 1);
        case (k)
            0: v = 0;               1: v = 1;                  2: v = 2;
            3: v = ones;            4: v = 128'd1 << (w - 1);  5: v = ones >> 1;
            6: v = {64{2'b10}};     7: v = {64{2'b01}};        8: v = (128'd1 << (w - 1)) | 128'd1;
            default: v = rand128();
        endcase
        return v & ones;
    endfunction

    // -------------------------------------------- scoreboard (monitor)
    logic [PW-1:0] expq [$];
    int unsigned   n_checks = 0, n_errors = 0;
    longint        cyc = 0, last_fire = -1, fire_cyc [$];
    int            lat_seen [$], ii_seen [$];
    logic [PW-1:0] p_hold;
    bit            hold_valid = 0;
    bit            sent_all   = 0;

    task automatic err(input string s);
        n_errors++;
        if (n_errors <= 15) $display("ERROR @%0t: %s", $time, s);
    endtask

    always @(posedge clk) begin
        cyc <= cyc + 1;
        if (rst) begin
            expq.delete(); fire_cyc.delete(); hold_valid = 0;
        end else begin
            if (hold_valid) begin
                if (!out_valid) err("out_valid dropped before out_ready");
                else if (p !== p_hold) err("q/r changed while waiting for out_ready");
            end
            hold_valid = out_valid && !out_ready;
            p_hold     = p;

            if (out_valid && out_ready) begin
                n_checks++;
                if (expq.size() == 0) err("unexpected result");
                else begin
                    logic [PW-1:0] e;
                    e = expq.pop_front();
                    if (p !== e) err($sformatf("{r,q}=%h expected %h", p, e));
                    lat_seen.push_back(int'(cyc - fire_cyc.pop_front()));
                end
            end
            if (in_valid && in_ready) begin
                expq.push_back(golden(a, b));
                fire_cyc.push_back(cyc);
                if (last_fire >= 0) ii_seen.push_back(int'(cyc - last_fire));
                last_fire = cyc;
            end
        end
    end

    // ------------------------------------------------------------ driver
    task automatic send(input logic [WN-1:0] x, input logic [WD-1:0] y, input int gap = 0);
        repeat (gap) @(negedge clk);
        @(negedge clk);
        in_valid = 1; a = x; b = y;
        do @(posedge clk); while (!(in_valid && in_ready));
        @(negedge clk);
        in_valid = 0;
    endtask

    task automatic stream(input int n, input bit use_corners);
        int ci, cj;
        ci = 0; cj = 0;
        @(negedge clk);
        for (int i = 0; i < n; i++) begin
            if (use_corners && ci < 9) begin
                a = WN'(corner(ci, WN)); b = WD'(corner(cj, WD));
                if (++cj == 9) begin cj = 0; ci++; end
            end else if (WN + WD <= 16) begin
                a = WN'(i >> WD); b = WD'(i);
            end else begin
                a = WN'(rand_operand(WN)); b = WD'(rand_operand(WD));
            end
            in_valid = 1;
            do @(posedge clk); while (!in_ready);
            @(negedge clk);
        end
        in_valid = 0;
    endtask

    task automatic drain();
        int t = 0;
        while (expq.size() != 0 && t < 200000) begin @(negedge clk); t++; end
        if (expq.size() != 0) err("results missing at end of phase");
        repeat (3) @(negedge clk);
    endtask

    // --------------------------------------------------------------- main
    initial begin
        int bad_lat, bad_ii;
        void'($urandom(SEED));
        $display("tb_div_pipe: %0d / %0d SIGNED=%0d K=%0d -> expected L=%0d II=%0d",
                 WN, WD, SIGNED, K_E, L_EXP, II_EXP);
        repeat (3) @(negedge clk);
        rst = 0;

        // 1. single operations with idle gaps -> latency
        for (int i = 0; i < 9; i++) send(WN'(corner(i, WN)), WD'(corner(8 - i, WD)), 2);
        drain();
        bad_lat = 0;
        foreach (lat_seen[i]) if (lat_seen[i] != L_EXP) bad_lat++;
        n_checks++;
        if (bad_lat) err($sformatf("latency: %0d of %0d results not %0d cycles (first %0d)",
                                   bad_lat, lat_seen.size(), L_EXP, lat_seen[0]));

        // 2. back-to-back stream -> results + initiation interval
        lat_seen.delete(); ii_seen.delete(); last_fire = -1;
        if (WN + WD <= 16) stream(1 << (WN + WD), 0);
        else               stream(81 + NUM_RANDOM, 1);
        drain();
        bad_ii = 0;
        foreach (ii_seen[i]) if (ii_seen[i] != II_EXP) bad_ii++;
        n_checks++;
        if (bad_ii) err($sformatf("II: %0d of %0d intervals not %0d cycles", bad_ii, ii_seen.size(), II_EXP));

        // 3. random gaps + random backpressure
        sent_all = 0;
        fork
            begin
                for (int i = 0; i < 300; i++)
                    send(WN'(rand_operand(WN)), WD'(rand_operand(WD)), $urandom_range(0, 2));
                sent_all = 1;
            end
            begin
                while (!sent_all) begin
                    @(negedge clk); out_ready = ($urandom_range(0, 2) != 0);
                end
            end
        join
        @(negedge clk); out_ready = 1;
        drain();

        // 4. reset in the middle of an operation
        @(negedge clk); in_valid = 1; a = WN'(rand_operand(WN)); b = WD'(rand_operand(WD));
        @(negedge clk); in_valid = 0;
        repeat (L_EXP / 2) @(negedge clk);
        rst = 1;
        @(negedge clk);
        rst = 0;
        n_checks++;
        if (out_valid || !in_ready) err("not idle after reset");
        for (int i = 0; i < 20; i++) send(WN'(rand_operand(WN)), WD'(rand_operand(WD)));
        drain();

        if (n_errors == 0)
            $display("TEST PASSED: tb_div_pipe %0d/%0d K%0d vectors=%0d errors=0",
                     WN, WD, K_E, n_checks);
        else
            $display("TEST FAILED: tb_div_pipe %0d/%0d K%0d vectors=%0d errors=%0d",
                     WN, WD, K_E, n_checks, n_errors);
        $finish;
    end

    initial begin
        #20s;
        $display("TEST FAILED: tb_div_pipe global timeout vectors=0 errors=1");
        $finish;
    end

endmodule
