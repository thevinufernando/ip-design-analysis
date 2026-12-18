"""
bench_regs.py - host-side copy of the bench_core register map.
Keep in sync with common/rtl/bench/bench_pkg.sv.
"""

BENCH_MAGIC = 0xBE7C0001
BRIDGE_MAGIC = 0x7A610001
MIN_BENCH_VERSION = 2

DUT_MULTIPLIER, DUT_DIVIDER, DUT_MATMUL = 0x01, 0x02, 0x03     # DUT_INFO[31:24], bench_pkg.sv
DUT_CODES = {DUT_MULTIPLIER: "multiplier", DUT_DIVIDER: "divider", DUT_MATMUL: "matmul"}

A_ID = 0x0000
A_DUT_INFO = 0x0001      # [31:24] code [23:16] variant [15] A signed [8:0] A width
A_CLK_HZ = 0x0002
A_CAPS = 0x0003          # [31:24] VEC_AW [23:16] RES_WORDS [15:8] OPW_WORDS [7:0] version
A_CTRL = 0x0004          # bit0 single, bit1 burst, bit2 clear, bit3 DUT reset
A_STATUS = 0x0005        # bit0 busy, bit1 done, bit2 timeout, bit3 burst, bit4 spurious
A_BURST_N = 0x0006
A_TIMEOUT = 0x0007
A_LAT_CYC = 0x0008
A_BURST_CYC = 0x0009
A_FIRST_LAT = 0x000A
A_STALL_CYC = 0x000B
A_FREE_CNT = 0x000C
A_SCRATCH = 0x000D
A_DUT_INFO2 = 0x000E     # [23:16] DUT_PARAM [15] B signed [8:0] B width
A_OP_A = 0x0010
A_OP_B = 0x0014
A_RESULT = 0x0018

OPRAM_BASE = 0x1000      # + idx*8 + w   (w 0..3 = A, 4..7 = B)
RESRAM_BASE = 0x2000     # + idx*8 + w

CTRL_SINGLE = 0x1
CTRL_BURST = 0x2
CTRL_CLEAR = 0x4
CTRL_DUT_RESET = 0x8

ST_BUSY = 0x01
ST_DONE = 0x02
ST_TIMEOUT = 0x04
ST_BURST = 0x08
ST_SPURIOUS = 0x10
