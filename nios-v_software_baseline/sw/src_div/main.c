/* ============================================================================
 * main.c - software division benchmark on Nios V/m (divider stage)
 * ----------------------------------------------------------------------------
 * Same method as the multiplication benchmark (sw/src/main.c):
 * for every routine of div_sw.h and every test vector
 *     t0 = cycle counter; fn(a, b, res); t1 = cycle counter
 * with interrupts disabled around the call, one line over the JTAG UART.
 * The host (scripts/run_sw.py --bench div) checks every quotient/remainder
 * against Python's exact integers (RISC-V rules) and subtracts the
 * calibration (the same measurement around an empty routine).
 *
 * Operands (per routine, reproducible seed):
 *   NCORNER corner pairs (zero divisor, one, all ones, MIN, MAX, MIN / -1,
 *   alternating patterns) and NRAND random pairs. Uniform random operands
 *   would almost always give a quotient of 0 or 1, so - as on the hardware
 *   bench (common/host/bench.py rand_pair) - each operand is, with
 *   probability 1/2, shortened to a random number of significant bits (and
 *   negated with probability 1/2 when signed). The software routines' time
 *   depends on the operand sizes; the hardware dividers' (except the
 *   multiplicative ones) does not.
 *
 * Output lines (comma separated, hex without 0x, MS digit first):
 *   BEGIN,DIV,1
 *   CAL,<raw cycles>                                    (NCAL lines)
 *   R,<name>,<W>,<signed>,<idx>,<a>,<b>,<{r,q}>,<raw cycles>
 *   DONE,<number of R lines>
 * <a>,<b> have W/4 digits, {r,q} has 2W/4 digits (remainder in the high half).
 * ==========================================================================*/
#include <stdint.h>
#include "system.h"
#include "sys/alt_irq.h"
#include "sys/alt_stdio.h"
#include "div_sw.h"

#define NCAL    16      /* calibration measurements                         */
#define NCORNER 16      /* corner pairs per routine                         */
#define NRAND   48      /* random pairs per routine                         */

typedef struct {
    const char *name;
    div_fn      fn;
    int         w;        /* operand width (dividend = divisor width)       */
    int         sgn;      /* 1 = signed operands                            */
} bench_t;

static const bench_t benches[] = {
    { "sd_u8",   sd_u8,    8, 0 }, { "sd_s8",   sd_s8,    8, 1 },
    { "sd_u16",  sd_u16,  16, 0 }, { "sd_s16",  sd_s16,  16, 1 },
    { "sd_u32",  sd_u32,  32, 0 }, { "sd_s32",  sd_s32,  32, 1 },
    { "sd_u64",  sd_u64,  64, 0 }, { "sd_s64",  sd_s64,  64, 1 },
    { "sd_u128", sd_u128,128, 0 }, { "sd_s128", sd_s128,128, 1 },
    { "c_u8",    c_u8,     8, 0 }, { "c_s8",    c_s8,     8, 1 },
    { "c_u16",   c_u16,   16, 0 }, { "c_s16",   c_s16,   16, 1 },
    { "c_u32",   c_u32,   32, 0 }, { "c_s32",   c_s32,   32, 1 },
    { "c_u64",   c_u64,   64, 0 }, { "c_s64",   c_s64,   64, 1 },
    { "c_u128",  c_u128, 128, 0 }, { "c_s128",  c_s128, 128, 1 },
};

static inline uint32_t read_cycles(void)
{
    return *(volatile uint32_t *)CYCLES_BASE;
}

/* ---- tiny output helpers (no printf) ----------------------------------- */
static void put_hex_bits(const uint32_t *v, int bits)
{
    static const char hex[] = "0123456789abcdef";
    for (int d = bits / 4 - 1; d >= 0; d--)
        alt_putchar(hex[(v[d / 8] >> ((d % 8) * 4)) & 0xF]);
}
static void put_dec(uint32_t x)
{
    char buf[11]; int n = 0;
    do { buf[n++] = (char)('0' + x % 10u); x /= 10u; } while (x);
    while (n) alt_putchar(buf[--n]);
}

/* ---- operands ---------------------------------------------------------- */
static uint32_t rng = 0x2545F491u;
static uint32_t xorshift32(void)
{
    rng ^= rng << 13; rng ^= rng >> 17; rng ^= rng << 5;
    return rng;
}

static void mask_width(uint32_t *v, int w)
{
    if (w < 32) v[0] &= (1u << w) - 1u;
}

/* corner values: 0 zero, 1 one, 2 all ones (-1), 3 MSB only (MIN),
 * 4 all but MSB (MAX), 5 0x55.., 6 0xAA.., 7 two */
static void pattern(uint32_t *v, int w, int kind)
{
    int n = (w + 31) / 32;
    for (int i = 0; i < n; i++) {
        uint32_t x = 0;
        switch (kind) {
        case 1: x = (i == 0); break;
        case 2: case 4: x = 0xFFFFFFFFu; break;
        case 5: x = 0x55555555u; break;
        case 6: x = 0xAAAAAAAAu; break;
        case 7: x = (i == 0) ? 2u : 0u; break;
        default: x = 0;
        }
        v[i] = x;
    }
    mask_width(v, w);
    int top = (w - 1) / 32, bit = (w - 1) % 32;
    if (kind == 3) v[top] |= 1u << bit;
    if (kind == 4) v[top] &= ~(1u << bit);
}

/* random operand: uniform W bits, or (p = 1/2) a random significant length,
 * negated (p = 1/2) when signed - mirrors bench.py rand_pair() */
static void rand_operand(uint32_t *v, int w, int sgn)
{
    int n = (w + 31) / 32;
    for (int i = 0; i < n; i++) v[i] = xorshift32();
    mask_width(v, w);
    if (xorshift32() & 1u) {
        int len = 1 + (int)(xorshift32() % (uint32_t)w);   /* 1..w significant bits */
        for (int i = 0; i < n; i++) {
            int lo = 32 * i;
            if (len <= lo)           v[i] = 0;
            else if (len < lo + 32)  v[i] &= (1u << (len - lo)) - 1u;
        }
        if (sgn && (xorshift32() & 1u)) {
            neg_words_n(v, n);
            mask_width(v, w);
        }
    }
}

static void make_vector(uint32_t *a, uint32_t *b, int w, int sgn, int idx)
{
    /* {dividend kind, divisor kind} */
    static const int pairs[NCORNER][2] = {
        {0, 0}, {3, 0}, {2, 0}, {4, 0},     /* divide by zero               */
        {3, 2},                             /* MIN / -1 (unsigned: big/max) */
        {2, 1}, {3, 1}, {4, 1},             /* divide by one                */
        {2, 2}, {4, 3}, {3, 4}, {1, 4},     /* equal, near, small/large     */
        {5, 6}, {6, 5}, {2, 7}, {3, 7},     /* patterns, divide by two      */
    };
    if (idx < NCORNER) {
        pattern(a, w, pairs[idx][0]);
        pattern(b, w, pairs[idx][1]);
        return;
    }
    rand_operand(a, w, sgn);
    rand_operand(b, w, sgn);
}

/* ---- one timed call ------------------------------------------------------ */
static uint32_t timed_call(div_fn fn, const uint32_t *a, const uint32_t *b, uint32_t *res)
{
    alt_irq_context ctx = alt_irq_disable_all();
    uint32_t t0 = read_cycles();
    fn(a, b, res);
    uint32_t t1 = read_cycles();
    alt_irq_enable_all(ctx);
    return t1 - t0;                      /* modulo 2^32: wrap-safe */
}

int main(void)
{
    uint32_t a[4], b[4], res[8];
    uint32_t count = 0;

    alt_putstr("\nBEGIN,DIV,1\n");

    for (int i = 0; i < NCAL; i++) {
        a[0] = b[0] = 0;
        alt_putstr("CAL,");
        put_dec(timed_call(div_nop, a, b, res));
        alt_putchar('\n');
    }

    for (unsigned k = 0; k < sizeof benches / sizeof benches[0]; k++) {
        const bench_t *t = &benches[k];
        /* reproducible per width/sign: sd_* and c_* see the same operands */
        rng = 0x2545F491u + 977u * (k % 10u);
        for (int idx = 0; idx < NCORNER + NRAND; idx++) {
            for (int i = 0; i < 8; i++) res[i] = 0xDEADBEEFu;   /* catch missing writes */
            make_vector(a, b, t->w, t->sgn, idx);
            uint32_t cyc = timed_call(t->fn, a, b, res);

            alt_putstr("R,");
            alt_putstr(t->name);       alt_putchar(',');
            put_dec((uint32_t)t->w);   alt_putchar(',');
            put_dec((uint32_t)t->sgn); alt_putchar(',');
            put_dec((uint32_t)idx);    alt_putchar(',');
            put_hex_bits(a, t->w);     alt_putchar(',');
            put_hex_bits(b, t->w);     alt_putchar(',');
            put_hex_bits(res, 2 * t->w); alt_putchar(',');
            put_dec(cyc);              alt_putchar('\n');
            count++;
        }
    }

    alt_putstr("DONE,");
    put_dec(count);
    alt_putchar('\n');
    for (;;) { }
    return 0;
}
