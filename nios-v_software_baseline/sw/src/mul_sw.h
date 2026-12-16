/* ============================================================================
 * mul_sw.h - software multipliers measured on Nios V/m (RV32I, no M extension)
 * ----------------------------------------------------------------------------
 * Every routine has the same signature so the benchmark can time them through
 * one table:   fn(a, b, p)
 *   a, b : operands, little-endian 32-bit words (W <= 32 -> one word, the
 *          value in the low W bits; signed values are stored as W-bit
 *          two's-complement patterns, like the hardware ports)
 *   p    : full 2W-bit product, little-endian 32-bit words
 *
 * Two families:
 *   sa_*  hand-written shift-and-add (the software twin of the hardware
 *         designs): exactly W iterations, constant time, signed by
 *         two's complement (the multiplier's MSB partial product is
 *         SUBTRACTED - same rule as the RTL).
 *   c_*   the C '*' operator. With -march=rv32i GCC cannot emit 'mul', so
 *         it calls libgcc: __mulsi3 (32x32->32) or __muldi3 (64x64->64).
 *         Those loop only while the multiplier has set bits left, so their
 *         time depends on the operand values.
 * ==========================================================================*/
#ifndef MUL_SW_H
#define MUL_SW_H

#include <stdint.h>

typedef void (*mul_fn)(const uint32_t *a, const uint32_t *b, uint32_t *p);

/* hand-written shift-and-add, full 2W-bit product */
void sa_u8  (const uint32_t *a, const uint32_t *b, uint32_t *p);
void sa_s8  (const uint32_t *a, const uint32_t *b, uint32_t *p);
void sa_u16 (const uint32_t *a, const uint32_t *b, uint32_t *p);
void sa_s16 (const uint32_t *a, const uint32_t *b, uint32_t *p);
void sa_u32 (const uint32_t *a, const uint32_t *b, uint32_t *p);
void sa_s32 (const uint32_t *a, const uint32_t *b, uint32_t *p);
void sa_u64 (const uint32_t *a, const uint32_t *b, uint32_t *p);
void sa_s64 (const uint32_t *a, const uint32_t *b, uint32_t *p);
void sa_u128(const uint32_t *a, const uint32_t *b, uint32_t *p);
void sa_s128(const uint32_t *a, const uint32_t *b, uint32_t *p);

/* compiler '*' (libgcc), full 2W-bit product */
void c_u8  (const uint32_t *a, const uint32_t *b, uint32_t *p);
void c_s8  (const uint32_t *a, const uint32_t *b, uint32_t *p);
void c_u16 (const uint32_t *a, const uint32_t *b, uint32_t *p);
void c_s16 (const uint32_t *a, const uint32_t *b, uint32_t *p);
void c_u32 (const uint32_t *a, const uint32_t *b, uint32_t *p);
void c_s32 (const uint32_t *a, const uint32_t *b, uint32_t *p);
/* 64/128 bit: C has no 128/256-bit integer type on RV32, so a programmer
 * multiplies 32-bit words with '*' (each (uint64_t)x*y -> __muldi3) and adds
 * the partial products (schoolbook, N*N word products); signed operands are
 * corrected afterwards (subtract the other operand from the high half for
 * each negative operand). */
void c_u64 (const uint32_t *a, const uint32_t *b, uint32_t *p);
void c_s64 (const uint32_t *a, const uint32_t *b, uint32_t *p);
void c_u128(const uint32_t *a, const uint32_t *b, uint32_t *p);
void c_s128(const uint32_t *a, const uint32_t *b, uint32_t *p);

/* empty routine with the same signature: call + timer-read overhead */
void mul_nop(const uint32_t *a, const uint32_t *b, uint32_t *p);

#endif
