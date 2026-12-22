/* ============================================================================
 * mat_sw.c - software matrix multiplication (see mat_sw.h)
 * ----------------------------------------------------------------------------
 * Compiled with -march=rv32i: only basic integer instructions; every '*'
 * becomes a libgcc call (__mulsi3 / __muldi3). The build script checks the
 * disassembly for mul/div instructions and fails if it finds any.
 * ==========================================================================*/
#include "mat_sw.h"

#define NOINLINE __attribute__((noinline))

/* ---------------------------------------------------------------------------
 * Optimised, UNSIGNED elements.
 *   ET : element type (uint8_t / uint16_t)
 *   AT : accumulator / result type (uint32_t for W = 8, uint64_t for W = 16)
 * The product of two W-bit values (W <= 16) fits 32 bits, so it is formed by
 * the 32-bit '*' (__mulsi3) and only the running sum is widened. __mulsi3
 * loops once per bit of one operand; '*' commutes and GCC chose a[i][k] (the
 * row register) for that role here - see the report, Section 8.2.
 * ------------------------------------------------------------------------- */
#define MM_OPT_U(NAME, N, ET, AT)                                              \
NOINLINE void NAME(const void *va, const void *vb, void *vc)                   \
{                                                                              \
    const ET *a = (const ET *)va;                                              \
    const ET *b = (const ET *)vb;                                              \
    AT *c = (AT *)vc;                                                          \
    for (int i = 0; i < (N); i++) {                                            \
        uint32_t ar[(N)];                       /* row i of A in registers */  \
        _Pragma("GCC unroll 8")                                                \
        for (int k = 0; k < (N); k++) ar[k] = a[i * (N) + k];                  \
        for (int j = 0; j < (N); j++) {                                        \
            AT acc = 0;                                                        \
            _Pragma("GCC unroll 8")                                            \
            for (int k = 0; k < (N); k++)                                      \
                acc += (AT)(ar[k] * (uint32_t)b[k * (N) + j]);                 \
            c[i * (N) + j] = acc;                                              \
        }                                                                      \
    }                                                                          \
}

/* ---------------------------------------------------------------------------
 * Optimised, SIGNED elements: multiply magnitudes, apply the sign.
 *   |x| <= 2^(W-1), so __mulsi3 iterates at most W times (a negative value
 *   multiplied directly would be sign-extended to 32 bits: 32 iterations).
 *   s = 0 or all ones (product sign = sign(a) XOR sign(b)):
 *   (p ^ s) - s = p or -p, without a branch. |p| <= 2^(2W-2) <= 2^30 fits
 *   int32 before it is added to the accumulator (int32 for W = 8, int64 for
 *   W = 16).
 *   B's magnitudes and signs are computed once (N^2), A's once per row.
 * ------------------------------------------------------------------------- */
#define MM_OPT_S(NAME, N, ET, AT)                                              \
NOINLINE void NAME(const void *va, const void *vb, void *vc)                   \
{                                                                              \
    const ET *a = (const ET *)va;                                              \
    const ET *b = (const ET *)vb;                                              \
    AT *c = (AT *)vc;                                                          \
    uint32_t bm[(N) * (N)], bs[(N) * (N)];      /* |B| and sign masks      */  \
    for (int x = 0; x < (N) * (N); x++) {                                      \
        const int32_t v = b[x];                                                \
        const uint32_t s = (uint32_t)(v >> 31);                                \
        bm[x] = ((uint32_t)v ^ s) - s;                                         \
        bs[x] = s;                                                             \
    }                                                                          \
    for (int i = 0; i < (N); i++) {                                            \
        uint32_t am[(N)], as[(N)];              /* |row i of A|, signs     */  \
        _Pragma("GCC unroll 8")                                                \
        for (int k = 0; k < (N); k++) {                                        \
            const int32_t v = a[i * (N) + k];                                  \
            const uint32_t s = (uint32_t)(v >> 31);                            \
            am[k] = ((uint32_t)v ^ s) - s;                                     \
            as[k] = s;                                                         \
        }                                                                      \
        for (int j = 0; j < (N); j++) {                                        \
            AT acc = 0;                                                        \
            _Pragma("GCC unroll 8")                                            \
            for (int k = 0; k < (N); k++) {                                    \
                const uint32_t p = am[k] * bm[k * (N) + j];                    \
                const uint32_t s = as[k] ^ bs[k * (N) + j];                    \
                acc += (AT)(int32_t)((p ^ s) - s);                             \
            }                                                                  \
            c[i * (N) + j] = acc;                                              \
        }                                                                      \
    }                                                                          \
}

MM_OPT_U(mm_u8_3,  3, uint8_t,  uint32_t)
MM_OPT_S(mm_s8_3,  3, int8_t,   int32_t)
MM_OPT_U(mm_u16_3, 3, uint16_t, uint64_t)
MM_OPT_S(mm_s16_3, 3, int16_t,  int64_t)
MM_OPT_U(mm_u8_5,  5, uint8_t,  uint32_t)
MM_OPT_S(mm_s8_5,  5, int8_t,   int32_t)
MM_OPT_U(mm_u16_5, 5, uint16_t, uint64_t)
MM_OPT_S(mm_s16_5, 5, int16_t,  int64_t)
MM_OPT_U(mm_u8_7,  7, uint8_t,  uint32_t)
MM_OPT_S(mm_s8_7,  7, int8_t,   int32_t)
MM_OPT_U(mm_u16_7, 7, uint16_t, uint64_t)
MM_OPT_S(mm_s16_7, 7, int16_t,  int64_t)

/* ---------------------------------------------------------------------------
 * Straightforward: what a programmer writes first. Generic in n, 64-bit
 * product and sum (exact for every size, but each '*' is __muldi3).
 * ------------------------------------------------------------------------- */
#define MM_NAIVE(NAME, ET)                                                     \
NOINLINE void NAME(int n, const void *va, const void *vb, int64_t *c)          \
{                                                                              \
    const ET *a = (const ET *)va;                                              \
    const ET *b = (const ET *)vb;                                              \
    for (int i = 0; i < n; i++)                                                \
        for (int j = 0; j < n; j++) {                                          \
            int64_t acc = 0;                                                   \
            for (int k = 0; k < n; k++)                                        \
                acc += (int64_t)a[i * n + k] * (int64_t)b[k * n + j];          \
            c[i * n + j] = acc;                                                \
        }                                                                      \
}

MM_NAIVE(mmn_u8,  uint8_t)
MM_NAIVE(mmn_s8,  int8_t)
MM_NAIVE(mmn_u16, uint16_t)
MM_NAIVE(mmn_s16, int16_t)

NOINLINE void mm_nop(const void *a, const void *b, void *c)
{
    (void)a; (void)b; (void)c;
    __asm__ volatile ("");
}

NOINLINE void mmn_nop(int n, const void *a, const void *b, int64_t *c)
{
    (void)n; (void)a; (void)b; (void)c;
    __asm__ volatile ("");
}
