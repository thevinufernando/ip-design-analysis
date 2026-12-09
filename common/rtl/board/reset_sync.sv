// ============================================================================
// reset_sync.sv  -  push-button / PLL-lock to synchronous reset
// ----------------------------------------------------------------------------
// Asynchronous assert, synchronous de-assert, active-HIGH output for clk.
// rst_n_async: active-low source (e.g. DE0-Nano KEY[0] AND pll_locked).
// ============================================================================
module reset_sync #(
    parameter int STAGES = 3
) (
    input  logic clk,
    input  logic rst_n_async,
    output logic rst
);

    logic [STAGES-1:0] sh;

    always_ff @(posedge clk or negedge rst_n_async) begin
        if (!rst_n_async) sh <= '1;
        else              sh <= {sh[STAGES-2:0], 1'b0};
    end

    assign rst = sh[STAGES-1];

endmodule
