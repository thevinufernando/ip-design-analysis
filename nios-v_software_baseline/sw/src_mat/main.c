/* ============================================================================
 * main.c - software matrix-multiplication benchmark on Nios V/m
 * ----------------------------------------------------------------------------
 * Same method as the multiplication and division benchmarks: for every
 * routine of mat_sw.h and every test matrix pair
 *     t0 = cycle counter; fn(A, B, C); t1 = cycle counter
 * with interrupts disabled around the call, one line over the JTAG UART. The
 * host (scripts/run_sw.py --bench mat) checks every element of C against
 * Python's exact integers and subtracts the calibration (the same
 * measurement around an empty routine of the same signature).
 *
 * Matrices per routine (reproducible seed per N / W / sign, so the optimised
 * and the straightforward routine see the same operands):
 *   NCORNER corner pairs: 0 x random, I x random, MAX x MAX, MIN x MIN,
 *   all-ones (-1) x all-ones, MIN x MAX;
 *   NRAND random pairs: every element uniform W bits or (p = 1/2) shortened to
 *   a random bit length and (p = 1/2, signed) negated - the hardware bench's
 *   distribution (common/host/bench_matmul.py).
 *
 * Output lines (comma separated, hex without 0x, MS digit first):
 *   BEGIN,MAT,1
 *   CAL,<opt raw cycles>,<naive raw cycles>               (NCAL lines)
 *   R,<name>,<N>,<W>,<signed>,<idx>,<A>,<B>,<C>,<raw cycles>
 *   DONE,<number of R lines>
 * <A>,<B>: the N*N elements row-major, W/4 hex digits each;
 * <C>   : the N*N results row-major, 9 hex digits each (low 36 bits, two's
 *         complement; CW <= 35).
 * ==========================================================================*/
#include <stdint.h>
#include "system.h"
#include "sys/alt_irq.h"
#include "sys/alt_stdio.h"
#include "mat_sw.h"

#define NCAL    16
#define NCORNER 6
#define NRAND   10

typedef struct {
    const char *name;
    mm_fn       fn;        /* optimised routine, or NULL                   */
    mmn_fn      fnn;       /* straightforward routine, or NULL             */
    int         n, w, sgn;
} bench_t;

static const bench_t benches[] = {
    { "mm_u8_3",  mm_u8_3,  0, 3,  8, 0 }, { "mm_s8_3",  mm_s8_3,  0, 3,  8, 1 },
    { "mm_u16_3", mm_u16_3, 0, 3, 16, 0 }, { "mm_s16_3", mm_s16_3, 0, 3, 16, 1 },
    { "mm_u8_5",  mm_u8_5,  0, 5,  8, 0 }, { "mm_s8_5",  mm_s8_5,  0, 5,  8, 1 },
    { "mm_u16_5", mm_u16_5, 0, 5, 16, 0 }, { "mm_s16_5", mm_s16_5, 0, 5, 16, 1 },
    { "mm_u8_7",  mm_u8_7,  0, 7,  8, 0 }, { "mm_s8_7",  mm_s8_7,  0, 7,  8, 1 },
    { "mm_u16_7", mm_u16_7, 0, 7, 16, 0 }, { "mm_s16_7", mm_s16_7, 0, 7, 16, 1 },
    { "mmn_u8_3",  0, mmn_u8,  3,  8, 0 }, { "mmn_s8_3",  0, mmn_s8,  3,  8, 1 },
    { "mmn_u16_3", 0, mmn_u16, 3, 16, 0 }, { "mmn_s16_3", 0, mmn_s16, 3, 16, 1 },
    { "mmn_u8_5",  0, mmn_u8,  5,  8, 0 }, { "mmn_s8_5",  0, mmn_s8,  5,  8, 1 },
    { "mmn_u16_5", 0, mmn_u16, 5, 16, 0 }, { "mmn_s16_5", 0, mmn_s16, 5, 16, 1 },
    { "mmn_u8_7",  0, mmn_u8,  7,  8, 0 }, { "mmn_s8_7",  0, mmn_s8,  7,  8, 1 },
    { "mmn_u16_7", 0, mmn_u16, 7, 16, 0 }, { "mmn_s16_7", 0, mmn_s16, 7, 16, 1 },
};

static inline uint32_t read_cycles(void)
{
    return *(volatile uint32_t *)CYCLES_BASE;
}

/* ---- output helpers ------------------------------------------------------ */
static void put_hex(uint64_t v, int digits)
{
    static const char hex[] = "0123456789abcdef";
    for (int d = digits - 1; d >= 0; d--)
        alt_putchar(hex[(v >> (4 * d)) & 0xF]);
}
static void put_dec(uint32_t x)
{
    char buf[11]; int n = 0;
    do { buf[n++] = (char)('0' + x % 10u); x /= 10u; } while (x);
    while (n) alt_putchar(buf[--n]);
}

/* ---- operands --------------------------------------------------------- */
static uint32_t rng = 0x2545F491u;
static uint32_t xorshift32(void)
{
    rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5;
    return rng;
}

/* elements are kept as W-bit patterns in uint32_t, converted to the routine's
 * element type just before the call */
static uint32_t rand_elem(int w, int sgn)
{
    const uint32_t mask = (1u << w) - 1u;
    uint32_t x = xorshift32() & mask;
    if (xorshift32() & 1u) {
        x >>= (xorshift32() % (uint32_t)w);
        if (sgn && (xorshift32() & 1u)) x = (0u - x) & mask;
    }
    return x;
}

static void make_pair(uint32_t *A, uint32_t *B, int n, int w, int sgn, int idx)
{
    const uint32_t mask = (1u << w) - 1u;
    const uint32_t mn = 1u << (w - 1), mx = mn - 1u;
    for (int x = 0; x < n * n; x++) {
        const int diag = (x / n) == (x % n);
        uint32_t a, b;
        switch (idx) {
        case 0:  a = 0;            b = rand_elem(w, sgn); break;   /* 0 x random   */
        case 1:  a = diag;         b = rand_elem(w, sgn); break;   /* I x random   */
        case 2:  a = mx;           b = mx;                break;   /* MAX x MAX    */
        case 3:  a = mn;           b = mn;                break;   /* MIN x MIN    */
        case 4:  a = mask;         b = mask;              break;   /* -1 x -1      */
        case 5:  a = mn;           b = mx;                break;   /* MIN x MAX    */
        default: a = rand_elem(w, sgn); b = rand_elem(w, sgn);
        }
        A[x] = a;
        B[x] = b;
    }
}

/* ---- one timed call --------------------------------------------------- */
static uint8_t  a8[49], b8[49];
static uint16_t a16[49], b16[49];
static int64_t  c64[49];
static uint32_t c32[49];

static uint32_t timed_opt(mm_fn fn, const void *a, const void *b, void *c)
{
    alt_irq_context ctx = alt_irq_disable_all();
    uint32_t t0 = read_cycles();
    fn(a, b, c);
    uint32_t t1 = read_cycles();
    alt_irq_enable_all(ctx);
    return t1 - t0;
}

static uint32_t timed_naive(mmn_fn fn, int n, const void *a, const void *b, int64_t *c)
{
    alt_irq_context ctx = alt_irq_disable_all();
    uint32_t t0 = read_cycles();
    fn(n, a, b, c);
    uint32_t t1 = read_cycles();
    alt_irq_enable_all(ctx);
    return t1 - t0;
}

int main(void)
{
    uint32_t A[49], B[49];
    uint32_t count = 0;

    alt_putstr("\nBEGIN,MAT,1\n");

    for (int i = 0; i < NCAL; i++) {
        alt_putstr("CAL,");
        put_dec(timed_opt(mm_nop, a8, b8, c32));
        alt_putchar(',');
        put_dec(timed_naive(mmn_nop, 3, a8, b8, c64));
        alt_putchar('\n');
    }

    for (unsigned k = 0; k < sizeof benches / sizeof benches[0]; k++) {
        const bench_t *t = &benches[k];
        const int nn = t->n * t->n;
        /* same seed for mm_* and mmn_* of one (N, W, sign): k % 12 */
        rng = 0x2545F491u + 977u * (k % 12u);
        for (int idx = 0; idx < NCORNER + NRAND; idx++) {
            make_pair(A, B, t->n, t->w, t->sgn, idx);
            for (int x = 0; x < nn; x++) {
                a8[x] = (uint8_t)A[x];  b8[x] = (uint8_t)B[x];
                a16[x] = (uint16_t)A[x]; b16[x] = (uint16_t)B[x];
                c64[x] = (int64_t)0x5A5A5A5A5A5A5A5Aull;   /* catch missing writes */
                c32[x] = 0x5A5A5A5Au;
            }
            const void *pa = (t->w == 8) ? (const void *)a8 : (const void *)a16;
            const void *pb = (t->w == 8) ? (const void *)b8 : (const void *)b16;
            uint32_t cyc;
            if (t->fn) cyc = timed_opt(t->fn, pa, pb, (t->w == 8) ? (void *)c32 : (void *)c64);
            else       cyc = timed_naive(t->fnn, t->n, pa, pb, c64);

            alt_putstr("R,");
            alt_putstr(t->name);          alt_putchar(',');
            put_dec((uint32_t)t->n);      alt_putchar(',');
            put_dec((uint32_t)t->w);      alt_putchar(',');
            put_dec((uint32_t)t->sgn);    alt_putchar(',');
            put_dec((uint32_t)idx);       alt_putchar(',');
            for (int x = 0; x < nn; x++) put_hex(A[x], t->w / 4);
            alt_putchar(',');
            for (int x = 0; x < nn; x++) put_hex(B[x], t->w / 4);
            alt_putchar(',');
            for (int x = 0; x < nn; x++) {
                uint64_t v;
                if (t->fn && t->w == 8)   /* 32-bit results: sign-extend if signed */
                    v = t->sgn ? (uint64_t)(int64_t)(int32_t)c32[x] : (uint64_t)c32[x];
                else
                    v = (uint64_t)c64[x];
                put_hex(v, 9);
            }
            alt_putchar(',');
            put_dec(cyc);                 alt_putchar('\n');
            count++;
        }
    }

    alt_putstr("DONE,");
    put_dec(count);
    alt_putchar('\n');
    for (;;) { }
    return 0;
}
