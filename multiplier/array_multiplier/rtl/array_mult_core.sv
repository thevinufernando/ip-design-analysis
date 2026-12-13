// ============================================================================
// array_mult_core.sv  -  parallel ARRAY multiplier (carry-save array)
// ----------------------------------------------------------------------------
//     p[WM+WQ-1:0] = m[WM-1:0] (multiplicand) x q[WQ-1:0] (multiplier)
//
// Structure (one row of full adders per multiplier bit):
//
//   partial products  pp_j = (m AND q[j]) << j        (WQ rows)
//
//      row 0 ----------------------------+
//      constant row (signed correction) -+--> S0, C0
//      row 1 --> [ FA FA FA ... FA ] ----> S1, C1      FA = full adder
//      row 2 --> [ FA FA FA ... FA ] ----> S2, C2           sum   -> same column
//        ...                                                carry -> next column,
//      row WQ-1 -> [ FA ... FA ] --------> S, C                      next row
//                         |
//            final carry-propagate adder  p = S + C
//
// The difference to the shift-and-add array (multiplier/shift_and_add_core):
// there every row is a ripple-carry adder, so a carry may travel along a whole
// row before the next row can use it.  Here every row is CARRY-SAVE: each
// full adder passes its carry DOWN to the next row (one column to the left)
// instead of along its own row, so a row costs exactly one full-adder delay,
// whatever its width.  Only the last step, merging the sum and carry
// vectors, needs carry propagation:
//     delay ~ (WQ - 1) full adders + one (WM+WQ)-bit carry-propagate add
//
// FINAL_ADDER selects that last adder:
//   0  the FPGA's dedicated carry chain (written as '+')
//   1  the textbook ripple-carry row of full adders built from LUTs
//
// Signed operands - modified Baugh-Wooley:
//   With two's complement, a bit pair a_i * b_j has NEGATIVE weight when
//   exactly one of the two bits is the sign bit of a signed operand.
//   Using  -x * 2^k = (NOT x) * 2^k - 2^k,  every such partial-product bit is
//   simply INVERTED and all the "-2^k" terms are collected into one constant
//   (computed at elaboration time), which enters the array as an extra row.
//   This covers U x U, S x S, S x U and U x S with no extra adders.
//
// No '*' operator is used (it would infer DSP blocks).
// ============================================================================
module array_mult_core #(
    parameter int WM          = 32,   // multiplicand width (row width)
    parameter int WQ          = 8,    // multiplier width   (number of rows)
    parameter bit M_SIGNED    = 1'b0,
    parameter bit Q_SIGNED    = 1'b0,
    parameter int FINAL_ADDER = 0     // 0 carry chain, 1 LUT ripple-carry
) (
    input  logic [WM-1:0]    m,
    input  logic [WQ-1:0]    q,
    output logic [WM+WQ-1:0] p
);

    localparam int PW = WM + WQ;

    // ------------------------------------------- Baugh-Wooley bookkeeping
    // a partial-product bit is inverted when it has negative weight
    function automatic bit negative(input int i, input int j);
        return (M_SIGNED && i == WM - 1) != (Q_SIGNED && j == WQ - 1);
    endfunction

    // correction constant = - sum of 2^(i+j) over the inverted bits (mod 2^PW)
    function automatic logic [PW-1:0] bw_constant();
        logic [PW-1:0] c;
        c = '0;
        for (int j = 0; j < WQ; j++)
            for (int i = 0; i < WM; i++)
                if (negative(i, j)) c = c - (PW'(1) << (i + j));
        return c;
    endfunction

    localparam logic [PW-1:0] BW_CONST = bw_constant();

    // ------------------------------------------- partial-product rows
    logic [PW-1:0] row [0:WQ-1];   // pp_j, already shifted to its columns

    genvar i, j;
    generate
        for (j = 0; j < WQ; j++) begin : g_row
            logic [WM-1:0] pp;
            for (i = 0; i < WM; i++) begin : g_bit
                if (negative(i, j)) begin : g_inv
                    assign pp[i] = ~(m[i] & q[j]);
                end else begin : g_pos
                    assign pp[i] = m[i] & q[j];
                end
            end
            assign row[j] = PW'(pp) << j;
        end
    endgenerate

    // ------------------------------------------- carry-save rows
    // s[j], c[j]: sum and carry vectors after row j (c already shifted one
    // column left, i.e. aligned with the column it is added into)
    logic [PW-1:0] s [0:WQ-1];
    logic [PW-1:0] c [0:WQ-1];

    assign s[0] = row[0];
    assign c[0] = BW_CONST;        // the constant row enters with row 0

    generate
        for (j = 1; j < WQ; j++) begin : g_csa
            // one row of full adders: a FA per column, all in parallel
            assign s[j] = s[j-1] ^ c[j-1] ^ row[j];
            assign c[j] = ((s[j-1] & c[j-1]) | (s[j-1] & row[j]) | (c[j-1] & row[j])) << 1;
        end
    endgenerate

    // ------------------------------------------- final carry-propagate adder
    generate
        if (FINAL_ADDER == 0) begin : g_cpa_chain
            assign p = s[WQ-1] + c[WQ-1];            // FPGA carry chain
        end else begin : g_cpa_ripple
            logic [PW:0] cy;                         // explicit ripple of FAs
            assign cy[0] = 1'b0;
            for (i = 0; i < PW; i++) begin : g_fa
                assign p[i]    = s[WQ-1][i] ^ c[WQ-1][i] ^ cy[i];
                assign cy[i+1] = (s[WQ-1][i] & c[WQ-1][i]) | (cy[i] & (s[WQ-1][i] ^ c[WQ-1][i]));
            end
        end
    endgenerate

endmodule
