/* ============================================================================
 * main.c - software multiplication benchmark on Nios V/m (Step 9)
 * ----------------------------------------------------------------------------
 * For every routine of mul_sw.h and every test vector:
 *     t0 = cycle counter; fn(a, b, p); t1 = cycle counter
 * with interrupts disabled around the call, and prints one line over the
 * JTAG UART. The host (scripts/run_sw.py) checks every product against
 * Python's exact integers and subtracts the calibration (the same
 * measurement around an empty routine = call + counter-read overhead).
 *
 * Cycle counter: 32-bit free-running counter at 50 MHz in the board top,
 * read through the 'cycles' PIO (CYCLES_BASE in system.h).
 *
 * Output lines (comma separated, hex without 0x, MS digit first):
 *   BEGIN,<version>
 *   CAL,<raw cycles>                                    (NCAL lines)
 *   R,<name>,<W>,<signed>,<idx>,<a>,<b>,<p>,<raw cycles>
 *   DONE,<number of R lines>
 * <a>,<b> have W/4 digits, <p> has 2W/4 digits.
 * ==========================================================================*/
#include <stdint.h>
#include "system.h"
#include "sys/alt_irq.h"
#include "sys/alt_stdio.h"
#include "mul_sw.h"

#define NCAL    16      /* calibration measurements                          */
#define NRAND   40      /* random vectors per routine (after 8 corner cases) */
#define NCORNER 8

typedef struct {
    const char *name;
    mul_fn      fn;
    int         w;        /* operand width                                   */
    int         sgn;      /* 1 = signed operands                             */
    int         pw;       /* printed product width = 2w                     */
} bench_t;

static const bench_t benches[] = {
    { "sa_u8",   sa_u8,    8, 0,  16 }, { "sa_s8",   sa_s8,    8, 1,  16 },
    { "sa_u16",  sa_u16,  16, 0,  32 }, { "sa_s16",  sa_s16,  16, 1,  32 },
    { "sa_u32",  sa_u32,  32, 0,  64 }, { "sa_s32",  sa_s32,  32, 1,  64 },
    { "sa_u64",  sa_u64,  64, 0, 128 }, { "sa_s64",  sa_s64,  64, 1, 128 },
    { "sa_u128", sa_u128,128, 0, 256 }, { "sa_s128", sa_s128,128, 1, 256 },
    { "c_u8",    c_u8,     8, 0,  16 }, { "c_s8",    c_s8,     8, 1,  16 },
    { "c_u16",   c_u16,   16, 0,  32 }, { "c_s16",   c_s16,   16, 1,  32 },
    { "c_u32",   c_u32,   32, 0,  64 }, { "c_s32",   c_s32,   32, 1,  64 },
    { "c_u64",   c_u64,   64, 0, 128 }, { "c_s64",   c_s64,   64, 1, 128 },
    { "c_u128",  c_u128, 128, 0, 256 }, { "c_s128",  c_s128, 128, 1, 256 },
};

static inline uint32_t read_cycles(void)
{
    return *(volatile uint32_t *)CYCLES_BASE;
}

/* ---- tiny output helpers (no printf: smaller, and no 64-bit formats needed) */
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

/* corner patterns: 0 zero, 1 one, 2 all ones (-1), 3 MSB only (min signed),
 * 4 all but MSB (max signed), 5 0x55.., 6 0xAA.. */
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
        default: x = 0;
        }
        v[i] = x;
    }
    if (w < 32) v[0] &= (1u << w) - 1u;
    int top = (w - 1) / 32, bit = (w - 1) % 32;
    if (kind == 3) v[top] |= 1u << bit;
    if (kind == 4) v[top] &= ~(1u << bit);
}

static void make_vector(uint32_t *a, uint32_t *b, int w, int idx)
{
    static const int pairs[NCORNER][2] = {
        {0, 0}, {1, 1}, {2, 2}, {3, 3}, {4, 4}, {3, 4}, {2, 1}, {5, 6}
    };
    int n = (w + 31) / 32;
    if (idx < NCORNER) {
        pattern(a, w, pairs[idx][0]);
        pattern(b, w, pairs[idx][1]);
        return;
    }
    for (int i = 0; i < n; i++) { a[i] = xorshift32(); b[i] = xorshift32(); }
    if (w < 32) { a[0] &= (1u << w) - 1u; b[0] &= (1u << w) - 1u; }
}

/* ---- one timed call ------------------------------------------------------ */
static uint32_t timed_call(mul_fn fn, const uint32_t *a, const uint32_t *b, uint32_t *p)
{
    alt_irq_context ctx = alt_irq_disable_all();
    uint32_t t0 = read_cycles();
    fn(a, b, p);
    uint32_t t1 = read_cycles();
    alt_irq_enable_all(ctx);
    return t1 - t0;                      /* modulo 2^32: wrap-safe */
}

int main(void)
{
    uint32_t a[4], b[4], p[8];
    uint32_t count = 0;

    alt_putstr("\nBEGIN,1\n");

    for (int i = 0; i < NCAL; i++) {
        a[0] = b[0] = 0;
        alt_putstr("CAL,");
        put_dec(timed_call(mul_nop, a, b, p));
        alt_putchar('\n');
    }

    for (unsigned k = 0; k < sizeof benches / sizeof benches[0]; k++) {
        const bench_t *t = &benches[k];
        rng = 0x2545F491u + 977u * k;              /* reproducible per routine */
        for (int idx = 0; idx < NCORNER + NRAND; idx++) {
            for (int i = 0; i < 8; i++) p[i] = 0xDEADBEEFu;   /* catch missing writes */
            make_vector(a, b, t->w, idx);
            uint32_t cyc = timed_call(t->fn, a, b, p);

            alt_putstr("R,");
            alt_putstr(t->name);   alt_putchar(',');
            put_dec((uint32_t)t->w);   alt_putchar(',');
            put_dec((uint32_t)t->sgn); alt_putchar(',');
            put_dec((uint32_t)idx);    alt_putchar(',');
            put_hex_bits(a, t->w);     alt_putchar(',');
            put_hex_bits(b, t->w);     alt_putchar(',');
            put_hex_bits(p, t->pw);    alt_putchar(',');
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
