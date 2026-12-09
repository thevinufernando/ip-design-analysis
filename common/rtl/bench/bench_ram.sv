// ============================================================================
// bench_ram.sv  -  simple dual-port RAM (1 write port, 1 registered read port)
// ----------------------------------------------------------------------------
// Written in the template Quartus recognises, so it maps onto M9K blocks
// (32 x 256 = 8 Kbit = one M9K).  Read latency: 1 clock.
// ============================================================================
module bench_ram #(
    parameter int AW = 8,   // address width (depth = 2^AW)
    parameter int DW = 32   // data width
) (
    input  logic          clk,
    input  logic          we,
    input  logic [AW-1:0] waddr,
    input  logic [DW-1:0] wdata,
    input  logic [AW-1:0] raddr,
    output logic [DW-1:0] rdata
);

    logic [DW-1:0] mem [0:(1<<AW)-1];

    always_ff @(posedge clk) begin
        if (we) mem[waddr] <= wdata;
        rdata <= mem[raddr];
    end

endmodule
