// ============================================================================
// tb_fused.sv  -  self-checking testbench of fused_dot_mm (pipelined fused dot-product engine)
// ----------------------------------------------------------------------------
// Golden model: C = A x B computed here with '*' on 64-bit integers (allowed in
// testbenches), each element reduced to CW bits.
// Phases:
//   1. directed matrices, one at a time (zeros, identity, all MAX, all MIN,
//      all ones / -1, MIN x MAX, alternating patterns): exact latency
//      (first slice accepted -> last row taken) must be the same every time
//   2. NUM_RANDOM random matrices streamed back to back with out_ready = 1:
//      the last rows of consecutive matrices must come exactly N^2 cycles
//      apart (one element per cycle, loading hidden by the double buffer)
//   3. random matrices with random input gaps and random output backpressure:
//      results in order, outputs stable while not taken
//   4. reset in the middle of a matrix, then random matrices again
// A watchdog fails the run if results are expected but none arrive.
// ============================================================================
`timescale 1ns/1ps
module tb_fused;
    parameter int N          = 3;
    parameter int W          = 8;
    parameter bit SIGNED     = 1'b0;
    parameter int NUM_RANDOM = 300;
    parameter int SEED       = 1;
    parameter int P          = 3;
    parameter int TRACE_FROM = -1;      // debug: print the engine's control signals
    parameter int TRACE_TO   = -1;
    localparam int CW = 2*W + $clog2(N);

    logic clk = 1'b0;
    always #5 clk = ~clk;

    logic            rst = 1'b1;
    logic            in_valid = 1'b0, in_ready, out_valid, out_ready = 1'b1;
    logic [N*W-1:0]  in_a = '0, in_b = '0;
    logic [N*CW-1:0] out_c;

    fused_dot_mm #(.N(N), .W(W), .SIGNED(SIGNED), .P(P)) dut (
        .clk(clk), .rst(rst),
        .in_valid(in_valid), .in_ready(in_ready), .in_a(in_a), .in_b(in_b),
        .out_valid(out_valid), .out_ready(out_ready), .out_c(out_c)
    );

    // ------------------------------------------------------------ state
    typedef logic [W-1:0] mat_t [N][N];
    logic [N*CW-1:0] expq[$];
    int              n_checks = 0, n_errors = 0, n_mats = 0;
    longint          cyc = 0;
    longint          t_first_in, t_last_out;
    int              lat_min = 1 << 30, lat_max = 0;
    longint          t_prev_mat = -1;
    int              ii_min = 1 << 30, ii_max = 0;
    bit              measure_ii = 0;
    int              idle_cnt = 0;

    always @(posedge clk) cyc <= cyc + 1;

    task automatic err(input string msg);
        n_errors++;
        if (n_errors <= 10) $display("ERROR @%0d: %s", cyc, msg);
    endtask

    function automatic longint val(input logic [W-1:0] x);
        if (SIGNED) return longint'($signed(x));
        else        return longint'(x);
    endfunction

    // expected rows of C = A x B
    task automatic push_expected(input mat_t A, input mat_t B);
        logic [N*CW-1:0] row;
        longint          s;
        for (int i = 0; i < N; i++) begin
            row = '0;
            for (int j = 0; j < N; j++) begin
                s = 0;
                for (int k = 0; k < N; k++) s += val(A[i][k]) * val(B[k][j]);
                row[j*CW +: CW] = s[CW-1:0];
            end
            expq.push_back(row);
        end
    endtask

    // --------------------------------------------------------- matrices
    function automatic logic [W-1:0] pat(input int kind);
        case (kind)
            0: return '0;                                  // zero
            1: return W'(1);                               // one
            2: return '1;                                  // all ones (-1 signed)
            3: return {1'b1, {(W-1){1'b0}}};               // MIN signed
            4: return {1'b0, {(W-1){1'b1}}};               // MAX signed
            5: return {(W/2){2'b01}};                      // 0x55..
            default: return {(W/2){2'b10}};                // 0xAA..
        endcase
    endfunction

    function automatic void fill(output mat_t M, input int kind);
        for (int i = 0; i < N; i++)
            for (int j = 0; j < N; j++)
                M[i][j] = (kind < 0) ? W'($urandom) : pat(kind);
    endfunction

    function automatic void identity(output mat_t M);
        for (int i = 0; i < N; i++)
            for (int j = 0; j < N; j++)
                M[i][j] = (i == j) ? W'(1) : '0;
    endfunction

    // random element with a random number of significant bits (and sign)
    function automatic void fill_random(output mat_t M);
        for (int i = 0; i < N; i++)
            for (int j = 0; j < N; j++) begin
                automatic logic [W-1:0] x = W'($urandom);
                if ($urandom_range(0, 1)) x = x >> $urandom_range(0, W - 1);
                if (SIGNED && $urandom_range(0, 1)) x = -x;
                M[i][j] = x;
            end
    endfunction

    // ----------------------------------------------------------- driver
    // Drives on the falling edge, samples the handshake on the rising edge.
    task automatic send_matrix(input mat_t A, input mat_t B, input int gap_pct);
        logic [N*W-1:0] sa, sb;
        push_expected(A, B);
        n_mats++;
        for (int k = 0; k < N; k++) begin
            for (int i = 0; i < N; i++) sa[i*W +: W] = A[i][k];
            for (int j = 0; j < N; j++) sb[j*W +: W] = B[k][j];
            if (gap_pct > 0 && $urandom_range(0, 99) < gap_pct) begin
                @(negedge clk);
                in_valid = 1'b0;
                repeat ($urandom_range(0, 3)) @(negedge clk);
            end
            @(negedge clk);
            in_a = sa;
            in_b = sb;
            in_valid = 1'b1;
            @(posedge clk);
            while (!in_ready) @(posedge clk);
            if (k == 0) t_first_in = cyc;
        end
    endtask

    task automatic idle_input();
        @(negedge clk);
        in_valid = 1'b0;
    endtask

    task automatic drain();
        int guard = 0;
        while (expq.size() != 0 && guard < 20 * N * N + 200) begin
            @(posedge clk);
            guard++;
        end
        if (expq.size() != 0) err($sformatf("drain: %0d rows missing", expq.size()));
        repeat (3) @(posedge clk);
    endtask

    // --------------------------------------------------------- monitor
    logic            hold_prev = 1'b0;
    logic [N*CW-1:0] c_prev;

    always @(posedge clk) begin
        if (rst) begin
            hold_prev <= 1'b0;
        end else begin
            if (hold_prev && (!out_valid || out_c !== c_prev))
                err("output changed while it was not taken");
            hold_prev <= out_valid && !out_ready;
            c_prev    <= out_c;
            if (out_valid && out_ready) begin
                idle_cnt = 0;
                if (expq.size() == 0) begin
                    err("unexpected output row");
                end else begin
                    automatic logic [N*CW-1:0] e = expq.pop_front();
                    n_checks++;
                    if (out_c !== e) begin
                        automatic int hit = -1;
                        foreach (expq[q]) if (hit < 0 && expq[q] === out_c) hit = q;
                        err($sformatf("row mismatch: got %h expected %h (got = queued row +%0d)",
                                      out_c, e, hit + 1));
                    end
                    if (expq.size() % N == 0) begin              // last row of a matrix
                        if (measure_ii && t_prev_mat >= 0) begin
                            if (cyc - t_prev_mat < ii_min) ii_min = int'(cyc - t_prev_mat);
                            if (cyc - t_prev_mat > ii_max) ii_max = int'(cyc - t_prev_mat);
                        end
                        t_prev_mat = cyc;
                        t_last_out = cyc;
                    end
                end
            end else if (expq.size() != 0) begin
                idle_cnt++;
                if (idle_cnt > 20 * N * N + 200) begin
                    err("watchdog: rows expected but none arrive");
                    $display("TEST FAILED: tb_fused N=%0d W=%0d S=%0d checks=%0d errors=%0d",
                             N, W, SIGNED, n_checks, n_errors);
                    $finish;
                end
            end
        end
    end

    always @(posedge clk) if (cyc >= TRACE_FROM && cyc <= TRACE_TO)
        $display("T %0d in_v=%b rdy=%b k=%0d full=%b xfer=%b busy=%b cnt=%0d jj=%0d en=%b ov=%b ordy=%b dv=%b dl=%b q=%0d",
                 cyc, in_valid, in_ready, dut.k, dut.ld_full, dut.xfer, dut.busy, dut.cnt, dut.jj, dut.en,
                 out_valid, out_ready, dut.dot_v, dut.dot_l, expq.size());

    // ------------------------------------------------------------ main
    initial begin
        mat_t A, B;
        int   lat;
        void'($urandom(SEED));
        repeat (4) @(posedge clk);
        @(negedge clk) rst = 1'b0;

        // 1. directed matrices, one at a time (latency)
        $display("PHASE 1 @%0d", cyc);
        for (int d = 0; d < 12; d++) begin
            case (d)
                0:  begin fill(A, 0);  fill(B, -1); end            // zero x random
                1:  begin identity(A); fill(B, -1); end            // I x B = B
                2:  begin fill(A, -1); identity(B); end            // A x I = A
                3:  begin fill(A, 4);  fill(B, 4);  end            // MAX x MAX
                4:  begin fill(A, 3);  fill(B, 3);  end            // MIN x MIN
                5:  begin fill(A, 2);  fill(B, 2);  end            // all ones
                6:  begin fill(A, 3);  fill(B, 4);  end            // MIN x MAX
                7:  begin fill(A, 2);  fill(B, 3);  end            // -1 x MIN
                8:  begin fill(A, 5);  fill(B, 6);  end            // 0x55 x 0xAA
                9:  begin fill(A, 1);  fill(B, 2);  end            // ones x all ones
                default: begin fill(A, -1); fill(B, -1); end
            endcase
            send_matrix(A, B, 0);
            idle_input();
            drain();
            lat = int'(t_last_out - t_first_in);
            if (lat < lat_min) lat_min = lat;
            if (lat > lat_max) lat_max = lat;
        end
        if (lat_min != lat_max) err($sformatf("latency not constant: %0d..%0d", lat_min, lat_max));

        // 2. back-to-back stream, out_ready = 1: one matrix every N^2 cycles
        $display("PHASE 2 @%0d", cyc);
        measure_ii = 1;
        t_prev_mat = -1;
        for (int m = 0; m < NUM_RANDOM; m++) begin
            fill_random(A);
            fill_random(B);
            send_matrix(A, B, 0);
        end
        idle_input();
        drain();
        measure_ii = 0;
        if (ii_min != N * N || ii_max != N * N)
            err($sformatf("matrix interval %0d..%0d cycles, expected %0d", ii_min, ii_max, N * N));

        // 3. random gaps and random backpressure
        $display("PHASE 3 @%0d", cyc);
        fork
            begin
                for (int m = 0; m < NUM_RANDOM / 2; m++) begin
                    fill_random(A);
                    fill_random(B);
                    send_matrix(A, B, 30);
                end
                idle_input();
            end
            begin
                // backpressure until the driver is done (join_any): a fixed
                // repeat count ended first at N >= 5 (N^2 cycles per matrix)
                // and the disable below then killed the driver mid-matrix
                forever begin
                    @(negedge clk);
                    out_ready = ($urandom_range(0, 3) != 0);
                end
            end
        join_any
        disable fork;
        @(negedge clk) out_ready = 1'b1;
        drain();

        // 4. reset in the middle of a matrix
        $display("PHASE 4 @%0d", cyc);
        fill_random(A);
        fill_random(B);
        for (int k = 0; k < N / 2 + 1; k++) begin
            @(negedge clk);
            in_valid = 1'b1;
            in_a = $urandom;
            in_b = $urandom;
        end
        @(negedge clk);
        in_valid = 1'b0;
        rst = 1'b1;
        repeat (2) @(negedge clk);
        rst = 1'b0;
        expq.delete();
        repeat (2 * N) @(posedge clk);
        if (out_valid) err("output valid after reset");
        for (int m = 0; m < 20; m++) begin
            fill_random(A);
            fill_random(B);
            send_matrix(A, B, 10);
        end
        idle_input();
        drain();

        if (n_errors == 0)
            $display("TEST PASSED: tb_fused N=%0d W=%0d S=%0d P=%0d matrices=%0d latency=%0d interval=%0d vectors=%0d errors=0",
                     N, W, SIGNED, P, n_mats, lat_min, ii_min, n_checks);
        else
            $display("TEST FAILED: tb_fused N=%0d W=%0d S=%0d vectors=%0d errors=%0d",
                     N, W, SIGNED, n_checks, n_errors);
        $finish;
    end

    initial begin
        #200ms;
        $display("TEST FAILED: tb_fused timeout");
        $finish;
    end
endmodule
