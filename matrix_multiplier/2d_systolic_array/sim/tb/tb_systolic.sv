// ============================================================================
// tb_systolic.sv  -  self-checking testbench of systolic_mm
// ----------------------------------------------------------------------------
// Golden model: C = A x B computed here with '*' on 64-bit integers (allowed in
// testbenches), each element reduced to CW bits.
// Phases:
//   1. directed matrices, one at a time (zeros, identity, all MAX, all MIN,
//      all ones / -1, MIN x MAX, alternating patterns): exact latency
//      (first slice accepted -> last row taken) must be the same every time
//   2. NUM_RANDOM random matrices streamed back to back with out_ready = 1:
//      the input must never stall -> one matrix every N cycles
//   3. random matrices with random input gaps and random output backpressure:
//      results in order, outputs stable while not taken
//   4. reset in the middle of a matrix, then random matrices again
// A watchdog fails the run if results are expected but none arrive.
// ============================================================================
`timescale 1ns/1ps
module tb_systolic;
    parameter int N          = 3;
    parameter int W          = 8;
    parameter bit SIGNED     = 1'b0;
    parameter int NUM_RANDOM = 300;
    parameter int SEED       = 1;
    localparam int CW = 2*W + $clog2(N);

    logic clk = 1'b0;
    always #5 clk = ~clk;

    logic            rst = 1'b1;
    logic            in_valid = 1'b0, in_ready, out_valid, out_ready = 1'b1;
    logic [N*W-1:0]  in_a = '0, in_b = '0;
    logic [N*CW-1:0] out_c;

    systolic_mm #(.N(N), .W(W), .SIGNED(SIGNED)) dut (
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
    int              stalls = 0;
    bit              count_stalls = 0;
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
        while (expq.size() != 0 && guard < 100 * N + 100) begin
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
            if (in_valid && !in_ready && count_stalls) stalls++;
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
                    if (out_c !== e)
                        err($sformatf("row mismatch: got %h expected %h", out_c, e));
                    if (expq.size() % N == 0) t_last_out = cyc;   // last row of a matrix
                end
            end else if (expq.size() != 0) begin
                idle_cnt++;
                if (idle_cnt > 200 * N) begin
                    err("watchdog: rows expected but none arrive");
                    $display("TEST FAILED: tb_systolic N=%0d W=%0d S=%0d checks=%0d errors=%0d",
                             N, W, SIGNED, n_checks, n_errors);
                    $finish;
                end
            end
        end
    end

    // ------------------------------------------------------------ main
    initial begin
        mat_t A, B;
        int   lat;
        void'($urandom(SEED));
        repeat (4) @(posedge clk);
        @(negedge clk) rst = 1'b0;

        // 1. directed matrices, one at a time (latency)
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

        // 2. back-to-back stream, out_ready = 1: no input stall allowed
        count_stalls = 1;
        for (int m = 0; m < NUM_RANDOM; m++) begin
            fill_random(A);
            fill_random(B);
            send_matrix(A, B, 0);
        end
        idle_input();
        count_stalls = 0;
        drain();
        if (stalls != 0) err($sformatf("%0d input stall cycles with out_ready = 1", stalls));

        // 3. random gaps and random backpressure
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
                repeat ((NUM_RANDOM / 2) * N * 4) begin
                    @(negedge clk);
                    out_ready = ($urandom_range(0, 3) != 0);
                end
            end
        join_any
        disable fork;
        @(negedge clk) out_ready = 1'b1;
        drain();

        // 4. reset in the middle of a matrix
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
            $display("TEST PASSED: tb_systolic N=%0d W=%0d S=%0d matrices=%0d latency=%0d vectors=%0d errors=0",
                     N, W, SIGNED, n_mats, lat_min, n_checks);
        else
            $display("TEST FAILED: tb_systolic N=%0d W=%0d S=%0d vectors=%0d errors=%0d",
                     N, W, SIGNED, n_checks, n_errors);
        $finish;
    end

    initial begin
        #200ms;
        $display("TEST FAILED: tb_systolic timeout");
        $finish;
    end
endmodule
