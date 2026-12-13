// ============================================================================
// tb_array_mult.sv  -  self-checking testbench for array_mult
// ----------------------------------------------------------------------------
//  * WA = WB = 8 : exhaustive (65536 pairs)
//  * otherwise   : every pair of per-width corner values + NUM_RANDOM random
// Golden: each operand extended to WA+WB bits according to ITS OWN
// signedness, multiplied with '*' modulo 2^(WA+WB) (testbench only).
// ============================================================================
`timescale 1ns / 1ps

module tb_array_mult;

    parameter int WA         = 32;
    parameter int WB         = 8;
    parameter bit A_SIGNED   = 1'b0;
    parameter bit B_SIGNED   = 1'b0;
    parameter int FINAL_ADDER = 0;
    parameter bit AUTO_SWAP  = 1'b1;
    parameter int NUM_RANDOM = 3000;
    parameter int SEED       = 1;

    localparam int PW = WA + WB;

    logic [WA-1:0] a;
    logic [WB-1:0] b;
    logic [PW-1:0] p;

    array_mult #(
        .WA(WA), .WB(WB), .A_SIGNED(A_SIGNED), .B_SIGNED(B_SIGNED),
        .FINAL_ADDER(FINAL_ADDER), .AUTO_SWAP(AUTO_SWAP)
    ) dut (
        .a(a), .b(b), .p(p)
    );

    int unsigned n_vectors = 0;
    int unsigned n_errors  = 0;

    function automatic logic [PW-1:0] golden(input logic [WA-1:0] x, input logic [WB-1:0] y);
        logic [PW-1:0] xe, ye;
        xe = A_SIGNED ? {{WB{x[WA-1]}}, x} : {{WB{1'b0}}, x};
        ye = B_SIGNED ? {{WA{y[WB-1]}}, y} : {{WA{1'b0}}, y};
        return xe * ye;
    endfunction

    task automatic check(input logic [WA-1:0] x, input logic [WB-1:0] y);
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

    function automatic logic [127:0] rand128();
        logic [127:0] r;
        for (int k = 0; k < 4; k++) r[k*32+:32] = $urandom();
        return r;
    endfunction

    // corner value k for a w-bit operand (returned in the low w bits)
    function automatic logic [127:0] corner(input int k, input int w);
        logic [127:0] ones, v;
        ones = (w == 128) ? '1 : ((128'd1 << w) - 1);
        case (k)
            0: v = 0;                                      // 0
            1: v = 1;                                      // 1
            2: v = 2;                                      // 2
            3: v = ones;                                   // all ones / -1
            4: v = 128'd1 << (w - 1);                      // MSB only / min signed
            5: v = ones >> 1;                              // max signed
            6: v = {64{2'b10}};                            // 1010...
            7: v = {64{2'b01}};                            // 0101...
            8: v = (128'd1 << (w - 1)) | 128'd1;           // 100...01
            default: v = rand128();
        endcase
        return v & ones;
    endfunction

    initial begin
        void'($urandom(SEED));
        #1;
        $display("tb_array_mult: WA=%0d WB=%0d A_SIGNED=%0d B_SIGNED=%0d FINAL_ADDER=%0d AUTO_SWAP=%0d",
                 WA, WB, A_SIGNED, B_SIGNED, FINAL_ADDER, AUTO_SWAP);

        if (WA + WB <= 16) begin
            for (int i = 0; i < (1 << WA); i++)
                for (int j = 0; j < (1 << WB); j++)
                    check(WA'(i), WB'(j));
        end else begin
            for (int i = 0; i < 9; i++)
                for (int j = 0; j < 9; j++)
                    check(WA'(corner(i, WA)), WB'(corner(j, WB)));
            repeat (NUM_RANDOM) check(WA'(rand128()), WB'(rand128()));
        end

        if (n_errors == 0)
            $display("TEST PASSED: tb_array_mult WA=%0d WB=%0d vectors=%0d errors=0", WA, WB, n_vectors);
        else
            $display("TEST FAILED: tb_array_mult WA=%0d WB=%0d vectors=%0d errors=%0d",
                     WA, WB, n_vectors, n_errors);
        $finish;
    end

endmodule
