/* ============================================================================
 * div_sw.h - software dividers measured on Nios V/m (RV32I, no M extension)
 * ----------------------------------------------------------------------------
 * Every routine has the same signature so the benchmark can time them through
 * one table:   fn(a, b, res)
 *   a, b : dividend and divisor (W bits each), little-endian 32-bit words
 *          (W <= 32 -> one word, the value in the low W bits; signed values
 *          are W-bit two's-complement patterns, like the hardware ports)
 *   res  : {r, q} = remainder << W | quotient, 2W bits - the same result
 *          layout as the hardware dividers on the bench
 *
 * Division rules = RISC-V / C, identical to the hardware dividers:
 *   quotient truncated toward zero, remainder with the dividend's sign;
 *   b = 0      -> q = all ones, r = a;
 *   MIN / -1   -> q = MIN,      r = 0 (signed).
 * (In C, x / 0 and MIN / -1 are undefined behaviour, so the c_* routines
 *  test for them explicitly, as a careful programmer must.)
 *
 * Two families:
 *   sd_*  hand-written restoring shift-and-subtract (the software twin of
 *         the sequential restoring divider): exactly W iterations, each a
 *         shift, a trial subtraction and a keep/restore decision; signed
 *         by sign-magnitude around the unsigned loop (as the hardware).
 *   c_*   the C '/' and '%' operators. With -march=rv32i GCC cannot emit
 *         'div'/'rem', so it calls libgcc: __udivsi3/__umodsi3 (and the
 *         signed __divsi3/__modsi3) up to 32 bit, __udivdi3/__umoddi3
 *         (__divdi3/__moddi3) for 64 bit. 128 bit has no C type on RV32:
 *         multi-word long division (Knuth's algorithm D, 32-bit digits)
 *         written with uint64_t '/' and '*' (-> __udivdi3, __muldi3).
 * ==========================================================================*/
#ifndef DIV_SW_H
#define DIV_SW_H

#include <stdint.h>

typedef void (*div_fn)(const uint32_t *a, const uint32_t *b, uint32_t *res);

/* hand-written restoring shift-and-subtract */
void sd_u8  (const uint32_t *a, const uint32_t *b, uint32_t *res);
void sd_s8  (const uint32_t *a, const uint32_t *b, uint32_t *res);
void sd_u16 (const uint32_t *a, const uint32_t *b, uint32_t *res);
void sd_s16 (const uint32_t *a, const uint32_t *b, uint32_t *res);
void sd_u32 (const uint32_t *a, const uint32_t *b, uint32_t *res);
void sd_s32 (const uint32_t *a, const uint32_t *b, uint32_t *res);
void sd_u64 (const uint32_t *a, const uint32_t *b, uint32_t *res);
void sd_s64 (const uint32_t *a, const uint32_t *b, uint32_t *res);
void sd_u128(const uint32_t *a, const uint32_t *b, uint32_t *res);
void sd_s128(const uint32_t *a, const uint32_t *b, uint32_t *res);

/* compiler '/' and '%' (libgcc); 128 bit: Knuth algorithm D */
void c_u8  (const uint32_t *a, const uint32_t *b, uint32_t *res);
void c_s8  (const uint32_t *a, const uint32_t *b, uint32_t *res);
void c_u16 (const uint32_t *a, const uint32_t *b, uint32_t *res);
void c_s16 (const uint32_t *a, const uint32_t *b, uint32_t *res);
void c_u32 (const uint32_t *a, const uint32_t *b, uint32_t *res);
void c_s32 (const uint32_t *a, const uint32_t *b, uint32_t *res);
void c_u64 (const uint32_t *a, const uint32_t *b, uint32_t *res);
void c_s64 (const uint32_t *a, const uint32_t *b, uint32_t *res);
void c_u128(const uint32_t *a, const uint32_t *b, uint32_t *res);
void c_s128(const uint32_t *a, const uint32_t *b, uint32_t *res);

/* empty routine with the same signature: call + timer-read overhead */
void div_nop(const uint32_t *a, const uint32_t *b, uint32_t *res);

/* two's-complement negation of an n-word value (also used by main.c) */
void neg_words_n(uint32_t *v, int n);

#endif
