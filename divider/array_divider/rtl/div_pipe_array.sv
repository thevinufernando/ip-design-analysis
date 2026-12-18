// ============================================================================
// div_pipe_array.sv  -  PIPELINED restoring array divider, mixed widths,
//                       signed or unsigned (RISC-V / C semantics)
// ----------------------------------------------------------------------------
//     q[WN-1:0] = a / b ,   r[WD-1:0] = a % b
//     a: dividend, WN bits     b: divisor, WD bits     (WN, WD = 8 ... 128)
//
// The combinational shift-and-subtract array (one restoring row per dividend
// bit, first rows trimmed - divider/shift_and_substract_core) cut into
// pipeline stages: a register after every ROWS_PER_STAGE (= K) rows, so a new
// division can enter every clock cycle while earlier ones are still in flight.
//
//   operand stage   |a|, |b|, divisor bit length, result signs  -> registers
//   row stage 1..NS K restoring rows each (NS = ceil(WN / K))   -> registers
//   result stage    sign correction of q and r                   -> registers
//
//   latency  L  = NS + 2 cycles (accept -> out_valid)
//   interval II = 1 cycle (one division per clock when out_ready = 1)
//
// Each row stage carries its own copy of everything an in-flight division
// needs: partial remainder (WD bits), dividend/quotient shift register (WN
// bits: dividend bits leave at the top, quotient bits enter at the bottom),
// divisor (WD), divisor bit length, two sign bits and a valid bit. Registers
// that always hold 0 (the narrow partial remainders of the first stages) are
// removed by synthesis.
//
// Restoring row t (t = 0 for the dividend MSB), as in div_shift_sub_core:
//     x = {rem, next dividend bit};  fits = (x >= d);  q bit = fits
//     rem = fits ? x - d : x
// Trimmed rows: before row t the remainder holds at most t dividend bits, so
// x < 2^(t+1) and needs only a (t+1)-bit subtractor; d can only fit if it is
// shorter than t+2 bits. In the combinational core that test came from a
// prefix chain over d; here each stage holds a different division, so the
// divisor's BIT LENGTH (8 bits at most) is computed once in the operand stage
// and travels with the data: a trimmed row only compares it with a constant.
//
// Flow control: the whole pipeline advances when its last stage is empty or
// its result is taken (adv = !out_valid | out_ready); in_ready = adv.
// Divide by zero: bit length 0, every trial fits -> q = all ones,
// r = a mod 2^WD (the other dividers' RISC-V behaviour); MIN / -1 -> q = MIN.
// ============================================================================
module div_pipe_array #(
    parameter int WN             = 32,
    parameter int WD             = 32,
    parameter bit SIGNED         = 1'b0,
    parameter int ROWS_PER_STAGE = 1      // K: restoring rows between registers
) (
    input  logic          clk,
    input  logic          rst,
    input  logic          in_valid,
    output logic          in_ready,
    input  logic [WN-1:0] a,
    input  logic [WD-1:0] b,
    output logic          out_valid,
    input  logic          out_ready,
    output logic [WN-1:0] q,
    output logic [WD-1:0] r
);

    localparam int K  = ROWS_PER_STAGE;
    localparam int NS = (WN + K - 1) / K;            // row stages
    localparam int LW = $clog2(WD + 1);              // divisor bit-length width

    // ---- divisor bit length: position of the highest 1 plus one (0 for d = 0)
    function automatic logic [LW-1:0] bit_length(input logic [WD-1:0] v);
        bit_length = '0;
        for (int i = 0; i < WD; i++)
            if (v[i]) bit_length = LW'(i + 1);
    endfunction

    // ---- pipeline registers: index 0 = operand stage, NS = after the last row
    logic [WD-1:0] rem_r  [0:NS];
    logic [WN-1:0] qr_r   [0:NS];
    logic [WD-1:0] d_r    [0:NS];
    logic [LW-1:0] dlen_r [0:NS];
    logic          qneg_r [0:NS];
    logic          rneg_r [0:NS];
    logic [NS+1:0] v_r;                              // valid of stages 0 .. NS+1

    logic adv;
    assign adv       = ~v_r[NS+1] | out_ready;
    assign in_ready  = adv;
    assign out_valid = v_r[NS+1];

    // ---- operand stage ---------------------------------------------------------
    logic          a_neg, b_neg;
    logic [WN-1:0] a_mag;
    logic [WD-1:0] b_mag;
    assign a_neg = SIGNED & a[WN-1];
    assign b_neg = SIGNED & b[WD-1];
    assign a_mag = (a ^ {WN{a_neg}}) + WN'(a_neg);   // |a|: invert and add one
    assign b_mag = (b ^ {WD{b_neg}}) + WD'(b_neg);   // |b|

    always_ff @(posedge clk) begin
        if (adv) begin
            rem_r[0]  <= '0;
            qr_r[0]   <= a_mag;
            d_r[0]    <= b_mag;
            dlen_r[0] <= bit_length(b_mag);
            // quotient negative when the signs differ - but never for b = 0
            // (RISC-V wants -1); b = 0 is tested on the RAW divisor so the
            // test does not wait for the |b| negation
            qneg_r[0] <= (a_neg ^ b_neg) & (b != '0);
            rneg_r[0] <= a_neg;                      // remainder: dividend's sign
        end
    end

    // ---- row stages ------------------------------------------------------------
    genvar g, j;
    generate
        for (g = 0; g < NS; g++) begin : g_stage
            logic [WD-1:0] rr [0:K];                 // remainder through the K rows
            logic [WN-1:0] qq [0:K];                 // dividend/quotient through the rows
            assign rr[0] = rem_r[g];
            assign qq[0] = qr_r[g];

            for (j = 0; j < K; j++) begin : g_row
                localparam int T  = g * K + j;                            // global row index
                localparam int XW = (T < WD) ? T + 1 : WD + 1;            // bits of x
                if (T >= WN) begin : g_pad                                // WN not a multiple of K
                    assign rr[j+1] = rr[j];
                    assign qq[j+1] = qq[j];
                end else begin : g_r
                    logic [XW-1:0] x;
                    logic [XW:0]   diff;
                    logic          fits;
                    // SHIFT: bring down the next dividend bit
                    if (XW == 1) begin : g_first
                        assign x = qq[j][WN-1];
                    end else begin : g_shift
                        assign x = {rr[j][XW-2:0], qq[j][WN-1]};
                    end
                    // SUBTRACT, RESTORE
                    if (XW == WD + 1) begin : g_full
                        assign diff    = {1'b0, x} - {2'b00, d_r[g]};
                        assign fits    = ~diff[XW];
                        assign rr[j+1] = fits ? diff[WD-1:0] : x[WD-1:0];
                    end else begin : g_trim
                        // d fits only if it is at most XW bits long
                        assign diff = {1'b0, x} - {1'b0, d_r[g][XW-1:0]};
                        assign fits = ~diff[XW] & (dlen_r[g] <= LW'(XW));
                        if (XW == WD) begin : g_nopad
                            assign rr[j+1] = fits ? diff[XW-1:0] : x;
                        end else begin : g_pad0
                            assign rr[j+1] = {{(WD-XW){1'b0}}, (fits ? diff[XW-1:0] : x)};
                        end
                    end
                    assign qq[j+1] = {qq[j][WN-2:0], fits};
                end
            end

            always_ff @(posedge clk) begin
                if (adv) begin
                    rem_r[g+1]  <= rr[K];
                    qr_r[g+1]   <= qq[K];
                    d_r[g+1]    <= d_r[g];
                    dlen_r[g+1] <= dlen_r[g];
                    qneg_r[g+1] <= qneg_r[g];
                    rneg_r[g+1] <= rneg_r[g];
                end
            end
        end
    endgenerate

    // ---- result stage: signs ---------------------------------------------------
    always_ff @(posedge clk) begin
        if (adv) begin
            q <= (qr_r[NS]  ^ {WN{qneg_r[NS]}}) + WN'(qneg_r[NS]);
            r <= (rem_r[NS] ^ {WD{rneg_r[NS]}}) + WD'(rneg_r[NS]);
        end
    end

    // ---- valid bits -----------------------------------------------------------
    always_ff @(posedge clk) begin
        if (rst)
            v_r <= '0;
        else if (adv)
            v_r <= {v_r[NS:0], in_valid};
    end

endmodule
