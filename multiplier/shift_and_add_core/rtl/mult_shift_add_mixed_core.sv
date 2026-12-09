// ============================================================================
// mult_shift_add_mixed_core.sv
// ----------------------------------------------------------------------------
// Combinational shift-and-add multiplier for operands of DIFFERENT widths:
//     p[WM+WQ-1:0] = m[WM-1:0] (multiplicand)  x  q[WQ-1:0] (multiplier)
//
// Same algorithm as mult_shift_add_comb (same-width design), generalised:
//   * one adder stage per MULTIPLIER bit  -> WQ stages in series
//   * each stage adds the MULTIPLICAND    -> stage width WM+1 (RSHIFT)
// so area ~ WM*WQ and the critical path grows with WQ (see the wrapper
// mult_shift_add_mixed.sv, which can make the narrower operand q).
//
// Signedness is chosen PER OPERAND (signed x unsigned is a real use case,
// e.g. RISC-V MULHSU):
//   M_SIGNED : multiplicand is two's complement -> it is sign-extended and
//              the running sum can be negative (arithmetic right shift).
//   Q_SIGNED : multiplier MSB has weight -2^(WQ-1) -> last stage SUBTRACTS.
// The product always fits exactly in WM+WQ bits, for every sign combination.
//
//   ARCH = 0  "LSHIFT" : multiplicand shifted left into a (WM+WQ)-bit sum
//   ARCH = 1  "RSHIFT" : running sum shifted right, (WM+1)-bit adders
// No '*' operator is used (it would infer DSP blocks).
// ============================================================================
module mult_shift_add_mixed_core #(
    parameter int WM       = 32,    // multiplicand width
    parameter int WQ       = 8,     // multiplier width (= number of adder stages)
    parameter bit M_SIGNED = 1'b0,
    parameter bit Q_SIGNED = 1'b0,
    parameter int ARCH     = 1
) (
    input  logic [WM-1:0]    m,
    input  logic [WQ-1:0]    q,
    output logic [WM+WQ-1:0] p
);

    localparam int PW = WM + WQ;

    // Extension bit of the multiplicand: its sign if signed, else 0
    logic m_ext;
    assign m_ext = M_SIGNED ? m[WM-1] : 1'b0;

    // Quartus Standard needs explicit generate regions and genvar declarations
    genvar i;

    generate
    if (ARCH == 0) begin : g_lshift
        // --------------------------------------------------------------------
        // LSHIFT: acc[i+1] = acc[i] +/- (q[i] ? m_wide << i : 0)  (PW-bit adds)
        // --------------------------------------------------------------------
        logic [PW-1:0] m_wide;
        logic [PW-1:0] acc [0:WQ];

        assign m_wide = {{WQ{m_ext}}, m};
        assign acc[0] = '0;

        for (i = 0; i < WQ; i++) begin : g_stage
            logic [PW-1:0] pp;
            assign pp = q[i] ? (m_wide << i) : '0;

            if (Q_SIGNED && (i == WQ - 1)) begin : g_sub
                assign acc[i+1] = acc[i] - pp;
            end else begin : g_add
                assign acc[i+1] = acc[i] + pp;
            end
        end

        assign p = acc[WQ];

    end else begin : g_rshift
        // --------------------------------------------------------------------
        // RSHIFT: hi[i] = (sum of first i partial products) >> i   (WM bits)
        //   t       = hi[i] +/- (q[i] ? m : 0)     (WM+1-bit add/sub)
        //   p[i]    = t[0]                         (final product bit)
        //   hi[i+1] = t >> 1                       (arithmetic if M_SIGNED)
        // Before the last stage the running sum has the sign of m, so hi is
        // sign-extended only when M_SIGNED.  The last stage (subtract when
        // Q_SIGNED) produces a WM+1-bit two's-complement value whose upper WM
        // bits are the top of the product.
        // --------------------------------------------------------------------
        logic [WM-1:0] hi [0:WQ];
        logic [WM:0]   t  [0:WQ-1];

        assign hi[0] = '0;

        for (i = 0; i < WQ; i++) begin : g_stage
            logic [WM:0] op_hi;
            logic [WM:0] pp;

            assign op_hi = {(M_SIGNED ? hi[i][WM-1] : 1'b0), hi[i]};
            assign pp    = q[i] ? {m_ext, m} : '0;

            if (Q_SIGNED && (i == WQ - 1)) begin : g_sub
                assign t[i] = op_hi - pp;
            end else begin : g_add
                assign t[i] = op_hi + pp;
            end

            assign p[i]    = t[i][0];
            assign hi[i+1] = t[i][WM:1];
        end

        assign p[PW-1:WQ] = t[WQ-1][WM:1];
    end
    endgenerate

endmodule
