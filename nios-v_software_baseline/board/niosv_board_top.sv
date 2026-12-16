// ============================================================================
// niosv_board_top.sv - DE0-Nano top for the Nios V/m software baseline
// ----------------------------------------------------------------------------
// The Platform Designer system (hw/niosv_sys.qsys) holds the CPU, RAM and
// JTAG UART. This top only adds what the software needs to time itself:
//
//   cycle_cnt : free-running 32-bit counter on CLOCK_50, read by the CPU
//               through the 'cycles' input PIO (one 32-bit load = one
//               coherent sample, because the PIO samples it on one clock).
//               32 bits at 50 MHz wraps every 85.9 s; the software only
//               measures intervals (end - start, modulo 2^32), far shorter.
//
// Nios V/m has no rdcycle/mcycle counter (Zicntr is not offered for /m), and a
// fabric counter clocked by the same 50 MHz clock as every hardware
// multiplier's bench gives directly comparable "cycles".
//
// Reset: KEY[0] (active low) goes straight to the system's clock_source,
// which already contains a reset synchroniser (asynchronous assert,
// synchronous de-assert).
// LED[0] blinks (~1.5 Hz) to show the clock is running.
// ============================================================================
module niosv_board_top (
    input  logic       CLOCK_50,
    input  logic [1:0] KEY,
    output logic [7:0] LED
);
    logic [31:0] cycle_cnt = '0;

    always_ff @(posedge CLOCK_50)
        cycle_cnt <= cycle_cnt + 32'd1;

    niosv_sys u_sys (
        .clk_in_clk    (CLOCK_50),
        .reset_reset_n (KEY[0]),
        .cycles_export (cycle_cnt)
    );

    assign LED = {7'b0, cycle_cnt[24]};
endmodule
