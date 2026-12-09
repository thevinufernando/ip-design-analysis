// ============================================================================
// tb_mult_comb.sv  -  self-checking testbench for mult_shift_add_comb
// ----------------------------------------------------------------------------
//  * WIDTH <= 8 : exhaustive (all 2^(2W) operand pairs)
//  * otherwise  : directed corner cases (all pairs of a corner set)
//                 + NUM_RANDOM seeded random vectors
// Golden model: operands extended to 2W bits (sign- or zero-) and multiplied
// with '*' modulo 2^(2W)  - legal here, this is a testbench.
// Last line printed is "TEST PASSED ..." or "TEST FAILED ..." (parsed by
// common/scripts/run_questa.py).
// ============================================================================
`timescale 1ns / 1ps

module tb_mult_comb;

    parameter int WIDTH      = 8;
    parameter bit SIGNED     = 1'b0;
    parameter int ARCH       = 1;
    parameter int NUM_RANDOM = 5000;
    parameter int SEED       = 1;

    localparam int PW = 2 * WIDTH;

    logic [WIDTH-1:0] a, b;
    logic [PW-1:0]    p;

    mult_shift_add_comb #(
        .WIDTH (WIDTH),
        .SIGNED(SIGNED),
        .ARCH  (ARCH)
    ) dut (
        .a(a),
        .b(b),
        .p(p)
    );

    int unsigned n_vectors = 0;
    int unsigned n_errors  = 0;

    // ---------------------------------------------------------------- golden
    function automatic logic [PW-1:0] golden(input logic [WIDTH-1:0] x,
                                             input logic [WIDTH-1:0] y);
        logic [PW-1:0] xe, ye;
        xe = SIGNED ? {{WIDTH{x[WIDTH-1]}}, x} : {{WIDTH{1'b0}}, x};
        ye = SIGNED ? {{WIDTH{y[WIDTH-1]}}, y} : {{WIDTH{1'b0}}, y};
        return xe * ye;  // modulo 2^(2W) == correct two's-complement product
    endfunction

    // ------------------------------------------------------------ apply/check
    task automatic check(input logic [WIDTH-1:0] x, input logic [WIDTH-1:0] y);
        logic [PW-1:0] exp;
        a = x;
        b = y;
        #1;
        exp = golden(x, y);
        n_vectors++;
        if (p !== exp) begin
            n_errors++;
            if (n_errors <= 10)
                $display("ERROR: a=%h b=%h  got p=%h  expected %h", x, y, p, exp);
        end
    endtask

    // ------------------------------------------------- random wide operands
    function automatic logic [WIDTH-1:0] rand_operand();
        logic [159:0] r;  // enough for WIDTH <= 128
        for (int k = 0; k < 5; k++) r[k*32+:32] = $urandom();
        return r[WIDTH-1:0];
    endfunction

    // --------------------------------------------------------- corner values
    localparam int NC = 10;
    logic [WIDTH-1:0] corners [NC];

    initial begin
        corners[0] = '0;                                  // 0
        corners[1] = WIDTH'(1);                           // 1
        corners[2] = WIDTH'(2);                           // 2
        corners[3] = '1;                                  // all ones (-1 signed)
        corners[4] = {1'b1, {(WIDTH - 1) {1'b0}}};        // MSB only (min signed)
        corners[5] = {1'b0, {(WIDTH - 1) {1'b1}}};        // max signed
        corners[6] = {(WIDTH / 2) {2'b10}};               // 1010...
        corners[7] = {(WIDTH / 2) {2'b01}};               // 0101...
        corners[8] = {1'b1, {(WIDTH - 2) {1'b0}}, 1'b1};  // 100..01
        corners[9] = {(WIDTH / 2) {1'b1}} << (WIDTH / 4); // middle ones
    end

    // ------------------------------------------------------------------ main
    initial begin
        void'($urandom(SEED));
        #1;
        $display("tb_mult_comb: WIDTH=%0d SIGNED=%0d ARCH=%0d", WIDTH, SIGNED, ARCH);

        if (WIDTH <= 8) begin
            for (int i = 0; i < (1 << WIDTH); i++)
                for (int j = 0; j < (1 << WIDTH); j++)
                    check(WIDTH'(i), WIDTH'(j));
        end else begin
            foreach (corners[i])
                foreach (corners[j])
                    check(corners[i], corners[j]);
            repeat (NUM_RANDOM) check(rand_operand(), rand_operand());
        end

        if (n_errors == 0)
            $display("TEST PASSED: tb_mult_comb WIDTH=%0d SIGNED=%0d ARCH=%0d vectors=%0d errors=0",
                     WIDTH, SIGNED, ARCH, n_vectors);
        else
            $display("TEST FAILED: tb_mult_comb WIDTH=%0d SIGNED=%0d ARCH=%0d vectors=%0d errors=%0d",
                     WIDTH, SIGNED, ARCH, n_vectors, n_errors);
        $finish;
    end

endmodule
