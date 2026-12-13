// ============================================================================
// tb_seq_mult.sv  -  self-checking testbench for sequential_multiplier
// ----------------------------------------------------------------------------
// Phases:
//   1. single operations (idle between them): result + EXACT latency
//   2. back-to-back stream, out_ready = 1: results + initiation interval
//      (exhaustive for 8 x 8, corner pairs + random otherwise)
//   3. random in_valid gaps and random out_ready backpressure: results stay
//      correct and in order; p / out_valid stay stable while not accepted
//   4. reset in the middle of an operation, then normal operation again
// Expected latency is computed here independently of the RTL:
//   W_multiplier = (AUTO_SWAP && WA < WB) ? WA : WB
//   L = II = W_multiplier / (VARIANT == 3 ? BITS_PER_CYCLE : 1) + 1
// ============================================================================
`timescale 1ns / 1ps

module tb_seq_mult;

    parameter int WA             = 16;
    parameter int WB             = 8;
    parameter bit A_SIGNED       = 1'b0;
    parameter bit B_SIGNED       = 1'b0;
    parameter int VARIANT        = 2;
    parameter int BITS_PER_CYCLE = 2;
    parameter bit AUTO_SWAP      = 1'b1;
    parameter int NUM_RANDOM     = 2000;
    parameter int SEED           = 1;

    localparam int PW    = WA + WB;
    localparam int WQ_E  = (AUTO_SWAP && WA < WB) ? WA : WB;
    localparam int K_E   = (VARIANT == 3) ? BITS_PER_CYCLE : 1;
    localparam int L_EXP = WQ_E / K_E + 1;

    logic clk = 0, rst = 1;
    always #5 clk = ~clk;

    logic          in_valid = 0, in_ready, out_valid, out_ready = 1;
    logic [WA-1:0] a = 0;
    logic [WB-1:0] b = 0;
    logic [PW-1:0] p;

    sequential_multiplier #(
        .WA(WA), .WB(WB), .A_SIGNED(A_SIGNED), .B_SIGNED(B_SIGNED),
        .VARIANT(VARIANT), .BITS_PER_CYCLE(BITS_PER_CYCLE), .AUTO_SWAP(AUTO_SWAP)
    ) dut (
        .clk(clk), .rst(rst), .in_valid(in_valid), .in_ready(in_ready), .a(a), .b(b),
        .out_valid(out_valid), .out_ready(out_ready), .p(p)
    );

    // ------------------------------------------------------------ golden
    function automatic logic [PW-1:0] golden(input logic [WA-1:0] x, input logic [WB-1:0] y);
        logic [PW-1:0] xe, ye;
        xe = A_SIGNED ? {{WB{x[WA-1]}}, x} : {{WB{1'b0}}, x};
        ye = B_SIGNED ? {{WA{y[WB-1]}}, y} : {{WA{1'b0}}, y};
        return xe * ye;
    endfunction

    function automatic logic [127:0] rand128();
        logic [127:0] r;
        for (int k = 0; k < 4; k++) r[k*32+:32] = $urandom();
        return r;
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
    int unsigned   n_checks = 0, n_errors = 0, n_results = 0;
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
            // output must not change while it is offered but not taken
            if (hold_valid) begin
                if (!out_valid) err("out_valid dropped before out_ready");
                else if (p !== p_hold) err("p changed while waiting for out_ready");
            end
            hold_valid = out_valid && !out_ready;
            p_hold     = p;

            if (out_valid && out_ready) begin
                n_checks++;
                n_results++;
                if (expq.size() == 0) err("unexpected result");
                else begin
                    logic [PW-1:0] e;
                    e = expq.pop_front();
                    if (p !== e) err($sformatf("p=%h expected %h", p, e));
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
    // present (x, y) until accepted; gap = idle cycles before presenting
    task automatic send(input logic [WA-1:0] x, input logic [WB-1:0] y, input int gap = 0);
        repeat (gap) @(negedge clk);
        @(negedge clk);
        in_valid = 1; a = x; b = y;
        do @(posedge clk); while (!(in_valid && in_ready));
        @(negedge clk);
        in_valid = 0;
    endtask

    // back-to-back: keep in_valid high, change operands right after each accept
    task automatic stream(input int n, input bit use_corners);
        int ci, cj;
        ci = 0; cj = 0;
        @(negedge clk);
        for (int i = 0; i < n; i++) begin
            if (use_corners && ci < 9) begin
                a = WA'(corner(ci, WA)); b = WB'(corner(cj, WB));
                if (++cj == 9) begin cj = 0; ci++; end
            end else if (WA + WB <= 16) begin
                a = WA'(i >> WB); b = WB'(i);
            end else begin
                a = WA'(rand128()); b = WB'(rand128());
            end
            in_valid = 1;
            do @(posedge clk); while (!in_ready);
            @(negedge clk);
        end
        in_valid = 0;
    endtask

    task automatic drain();
        int t = 0;
        while (expq.size() != 0 && t < 100000) begin @(negedge clk); t++; end
        if (expq.size() != 0) err("results missing at end of phase");
        repeat (3) @(negedge clk);
    endtask

    // --------------------------------------------------------------- main
    initial begin
        int bad_lat, bad_ii;
        void'($urandom(SEED));
        $display("tb_seq_mult: %0dx%0d A_SIGNED=%0d B_SIGNED=%0d VARIANT=%0d K=%0d AUTO_SWAP=%0d -> expected L=II=%0d",
                 WA, WB, A_SIGNED, B_SIGNED, VARIANT, K_E, AUTO_SWAP, L_EXP);
        repeat (3) @(negedge clk);
        rst = 0;

        // 1. single operations with idle gaps -> latency
        for (int i = 0; i < 9; i++) send(WA'(corner(i, WA)), WB'(corner(8 - i, WB)), 2);
        drain();
        bad_lat = 0;
        foreach (lat_seen[i]) if (lat_seen[i] != L_EXP) bad_lat++;
        n_checks++;
        if (bad_lat) err($sformatf("latency: %0d of %0d results not %0d cycles (first %0d)",
                                   bad_lat, lat_seen.size(), L_EXP, lat_seen[0]));

        // 2. back-to-back stream -> results + initiation interval
        lat_seen.delete(); ii_seen.delete(); last_fire = -1;
        if (WA + WB <= 16) stream(1 << (WA + WB), 0);
        else               stream(81 + NUM_RANDOM, 1);
        drain();
        bad_ii = 0;
        foreach (ii_seen[i]) if (ii_seen[i] != L_EXP) bad_ii++;
        n_checks++;
        if (bad_ii) err($sformatf("II: %0d of %0d intervals not %0d cycles", bad_ii, ii_seen.size(), L_EXP));

        // 3. random gaps + random backpressure
        sent_all = 0;
        fork
            begin
                for (int i = 0; i < 300; i++) send(WA'(rand128()), WB'(rand128()), $urandom_range(0, 2));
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
        @(negedge clk); in_valid = 1; a = WA'(rand128()); b = WB'(rand128());
        @(negedge clk); in_valid = 0;
        repeat (L_EXP / 2) @(negedge clk);
        rst = 1;
        @(negedge clk);
        rst = 0;
        n_checks++;
        if (out_valid || !in_ready) err("not idle after reset");
        for (int i = 0; i < 20; i++) send(WA'(rand128()), WB'(rand128()));
        drain();

        if (n_errors == 0)
            $display("TEST PASSED: tb_seq_mult %0dx%0d V%0d K%0d vectors=%0d errors=0",
                     WA, WB, VARIANT, K_E, n_checks);
        else
            $display("TEST FAILED: tb_seq_mult %0dx%0d V%0d K%0d vectors=%0d errors=%0d",
                     WA, WB, VARIANT, K_E, n_checks, n_errors);
        $finish;
    end

    initial begin
        #2s;
        $display("TEST FAILED: tb_seq_mult global timeout vectors=0 errors=1");
        $finish;
    end

endmodule
