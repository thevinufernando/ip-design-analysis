/* ============================================================================
 * mat_sw.h - software matrix multiplication on Nios V/m (RV32I, no M extension)
 * ----------------------------------------------------------------------------
 *     C = A x B      A, B: N x N matrices of W-bit elements (row-major),
 *                    C   : N x N, exact (the hardware designs' CW = 2W +
 *                          clog2(N) bits fit the accumulator types below)
 * Same problem sizes as the two hardware matrix multipliers: N = 3, 5, 7,
 * W = 8 / 16, signed or unsigned. Every element multiplication is the C '*'
 * operator; with -march=rv32i GCC turns it into a call of libgcc's
 * __mulsi3 (32 x 32 -> 32 bit) or __muldi3 (64 x 64 -> 64 bit).
 *
 * Two implementations:
 *   mm_*     the optimised code (the primary reference), one function per
 *            (N, W, sign) so that every loop bound is a constant:
 *            - the dot-product loop over k is fully unrolled; the row of A is
 *              held in registers while the N columns of B are processed;
 *            - every product is a 32-bit multiply (__mulsi3): a 16 x 16 bit
 *              product always fits 32 bits, so the 64-bit __muldi3 is never
 *              needed;
 *            - accumulators are as narrow as exactness allows: 32 bit for
 *              8-bit elements (19 bits needed), 64 bit for 16-bit (35 bits);
 *            - __mulsi3 loops once per bit of its SECOND operand, so a
 *              negative signed element (sign-extended to 32 bits) would cost
 *              32 iterations: signed matrices are multiplied as magnitudes
 *              (at most W bits -> at most W iterations; magnitudes and signs
 *              of B computed once, O(N^2)) and the sign of each product is
 *              applied without a branch: (p ^ s) - s.
 *   mmn_*    a straightforward version, for comparison: one generic
 *            function per element type, N passed at run time, the usual
 *            i-j-k triple loop with 64-bit products
 *            acc += (int64_t)A[i][k] * B[k][j]      (-> __muldi3)
 * ==========================================================================*/
#ifndef MAT_SW_H
#define MAT_SW_H

#include <stdint.h>

/* optimised: a, b = N*N elements (uint8/int8/uint16/int16), c = N*N results
 * (int32 / uint32 for W = 8, int64 / uint64 for W = 16)                    */
typedef void (*mm_fn)(const void *a, const void *b, void *c);
/* straightforward: n at run time, c = n*n int64 results                    */
typedef void (*mmn_fn)(int n, const void *a, const void *b, int64_t *c);

void mm_u8_3 (const void *a, const void *b, void *c);
void mm_s8_3 (const void *a, const void *b, void *c);
void mm_u16_3(const void *a, const void *b, void *c);
void mm_s16_3(const void *a, const void *b, void *c);
void mm_u8_5 (const void *a, const void *b, void *c);
void mm_s8_5 (const void *a, const void *b, void *c);
void mm_u16_5(const void *a, const void *b, void *c);
void mm_s16_5(const void *a, const void *b, void *c);
void mm_u8_7 (const void *a, const void *b, void *c);
void mm_s8_7 (const void *a, const void *b, void *c);
void mm_u16_7(const void *a, const void *b, void *c);
void mm_s16_7(const void *a, const void *b, void *c);

void mmn_u8 (int n, const void *a, const void *b, int64_t *c);
void mmn_s8 (int n, const void *a, const void *b, int64_t *c);
void mmn_u16(int n, const void *a, const void *b, int64_t *c);
void mmn_s16(int n, const void *a, const void *b, int64_t *c);

/* empty routines with the same signatures: call + timer-read overhead */
void mm_nop (const void *a, const void *b, void *c);
void mmn_nop(int n, const void *a, const void *b, int64_t *c);

#endif
