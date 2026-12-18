// ============================================================================
// tb_div_shift_sub.sv  -  self-checking testbench for div_shift_sub
// ----------------------------------------------------------------------------
//  * WN = WD = 8 : exhaustive (65,536 pairs, divisor 0 included)
//  * otherwise   : every pair of 9 corner values (0, 1, 2, -1, MIN, MAX,
//                  1010.., 0101.., 100..01) + NUM_RANDOM random pairs.
//    Uniform random operands would almost always give a quotient of 0 or 1
//    (two random numbers of the same width), so half of the random operands
//    get a random bit-length (and, if SIGNED, a random sign): this exercises
//    every quotient size and every remainder size.
// Golden model: SystemVerilog '/' and '%' on 130-bit signed values (allowed
// in testbenches only) - truncation toward zero, remainder with the sign of
// the dividend - plus the RISC-V special cases:
//    b = 0     -> q = all ones, r = dividend (low WD bits)
//    MIN / -1  -> q = MIN (the true quotient wraps), r = 0
// ============================================================================
`timescale 1ns / 1ps

module tb_div_shift_sub;

    parameter int WN         = 32;
    parameter int WD         = 32;
    parameter bit SIGNED     = 1'b0;
    parameter int ARCH       = 1;
    parameter int NUM_RANDOM = 3000;
    parameter int SEED       = 1;

    logic [WN-1:0] a, q;
    logic [WD-1:0] b, r;

    div_shift_sub #(
        .WN(WN), .WD(WD), .SIGNED(SIGNED), .ARCH(ARCH)
    ) dut (
        .a(a), .b(b), .q(q), .r(r)
    );

    int unsigned n_vectors = 0;
    int unsigned n_errors  = 0;

    // operand as a 130-bit signed number, extended by its signedness
    function automatic logic signed [129:0] ext(input logic [127:0] v, input int w);
        logic [129:0] e;
        e = '0;
        e[127:0] = v;
        if (w < 128) e[127:0] = v & ((128'd1 << w) - 1);
        if (SIGNED && v[w-1])
            for (int i = w; i < 130; i++) e[i] = 1'b1;
        return $signed(e);
    endfunction

    task automatic golden(input logic [WN-1:0] x, input logic [WD-1:0] y,
                          output logic [WN-1:0] qe, output logic [WD-1:0] re);
        logic signed [129:0] xs, ys, qs, rs;
        xs = ext(128'(x), WN);
        ys = ext(128'(y), WD);
        if (ys == 0) begin
            qe = '1;                        // RISC-V: divide by zero
            re = WD'(xs);                   // remainder = dividend
        end else begin
            qs = xs / ys;                   // truncates toward zero
            rs = xs % ys;                   // sign of the dividend
            qe = WN'(qs);                   // MIN / -1 wraps to MIN
            re = WD'(rs);
        end
    endtask

    task automatic check(input logic [WN-1:0] x, input logic [WD-1:0] y);
        logic [WN-1:0] qe;
        logic [WD-1:0] re;
        a = x;
        b = y;
        #1;
        golden(x, y, qe, re);
        n_vectors++;
        if (q !== qe || r !== re) begin
            n_errors++;
            if (n_errors <= 10)
                $display("ERROR: a=%h b=%h  got q=%h r=%h  expected q=%h r=%h",
                         x, y, q, r, qe, re);
        end
    endtask

    function automatic logic [127:0] rand128();
        logic [127:0] v;
        for (int k = 0; k < 4; k++) v[k*32+:32] = $urandom();
        return v;
    endfunction

    // random w-bit operand: uniform, or with a random bit-length (and sign)
    function automatic logic [127:0] rand_operand(input int w);
        logic [127:0] v, ones;
        int len;
        ones = (w == 128) ? '1 : ((128'd1 << w) - 1);
        v = rand128();
        if ($urandom_range(1, 0)) begin
            len = $urandom_range(w, 1);           // significant bits
            v = v >> (128 - len);
            if (SIGNED && $urandom_range(1, 0))
                v = -v;                           // random sign
        end
        return v & ones;
    endfunction

    // corner value k for a w-bit operand (low w bits)
    function automatic logic [127:0] corner(input int k, input int w);
        logic [127:0] ones, v;
        ones = (w == 128) ? '1 : ((128'd1 << w) - 1);
        case (k)
            0: v = 0;                                  // 0 (divide by zero as b)
            1: v = 1;
            2: v = 2;
            3: v = ones;                               // all ones / -1
            4: v = 128'd1 << (w - 1);                  // MSB only / MIN
            5: v = ones >> 1;                          // MAX signed
            6: v = {64{2'b10}};
            7: v = {64{2'b01}};
            8: v = (128'd1 << (w - 1)) | 128'd1;
            default: v = rand128();
        endcase
        return v & ones;
    endfunction

    initial begin
        void'($urandom(SEED));
        #1;
        $display("tb_div_shift_sub: WN=%0d WD=%0d SIGNED=%0d ARCH=%0d", WN, WD, SIGNED, ARCH);

        if (WN + WD <= 16) begin
            for (int i = 0; i < (1 << WN); i++)
                for (int j = 0; j < (1 << WD); j++)
                    check(WN'(i), WD'(j));
        end else begin
            for (int i = 0; i < 9; i++)
                for (int j = 0; j < 9; j++)
                    check(WN'(corner(i, WN)), WD'(corner(j, WD)));
            repeat (NUM_RANDOM) check(WN'(rand_operand(WN)), WD'(rand_operand(WD)));
        end

        if (n_errors == 0)
            $display("TEST PASSED: tb_div_shift_sub WN=%0d WD=%0d vectors=%0d errors=0",
                     WN, WD, n_vectors);
        else
            $display("TEST FAILED: tb_div_shift_sub WN=%0d WD=%0d vectors=%0d errors=%0d",
                     WN, WD, n_vectors, n_errors);
        $finish;
    end

endmodule
