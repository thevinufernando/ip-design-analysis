// ============================================================================
// mult_shift_add_comb.sv
// ----------------------------------------------------------------------------
// Purely combinational shift-and-add multiplier: the "paper and pencil"
// algorithm fully unrolled in space.  For every multiplier bit b[i] a partial
// product (a AND b[i]) weighted by 2^i is added to a running sum, giving a
// linear chain of WIDTH adders (no carry-save tree - that comes later with
// Wallace/Dadda designs).
//
// Two architectures (parameter ARCH) are provided so the synthesis cost of a
// naive description can be compared with an optimised one:
//
//   ARCH = 0  "LSHIFT"  - textbook form. The multiplicand is shifted LEFT by i
//                         and added into a 2*WIDTH-bit accumulator, so each
//                         stage is a 2*WIDTH-bit adder (~2W^2 adder bits).
//                         Unrolled version of the sequential "v1" multiplier.
//
//   ARCH = 1  "RSHIFT"  - array form. Low product bits are final as soon as
//                         they are produced, so after each stage the LSB is
//                         retired and the running sum is shifted RIGHT; each
//                         stage is only a (WIDTH+1)-bit adder (~W^2 bits).
//                         Unrolled version of the sequential "v2" multiplier.
//
// Signed operation (SIGNED = 1) uses true two's-complement shift-and-add:
//   a*b = sum_{i<W-1} b[i]*a*2^i  -  b[W-1]*a*2^(W-1)
// i.e. the multiplicand is sign-extended and the partial product of the
// multiplier's sign bit is SUBTRACTED.  No abs()/negate stages are needed.
//
// NOTE: The '*' operator is intentionally never used (it would infer the
//       FPGA's embedded DSP multipliers, which is not what we study here).
// ============================================================================
module mult_shift_add_comb #(
    parameter int WIDTH  = 8,     // operand width in bits (8/16/32/64/128)
    parameter bit SIGNED = 1'b0,  // 0: unsigned, 1: two's complement
    parameter int ARCH   = 1      // 0: LSHIFT (2W adders), 1: RSHIFT (W+1 adders)
) (
    input  logic [WIDTH-1:0]   a,  // multiplicand
    input  logic [WIDTH-1:0]   b,  // multiplier
    output logic [2*WIDTH-1:0] p   // product
);

    localparam int PW = 2 * WIDTH;

    // Quartus Standard needs explicit generate regions and genvar declarations
    genvar i;

    // Extension bit of the multiplicand: its sign for signed, 0 for unsigned
    logic a_ext;
    assign a_ext = SIGNED ? a[WIDTH-1] : 1'b0;

    generate
    if (ARCH == 0) begin : g_lshift
        // --------------------------------------------------------------------
        // LSHIFT: acc[i+1] = acc[i] +/- (b[i] ? a_ext << i : 0)   (2W-bit adds)
        // --------------------------------------------------------------------
        logic [PW-1:0] a_wide;
        logic [PW-1:0] acc [0:WIDTH];

        assign a_wide = {{WIDTH{a_ext}}, a};
        assign acc[0] = '0;

        for (i = 0; i < WIDTH; i++) begin : g_stage
            logic [PW-1:0] pp;  // partial product i, already weighted by 2^i
            assign pp = b[i] ? (a_wide << i) : '0;

            if (SIGNED && (i == WIDTH - 1)) begin : g_sub
                assign acc[i+1] = acc[i] - pp;  // sign bit has weight -2^(W-1)
            end else begin : g_add
                assign acc[i+1] = acc[i] + pp;
            end
        end

        assign p = acc[WIDTH];

    end else begin : g_rshift
        // --------------------------------------------------------------------
        // RSHIFT: hi[i] holds (sum of first i partial products) >> i.
        //   t      = hi[i] +/- (b[i] ? a : 0)          (W+1-bit add)
        //   p[i]   = t[0]                              (bit is now final)
        //   hi[i+1]= t >> 1  (arithmetic for signed)
        // The top half of the product is the last t without its LSB.
        // --------------------------------------------------------------------
        logic [WIDTH-1:0] hi [0:WIDTH];  // running upper partial sum (W bits)
        logic [WIDTH:0]   t  [0:WIDTH-1];  // stage result (W+1 bits)

        assign hi[0] = '0;

        for (i = 0; i < WIDTH; i++) begin : g_stage
            logic [WIDTH:0] op_hi;  // hi[i] extended to W+1 bits
            logic [WIDTH:0] pp;     // partial product, extended to W+1 bits

            assign op_hi = {(SIGNED ? hi[i][WIDTH-1] : 1'b0), hi[i]};
            assign pp    = b[i] ? {a_ext, a} : '0;

            if (SIGNED && (i == WIDTH - 1)) begin : g_sub
                assign t[i] = op_hi - pp;
            end else begin : g_add
                assign t[i] = op_hi + pp;
            end

            assign p[i]    = t[i][0];        // retire the finished low bit
            assign hi[i+1] = t[i][WIDTH:1];  // shift the rest right by one
        end

        assign p[PW-1:WIDTH] = t[WIDTH-1][WIDTH:1];
    end
    endgenerate

endmodule
