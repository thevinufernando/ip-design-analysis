// ============================================================================
// bench_pkg.sv  -  register map of the on-FPGA test bench (bench_core)
// ----------------------------------------------------------------------------
// 16-bit WORD address space (each address = one 32-bit word), reached from the
// PC through the Virtual-JTAG bridge (common/host/*).  Keep this file and the
// host-side map (common/host/bench_regs.py, Step 4) in sync.
//
//  0x0000-0x00FF  registers (below)
//  0x1000-0x1FFF  operand vector RAM : addr = 0x1000 + idx*8 + w
//                   w = 0..3 -> A word w (A[32w+31:32w]),  w = 4..7 -> B word w-4
//  0x2000-0x2FFF  result vector RAM  : addr = 0x2000 + idx*8 + w   (w = 0..7)
//
// Words beyond the DUT width read as 0.  RAM read-back of operand vectors is
// only meaningful while no burst is running.
// ============================================================================
package bench_pkg;

    localparam logic [31:0] BENCH_MAGIC   = 32'hBE7C_0001;  // "bench v1"
    localparam logic [7:0]  BENCH_VERSION = 8'd2;  // v2: DUT_INFO2

    // DUT class codes reported in DUT_INFO[31:24]
    localparam logic [7:0] DUT_MULTIPLIER = 8'h01;
    localparam logic [7:0] DUT_DIVIDER    = 8'h02;
    localparam logic [7:0] DUT_MATMUL     = 8'h03;

    // ---------------------------------------------------------- registers
    localparam logic [15:0] A_ID          = 16'h0000;  // R  BENCH_MAGIC
    localparam logic [15:0] A_DUT_INFO    = 16'h0001;  // R  [31:24]code [23:16]variant [15]A signed [8:0]A width
    localparam logic [15:0] A_CLK_HZ      = 16'h0002;  // R  bench/DUT clock frequency in Hz
    localparam logic [15:0] A_CAPS        = 16'h0003;  // R  [31:24]VEC_AW [23:16]RES_WORDS [15:8]OPW_WORDS [7:0]version
    localparam logic [15:0] A_CTRL        = 16'h0004;  // W  bit0 start single, bit1 start burst,
                                                       //    bit2 clear status, bit3 pulse DUT reset
    localparam logic [15:0] A_STATUS      = 16'h0005;  // R  bit0 busy, bit1 done, bit2 timeout,
                                                       //    bit3 last run was burst, bit4 spurious output
    localparam logic [15:0] A_BURST_N     = 16'h0006;  // RW number of vectors for a burst (1..2^VEC_AW)
    localparam logic [15:0] A_TIMEOUT     = 16'h0007;  // RW cycle limit per run (default 2^24)
    localparam logic [15:0] A_LAT_CYC     = 16'h0008;  // R  single op: cycles from accept to out_valid
    localparam logic [15:0] A_BURST_CYC   = 16'h0009;  // R  burst: cycles from first in_valid to last result
    localparam logic [15:0] A_FIRST_LAT   = 16'h000A;  // R  burst: latency of the first operation
    localparam logic [15:0] A_STALL_CYC   = 16'h000B;  // R  burst: cycles with in_valid && !in_ready
    localparam logic [15:0] A_FREE_CNT    = 16'h000C;  // R  free-running cycle counter
    localparam logic [15:0] A_SCRATCH     = 16'h000D;  // RW link test register
    localparam logic [15:0] A_DUT_INFO2   = 16'h000E;  // R  [23:16]DUT_PARAM (design specific, e.g. COMB_CYCLES)
                                                       //    [15] operand-B signed  [8:0] operand-B width
    localparam logic [15:0] A_OP_A        = 16'h0010;  // RW 0x10..0x13 operand A (single op)
    localparam logic [15:0] A_OP_B        = 16'h0014;  // RW 0x14..0x17 operand B (single op)
    localparam logic [15:0] A_RESULT      = 16'h0018;  // R  0x18..0x1F result     (single op)

    localparam logic [3:0]  REGION_REGS   = 4'h0;
    localparam logic [3:0]  REGION_OPRAM  = 4'h1;
    localparam logic [3:0]  REGION_RESRAM = 4'h2;

    localparam logic [31:0] DEFAULT_TIMEOUT = 32'd16_777_216;

endpackage
