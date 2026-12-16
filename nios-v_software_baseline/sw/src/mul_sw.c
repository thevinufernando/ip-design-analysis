/* ============================================================================
 * mul_sw.c - software multipliers (see mul_sw.h)
 * ----------------------------------------------------------------------------
 * Compiled with -march=rv32i: only basic integer instructions (add, sub,
 * shifts, logic, branches, loads/stores). The build script checks the
 * disassembly for mul/mulh/div instructions and fails if it finds any.
 * ==========================================================================*/
#include "mul_sw.h"

#define NOINLINE __attribute__((noinline))
#define INLINE   static inline __attribute__((always_inline))

/* ---------------------------------------------------------------------------
 * W <= 16: one 32-bit register is wide enough for the accumulator.
 * Same algorithm as the single-adder sequential multiplier (seq_mult_v2):
 *   hi : accumulator, W+1 bits (holds the adder's carry / sign)
 *   lo : multiplier; each step its LSB decides the add, then {hi,lo} shifts
 *        right by one, so the product's low half fills lo from the top.
 * Signed: multiplicand sign-extended, last partial product subtracted,
 * arithmetic shift of hi.
 * ------------------------------------------------------------------------- */
INLINE uint32_t sa_small(uint32_t a, uint32_t b, const int W, const int sgn)
{
    const uint32_t mask = (1u << W) - 1u;
    int32_t  A  = sgn ? ((int32_t)(a << (32 - W)) >> (32 - W)) : (int32_t)(a & mask);
    int32_t  hi = 0;
    uint32_t lo = b & mask;

    for (int bit = 0; bit < W; bit++) {
        if (lo & 1u)
            hi += (sgn && bit == W - 1) ? -A : A;
        lo  = (lo >> 1) | ((uint32_t)(hi & 1) << (W - 1));
        hi >>= 1;                                  /* arithmetic shift */
    }
    return (((uint32_t)hi << W) | lo) & ((W == 16) ? 0xFFFFFFFFu : ((1u << (2 * W)) - 1u));
}

/* ---------------------------------------------------------------------------
 * W = 32*N (32, 64, 128): multi-word version of the same algorithm.
 *   hi[0..N-1] accumulator words, hi[N] = extension word (carry for unsigned,
 *              sign for signed) -> the W+1-bit adder of the hardware.
 *   lo[0..N-1] multiplier words, shifted right with the accumulator.
 * Add with carry is built from basic instructions: s = x + y; carry = s < y.
 * Subtract = add the inverted multiplicand + 1 (the RTL's x + ~y + 1).
 * N is a compile-time constant in every caller and every word loop carries
 * '#pragma GCC unroll': fully unrolled, the hi/lo words live in registers and
 * only the W-iteration bit loop remains. (Without the pragma GCC -O2 kept the
 * N = 4 case as loops over stack arrays: 128-bit took ~2x longer.)
 * ------------------------------------------------------------------------- */
INLINE void sa_words(const uint32_t *a, const uint32_t *b, uint32_t *p,
                     const int N, const int sgn)
{
    uint32_t hi[5], lo[4];
    const uint32_t ax = sgn ? (uint32_t)((int32_t)a[N - 1] >> 31) : 0u;

#pragma GCC unroll 8
    for (int i = 0; i < N; i++) { hi[i] = 0; lo[i] = b[i]; }
    hi[N] = 0;

    for (int bit = 0; bit < 32 * N; bit++) {
        if (lo[0] & 1u) {
            const uint32_t m = (sgn && bit == 32 * N - 1) ? 0xFFFFFFFFu : 0u; /* subtract? */
            uint32_t c = m & 1u;                                     /* +1 when subtracting */
#pragma GCC unroll 8
            for (int i = 0; i < N; i++) {
                const uint32_t x = a[i] ^ m;
                uint32_t s  = hi[i] + x;
                uint32_t c1 = s < x;
                s  += c;
                c1 |= s < c;
                hi[i] = s;
                c = c1;
            }
            hi[N] = hi[N] + (ax ^ m) + c;
        }
#pragma GCC unroll 8
        for (int i = 0; i < N - 1; i++)
            lo[i] = (lo[i] >> 1) | (lo[i + 1] << 31);
        lo[N - 1] = (lo[N - 1] >> 1) | (hi[0] << 31);
#pragma GCC unroll 8
        for (int i = 0; i < N; i++)
            hi[i] = (hi[i] >> 1) | (hi[i + 1] << 31);
        hi[N] = (uint32_t)((int32_t)hi[N] >> 1);                 /* arithmetic shift */
    }
#pragma GCC unroll 8
    for (int i = 0; i < N; i++) { p[i] = lo[i]; p[N + i] = hi[i]; }
}

NOINLINE void sa_u8  (const uint32_t *a, const uint32_t *b, uint32_t *p) { p[0] = sa_small(a[0], b[0], 8, 0); }
NOINLINE void sa_s8  (const uint32_t *a, const uint32_t *b, uint32_t *p) { p[0] = sa_small(a[0], b[0], 8, 1); }
NOINLINE void sa_u16 (const uint32_t *a, const uint32_t *b, uint32_t *p) { p[0] = sa_small(a[0], b[0], 16, 0); }
NOINLINE void sa_s16 (const uint32_t *a, const uint32_t *b, uint32_t *p) { p[0] = sa_small(a[0], b[0], 16, 1); }
NOINLINE void sa_u32 (const uint32_t *a, const uint32_t *b, uint32_t *p) { sa_words(a, b, p, 1, 0); }
NOINLINE void sa_s32 (const uint32_t *a, const uint32_t *b, uint32_t *p) { sa_words(a, b, p, 1, 1); }
NOINLINE void sa_u64 (const uint32_t *a, const uint32_t *b, uint32_t *p) { sa_words(a, b, p, 2, 0); }
NOINLINE void sa_s64 (const uint32_t *a, const uint32_t *b, uint32_t *p) { sa_words(a, b, p, 2, 1); }
NOINLINE void sa_u128(const uint32_t *a, const uint32_t *b, uint32_t *p) { sa_words(a, b, p, 4, 0); }
NOINLINE void sa_s128(const uint32_t *a, const uint32_t *b, uint32_t *p) { sa_words(a, b, p, 4, 1); }

/* ---------------------------------------------------------------------------
 * C '*' - what a programmer writes. The casts give the full 2W-bit product.
 * 8/16 bit: operands promote to int -> __mulsi3 (32x32 -> low 32).
 * 32 bit  : widened to 64 bit      -> __muldi3 (64x64 -> low 64).
 * 64/128  : see c_words below.
 * ------------------------------------------------------------------------- */
NOINLINE void c_u8 (const uint32_t *a, const uint32_t *b, uint32_t *p) { p[0] = (uint16_t)((uint8_t)a[0] * (uint8_t)b[0]); }
NOINLINE void c_s8 (const uint32_t *a, const uint32_t *b, uint32_t *p) { p[0] = (uint16_t)((int8_t)a[0] * (int8_t)b[0]); }
NOINLINE void c_u16(const uint32_t *a, const uint32_t *b, uint32_t *p) { p[0] = (uint32_t)(uint16_t)a[0] * (uint16_t)b[0]; }
NOINLINE void c_s16(const uint32_t *a, const uint32_t *b, uint32_t *p) { p[0] = (uint32_t)((int32_t)(int16_t)a[0] * (int16_t)b[0]); }
NOINLINE void c_u32(const uint32_t *a, const uint32_t *b, uint32_t *p)
{
    uint64_t r = (uint64_t)a[0] * b[0];
    p[0] = (uint32_t)r; p[1] = (uint32_t)(r >> 32);
}
NOINLINE void c_s32(const uint32_t *a, const uint32_t *b, uint32_t *p)
{
    int64_t r = (int64_t)(int32_t)a[0] * (int32_t)b[0];
    p[0] = (uint32_t)r; p[1] = (uint32_t)((uint64_t)r >> 32);
}
/* ---------------------------------------------------------------------------
 * W = 32*N (64, 128) with C '*': schoolbook on 32-bit words.
 *   acc += (uint64_t)a[i] * b[j]   at word i+j   (N*N calls of __muldi3)
 * Signed (two's complement): the unsigned product of the bit patterns is
 *   ua*ub = a*b + 2^W * (a<0 ? ub : 0) + 2^W * (b<0 ? ua : 0)   (mod 2^2W)
 * so the operand of the other side is subtracted from the high half for each
 * negative operand.
 * ------------------------------------------------------------------------- */
INLINE void c_words(const uint32_t *a, const uint32_t *b, uint32_t *p,
                    const int N, const int sgn)
{
    uint32_t acc[8];
#pragma GCC unroll 8
    for (int i = 0; i < 2 * N; i++) acc[i] = 0;
#pragma GCC unroll 8
    for (int i = 0; i < N; i++) {
        uint32_t carry = 0;
#pragma GCC unroll 8
        for (int j = 0; j < N; j++) {
            uint64_t t = (uint64_t)a[i] * b[j] + acc[i + j] + carry;
            acc[i + j] = (uint32_t)t;
            carry = (uint32_t)(t >> 32);
        }
        acc[i + N] = carry;
    }
    if (sgn) {
        for (int k = 0; k < 2; k++) {
            const uint32_t *neg = k ? b : a, *oth = k ? a : b;
            if (neg[N - 1] >> 31) {                 /* acc[N..2N-1] -= oth */
                uint32_t borrow = 0;
#pragma GCC unroll 8
                for (int i = 0; i < N; i++) {
                    uint32_t x = acc[N + i], y = oth[i];
                    uint32_t d = x - y - borrow;
                    borrow = (x < y) | ((x == y) & borrow);
                    acc[N + i] = d;
                }
            }
        }
    }
#pragma GCC unroll 8
    for (int i = 0; i < 2 * N; i++) p[i] = acc[i];
}

NOINLINE void c_u64 (const uint32_t *a, const uint32_t *b, uint32_t *p) { c_words(a, b, p, 2, 0); }
NOINLINE void c_s64 (const uint32_t *a, const uint32_t *b, uint32_t *p) { c_words(a, b, p, 2, 1); }
NOINLINE void c_u128(const uint32_t *a, const uint32_t *b, uint32_t *p) { c_words(a, b, p, 4, 0); }
NOINLINE void c_s128(const uint32_t *a, const uint32_t *b, uint32_t *p) { c_words(a, b, p, 4, 1); }

NOINLINE void mul_nop(const uint32_t *a, const uint32_t *b, uint32_t *p)
{
    (void)a; (void)b; (void)p;
    __asm__ volatile ("");
}
