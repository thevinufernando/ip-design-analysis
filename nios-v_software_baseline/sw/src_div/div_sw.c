/* ============================================================================
 * div_sw.c - software dividers (see div_sw.h)
 * ----------------------------------------------------------------------------
 * Compiled with -march=rv32i: only basic integer instructions. The build
 * script checks the disassembly for mul/div/rem instructions and fails if it
 * finds any.
 * ==========================================================================*/
#include "div_sw.h"

#define NOINLINE __attribute__((noinline))
#define INLINE   static inline __attribute__((always_inline))

/* two's complement of an N-word value: invert, add 1 with carry */
INLINE void neg_words(uint32_t *v, const int N)
{
    uint32_t c = 1u;
#pragma GCC unroll 8
    for (int i = 0; i < N; i++) {
        const uint32_t x = ~v[i] + c;
        c &= (x == 0u);                    /* carry out only when ~v[i] was all ones */
        v[i] = x;
    }
}

void neg_words_n(uint32_t *v, int n) { neg_words(v, n); }

/* ===========================================================================
 * sd_* : restoring shift-and-subtract (software twin of seq_div_restoring)
 * ===========================================================================
 * Unsigned loop, W iterations:
 *     {r, q} <<= 1   (the dividend's next bit enters the remainder)
 *     if (r >= d) { r -= d; q |= 1; }      (trial subtraction, keep or restore)
 * d = 0 needs no special case: r >= 0 always holds, so every quotient bit is
 * 1 (q = all ones) and r ends as the dividend - exactly the RISC-V result.
 * Signed: |a|, |b| on W bits (MIN stays the pattern 2^(W-1), which is its
 * correct magnitude), unsigned loop, then q negated when the signs differ
 * and b != 0 (RISC-V wants q = -1 for b = 0), r negated when a < 0.
 * MIN / -1 then gives 2^(W-1) negated = MIN and r = 0, as required.
 * ------------------------------------------------------------------------- */

/* W <= 16: one 32-bit register holds the remainder (W + 1 bits at most) */
INLINE uint32_t sd_small(uint32_t a, uint32_t b, const int W, const int sgn)
{
    const uint32_t mask = (1u << W) - 1u;
    uint32_t sa = 0u, sb = 0u;
    a &= mask;
    b &= mask;
    if (sgn) {
        sa = a >> (W - 1);
        sb = b >> (W - 1);
        if (sa) a = (0u - a) & mask;
        if (sb) b = (0u - b) & mask;
    }
    uint32_t r = 0u, q = a;
    for (int i = 0; i < W; i++) {
        r = (r << 1) | (q >> (W - 1));
        q = (q << 1) & mask;
        if (r >= b) {
            r -= b;
            q |= 1u;
        }
    }
    if (sgn) {
        if ((sa ^ sb) && b != 0u) q = (0u - q) & mask;
        if (sa) r = (0u - r) & mask;
    }
    return (r << W) | q;
}

/* W = 32*N (32, 64, 128): the same loop on N-word values.
 *   r[0..N-1] remainder, plus the bit shifted out of its top ('top'): the
 *             W+1-bit remainder register of the hardware;
 *   q[0..N-1] dividend shifting out at the top, quotient bits entering at
 *             the bottom (one shared shift register, as in the RTL).
 * The trial subtraction t = r - d runs over the words with a borrow
 * (borrow = x < y, or x == y with an incoming borrow); r >= d when the
 * shifted-out bit is set or no borrow is left. Word loops are fully
 * unrolled ('#pragma GCC unroll', as for the multiplier) so the values stay
 * in registers and only the W-iteration bit loop remains. */
INLINE void sd_words(const uint32_t *a, const uint32_t *b, uint32_t *res,
                     const int N, const int sgn)
{
    uint32_t q[4], d[4], r[4], t[4];
    uint32_t sa = 0u, sb = 0u, dz = 1u;

#pragma GCC unroll 8
    for (int i = 0; i < N; i++) { q[i] = a[i]; d[i] = b[i]; r[i] = 0u; dz &= (b[i] == 0u); }
    if (sgn) {
        sa = a[N - 1] >> 31;
        sb = b[N - 1] >> 31;
        if (sa) neg_words(q, N);
        if (sb) neg_words(d, N);
    }

    for (int bit = 0; bit < 32 * N; bit++) {
        const uint32_t top = r[N - 1] >> 31;
#pragma GCC unroll 8
        for (int i = N - 1; i > 0; i--) r[i] = (r[i] << 1) | (r[i - 1] >> 31);
        r[0] = (r[0] << 1) | (q[N - 1] >> 31);
#pragma GCC unroll 8
        for (int i = N - 1; i > 0; i--) q[i] = (q[i] << 1) | (q[i - 1] >> 31);
        q[0] <<= 1;

        uint32_t borrow = 0u;
#pragma GCC unroll 8
        for (int i = 0; i < N; i++) {
            const uint32_t x = r[i], y = d[i];
            t[i] = x - y - borrow;
            borrow = (x < y) | ((x == y) & borrow);
        }
        if (top | (borrow ^ 1u)) {              /* r >= d: keep the difference */
#pragma GCC unroll 8
            for (int i = 0; i < N; i++) r[i] = t[i];
            q[0] |= 1u;
        }
    }

    if (sgn) {
        if ((sa ^ sb) && !dz) neg_words(q, N);
        if (sa) neg_words(r, N);
    }
#pragma GCC unroll 8
    for (int i = 0; i < N; i++) { res[i] = q[i]; res[N + i] = r[i]; }
}

NOINLINE void sd_u8  (const uint32_t *a, const uint32_t *b, uint32_t *res) { res[0] = sd_small(a[0], b[0], 8, 0); }
NOINLINE void sd_s8  (const uint32_t *a, const uint32_t *b, uint32_t *res) { res[0] = sd_small(a[0], b[0], 8, 1); }
NOINLINE void sd_u16 (const uint32_t *a, const uint32_t *b, uint32_t *res) { res[0] = sd_small(a[0], b[0], 16, 0); }
NOINLINE void sd_s16 (const uint32_t *a, const uint32_t *b, uint32_t *res) { res[0] = sd_small(a[0], b[0], 16, 1); }
NOINLINE void sd_u32 (const uint32_t *a, const uint32_t *b, uint32_t *res) { sd_words(a, b, res, 1, 0); }
NOINLINE void sd_s32 (const uint32_t *a, const uint32_t *b, uint32_t *res) { sd_words(a, b, res, 1, 1); }
NOINLINE void sd_u64 (const uint32_t *a, const uint32_t *b, uint32_t *res) { sd_words(a, b, res, 2, 0); }
NOINLINE void sd_s64 (const uint32_t *a, const uint32_t *b, uint32_t *res) { sd_words(a, b, res, 2, 1); }
NOINLINE void sd_u128(const uint32_t *a, const uint32_t *b, uint32_t *res) { sd_words(a, b, res, 4, 0); }
NOINLINE void sd_s128(const uint32_t *a, const uint32_t *b, uint32_t *res) { sd_words(a, b, res, 4, 1); }

/* ===========================================================================
 * c_* : C '/' and '%' - what a programmer writes (plus the RISC-V special
 * cases, which C leaves undefined). Both operators are used, as the result
 * needs q and r; GCC calls two libgcc routines (division and modulo).
 * 8/16 bit: operands promote to int, so MIN / -1 is not an overflow there
 * (-128 / -1 = 128, truncated back to int8 = -128 = MIN; remainder 0).
 * ===========================================================================*/
NOINLINE void c_u8(const uint32_t *a, const uint32_t *b, uint32_t *res)
{
    const uint8_t x = (uint8_t)a[0], y = (uint8_t)b[0];
    uint8_t q, r;
    if (y == 0) { q = 0xFFu; r = x; }
    else        { q = x / y; r = x % y; }
    res[0] = ((uint32_t)r << 8) | q;
}
NOINLINE void c_s8(const uint32_t *a, const uint32_t *b, uint32_t *res)
{
    const int8_t x = (int8_t)a[0], y = (int8_t)b[0];
    int8_t q, r;
    if (y == 0) { q = -1; r = x; }
    else        { q = (int8_t)(x / y); r = (int8_t)(x % y); }
    res[0] = ((uint32_t)(uint8_t)r << 8) | (uint8_t)q;
}
NOINLINE void c_u16(const uint32_t *a, const uint32_t *b, uint32_t *res)
{
    const uint16_t x = (uint16_t)a[0], y = (uint16_t)b[0];
    uint16_t q, r;
    if (y == 0) { q = 0xFFFFu; r = x; }
    else        { q = x / y; r = x % y; }
    res[0] = ((uint32_t)r << 16) | q;
}
NOINLINE void c_s16(const uint32_t *a, const uint32_t *b, uint32_t *res)
{
    const int16_t x = (int16_t)a[0], y = (int16_t)b[0];
    int16_t q, r;
    if (y == 0) { q = -1; r = x; }
    else        { q = (int16_t)(x / y); r = (int16_t)(x % y); }
    res[0] = ((uint32_t)(uint16_t)r << 16) | (uint16_t)q;
}
NOINLINE void c_u32(const uint32_t *a, const uint32_t *b, uint32_t *res)
{
    const uint32_t x = a[0], y = b[0];
    if (y == 0) { res[0] = 0xFFFFFFFFu; res[1] = x; return; }
    res[0] = x / y;                                   /* __udivsi3 */
    res[1] = x % y;                                   /* __umodsi3 */
}
NOINLINE void c_s32(const uint32_t *a, const uint32_t *b, uint32_t *res)
{
    const int32_t x = (int32_t)a[0], y = (int32_t)b[0];
    int32_t q, r;
    if (y == 0)                          { q = -1; r = x; }
    else if (x == INT32_MIN && y == -1)  { q = INT32_MIN; r = 0; }
    else                                 { q = x / y; r = x % y; }   /* __divsi3, __modsi3 */
    res[0] = (uint32_t)q;
    res[1] = (uint32_t)r;
}
NOINLINE void c_u64(const uint32_t *a, const uint32_t *b, uint32_t *res)
{
    const uint64_t x = ((uint64_t)a[1] << 32) | a[0];
    const uint64_t y = ((uint64_t)b[1] << 32) | b[0];
    uint64_t q, r;
    if (y == 0) { q = ~0ull; r = x; }
    else        { q = x / y; r = x % y; }             /* __udivdi3, __umoddi3 */
    res[0] = (uint32_t)q; res[1] = (uint32_t)(q >> 32);
    res[2] = (uint32_t)r; res[3] = (uint32_t)(r >> 32);
}
NOINLINE void c_s64(const uint32_t *a, const uint32_t *b, uint32_t *res)
{
    const int64_t x = (int64_t)(((uint64_t)a[1] << 32) | a[0]);
    const int64_t y = (int64_t)(((uint64_t)b[1] << 32) | b[0]);
    int64_t q, r;
    if (y == 0)                          { q = -1; r = x; }
    else if (x == INT64_MIN && y == -1)  { q = INT64_MIN; r = 0; }
    else                                 { q = x / y; r = x % y; }   /* __divdi3, __moddi3 */
    res[0] = (uint32_t)q; res[1] = (uint32_t)((uint64_t)q >> 32);
    res[2] = (uint32_t)r; res[3] = (uint32_t)((uint64_t)r >> 32);
}

/* ---------------------------------------------------------------------------
 * 128 bit: Knuth's algorithm D (TAOCP vol. 2, 4.3.1; the form of Hacker's
 * Delight 'divmnu') on 32-bit digits - schoolbook long division where each
 * quotient digit is estimated from the top two dividend digits divided by
 * the top divisor digit (one uint64_t '/', i.e. __udivdi3), corrected at most
 * twice, then q_hat * divisor is subtracted (uint64_t '*', i.e. __muldi3).
 * Normalisation first shifts the divisor so its top digit has its MSB set,
 * which makes the estimate at most 2 too large.
 *   u[0..m-1] / v[0..n-1] -> q[0..m-n], r[0..n-1]; v[n-1] != 0, m >= n.
 * ------------------------------------------------------------------------- */
static void knuth_d(uint32_t *q, uint32_t *r, const uint32_t *u, const uint32_t *v, int m, int n)
{
    const uint64_t B = 1ull << 32;
    uint32_t un[5], vn[4];

    if (n == 1) {                                     /* single-digit divisor */
        uint64_t k = 0;
        for (int j = m - 1; j >= 0; j--) {
            const uint64_t t = (k << 32) | u[j];
            q[j] = (uint32_t)(t / v[0]);
            k = t % v[0];
        }
        r[0] = (uint32_t)k;
        return;
    }

    const int s = __builtin_clz(v[n - 1]);            /* 0..31 (v[n-1] != 0) */
    for (int i = n - 1; i > 0; i--)
        vn[i] = (v[i] << s) | (uint32_t)((uint64_t)v[i - 1] >> (32 - s));
    vn[0] = v[0] << s;
    un[m] = (uint32_t)((uint64_t)u[m - 1] >> (32 - s));
    for (int i = m - 1; i > 0; i--)
        un[i] = (u[i] << s) | (uint32_t)((uint64_t)u[i - 1] >> (32 - s));
    un[0] = u[0] << s;

    for (int j = m - n; j >= 0; j--) {
        const uint64_t num = ((uint64_t)un[j + n] << 32) | un[j + n - 1];
        uint64_t qhat = num / vn[n - 1];
        uint64_t rhat = num - qhat * vn[n - 1];
        while (qhat >= B || qhat * vn[n - 2] > ((rhat << 32) | un[j + n - 2])) {
            qhat--;
            rhat += vn[n - 1];
            if (rhat >= B) break;
        }
        int64_t k = 0, t;
        for (int i = 0; i < n; i++) {                 /* un[j..j+n] -= qhat * vn */
            const uint64_t p = qhat * vn[i];
            t = (int64_t)un[i + j] - k - (int64_t)(p & 0xFFFFFFFFu);
            un[i + j] = (uint32_t)t;
            k = (int64_t)(p >> 32) - (t >> 32);
        }
        t = (int64_t)un[j + n] - k;
        un[j + n] = (uint32_t)t;
        q[j] = (uint32_t)qhat;
        if (t < 0) {                                  /* estimate was 1 too large: add back */
            q[j]--;
            uint64_t c = 0;
            for (int i = 0; i < n; i++) {
                const uint64_t x = (uint64_t)un[i + j] + vn[i] + c;
                un[i + j] = (uint32_t)x;
                c = x >> 32;
            }
            un[j + n] += (uint32_t)c;
        }
    }
    for (int i = 0; i < n - 1; i++)                   /* un-normalise the remainder */
        r[i] = (un[i] >> s) | (uint32_t)((uint64_t)un[i + 1] << (32 - s));
    r[n - 1] = un[n - 1] >> s;
}

INLINE void c_words128(const uint32_t *a, const uint32_t *b, uint32_t *res, const int sgn)
{
    uint32_t u[4], v[4], q[4] = {0, 0, 0, 0}, r[4] = {0, 0, 0, 0};
    uint32_t sa = 0u, sb = 0u;
    for (int i = 0; i < 4; i++) { u[i] = a[i]; v[i] = b[i]; }
    if (sgn) {                                        /* sign-magnitude, as for the hardware */
        sa = a[3] >> 31;
        sb = b[3] >> 31;
        if (sa) neg_words_n(u, 4);
        if (sb) neg_words_n(v, 4);
    }
    int n = 4;
    while (n > 0 && v[n - 1] == 0u) n--;
    if (n == 0) {                                     /* b = 0: q = all ones, r = a */
        for (int i = 0; i < 4; i++) { res[i] = 0xFFFFFFFFu; res[4 + i] = a[i]; }
        return;
    }
    knuth_d(q, r, u, v, 4, n);
    if (sgn) {
        if (sa ^ sb) neg_words_n(q, 4);
        if (sa) neg_words_n(r, 4);
    }
    for (int i = 0; i < 4; i++) { res[i] = q[i]; res[4 + i] = r[i]; }
}

NOINLINE void c_u128(const uint32_t *a, const uint32_t *b, uint32_t *res) { c_words128(a, b, res, 0); }
NOINLINE void c_s128(const uint32_t *a, const uint32_t *b, uint32_t *res) { c_words128(a, b, res, 1); }

NOINLINE void div_nop(const uint32_t *a, const uint32_t *b, uint32_t *res)
{
    (void)a; (void)b; (void)res;
    __asm__ volatile ("");
}
