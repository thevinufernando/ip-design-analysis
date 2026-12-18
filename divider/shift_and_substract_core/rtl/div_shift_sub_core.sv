// ============================================================================
// div_shift_sub_core.sv  -  combinational shift-and-subtract divider (UNSIGNED)
// ----------------------------------------------------------------------------
//     q[WN-1:0] = n / d ,   r[WD-1:0] = n % d        (n: WN bits, d: WD bits)
//
// This is long division as done by hand, one quotient bit per stage, unrolled
// into WN stages of logic ("restoring array divider"):
//
//     rem = 0
//     for i = WN-1 downto 0:                 -- MSB of the dividend first
//         x    = {rem, n[i]}                 -- SHIFT: bring down the next bit
//         diff = x - d                       -- SUBTRACT (trial)
//         if (diff >= 0)  q[i] = 1, rem = diff   -- divisor fits
//         else            q[i] = 0, rem = x      -- "restore": keep x
//
// Each stage = one subtractor + one 2:1 multiplexer; the borrow out of the
// subtractor IS the (inverted) quotient bit and also drives the multiplexer.
// Stages are in series (stage s+1 needs rem from stage s), so the critical
// path crosses WN subtractor carry chains: delay ~ WN x WD, area ~ 2 x WN x WD.
//
// Width of the partial remainder: before a stage rem < d, so x = 2*rem + bit
// < 2*d -> x needs WD+1 bits, and the new rem (< d) fits in WD bits again.
//
// Divide by zero (d = 0): every trial subtraction "fits", so q = all ones and
// rem collects the dividend bits -> r = n mod 2^WD. This is exactly the
// RISC-V rule (q = 2^WN - 1, r = dividend) whenever WN <= WD, for free.
//
// ARCH selects how the FIRST stages are built:
//   0 : textbook array - every stage has a full (WD+1)-bit subtractor.
//   1 : trimmed - at stage s (s = 0 for the dividend MSB) the partial
//       remainder holds at most s+1 dividend bits, so x < 2^(s+1). While
//       s+1 <= WD, x can only reach d if d's upper bits d[WD-1:s+1] are all
//       zero; the stage then needs only an (s+1)-bit subtractor plus that
//       zero test (shared by all stages as a prefix chain). Saves about
//       WD^2/2 subtractor bits when WN >= WD. The Quartus sweep shows whether
//       synthesis already finds this simplification by itself for ARCH 0.
// Both architectures give identical results.
// ============================================================================
module div_shift_sub_core #(
    parameter int WN   = 32,     // dividend (and quotient) width
    parameter int WD   = 32,     // divisor (and remainder) width
    parameter int ARCH = 1       // 0: full-width stages, 1: trimmed first stages
) (
    input  logic [WN-1:0] n,     // dividend (unsigned)
    input  logic [WD-1:0] d,     // divisor  (unsigned)
    output logic [WN-1:0] q,     // quotient
    output logic [WD-1:0] r      // remainder
);

    // rem[s] = partial remainder entering stage s (rem[0] = 0, rem[WN] = r)
    logic [WD-1:0] rem [0:WN];
    assign rem[0] = '0;

    // dz[k] = 1 when d[WD-1:k] == 0  (dz[WD] = 1: empty range). Prefix chain
    // shared by all trimmed stages; it depends only on d, so it is computed
    // in parallel with the stage chain and is not on the critical path.
    logic [WD:0] dz;
    assign dz[WD] = 1'b1;

    genvar k, s;
    generate
        for (k = 0; k < WD; k++) begin : g_dz          // genvars stay >= 0
            assign dz[WD-1-k] = dz[WD-k] & ~d[WD-1-k];
        end

        for (s = 0; s < WN; s++) begin : g_stage
            localparam int I  = WN - 1 - s;                          // dividend bit
            localparam int XW = (ARCH == 1 && s < WD) ? s + 1 : WD + 1; // bits of x

            logic [XW-1:0] x;          // shifted partial remainder
            logic [XW:0]   diff;       // x - d with the borrow in the MSB
            logic          fits;       // x >= d  ->  quotient bit
            logic [WD-1:0] rem_next;

            // SHIFT: bring down dividend bit I
            if (XW == 1) begin : g_first
                assign x = n[I];                         // rem is still 0
            end else begin : g_shift
                assign x = {rem[s][XW-2:0], n[I]};
            end

            // SUBTRACT: trial subtraction, the borrow tells whether d fits;
            // then RESTORE (keep x) or keep the difference. Both are < d,
            // so the new partial remainder fits in WD bits.
            if (XW == WD + 1) begin : g_full
                assign diff     = {1'b0, x} - {2'b00, d};
                assign fits     = ~diff[XW];
                assign rem_next = fits ? diff[WD-1:0] : x[WD-1:0];
            end else begin : g_trim
                // only the low XW bits of d can be compared; the high bits
                // must be zero for d to fit at all
                assign diff = {1'b0, x} - {1'b0, d[XW-1:0]};
                assign fits = ~diff[XW] & dz[XW];
                if (XW == WD) begin : g_nopad
                    assign rem_next = fits ? diff[XW-1:0] : x;
                end else begin : g_pad
                    assign rem_next = {{(WD-XW){1'b0}}, (fits ? diff[XW-1:0] : x)};
                end
            end

            assign q[I]       = fits;
            assign rem[s + 1] = rem_next;
        end
    endgenerate

    assign r = rem[WN];

endmodule
