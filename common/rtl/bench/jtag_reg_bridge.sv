// ============================================================================
// jtag_reg_bridge.sv  -  Virtual-JTAG data registers -> host register bus
// ----------------------------------------------------------------------------
// Technology independent part of the PC link (vjtag_bridge.sv adds the
// sld_virtual_jtag primitive).  Simulated directly by tb_jtag_bridge.sv.
//
// Virtual IR (2 bits) selects what a 32-bit DR scan does (LSB shifted first):
//   IR_ID    (0) capture: BRIDGE_MAGIC                 update: -
//   IR_ADDR  (1) capture: current address               update: addr <= DR[15:0],
//                                                               prefetch read(addr)
//   IR_WRITE (2) capture: current address               update: write(addr, DR),
//                                                               addr++
//   IR_READ  (3) capture: data of the last prefetch     update: addr++,
//                                                               prefetch read(addr)
// So the host does:  ADDR a ; WRITE d0 ; WRITE d1 ...      (burst write)
//                    ADDR a ; READ -> d[a] ; READ -> d[a+1] ...  (burst read)
//
// Clock-domain crossing (TCK <-> clk):
//   * Each request is a TOGGLE flag (wr_tgl / rd_tgl) passed through a
//     2-flop synchroniser; address/data are held stable in TCK registers and
//     sampled by clk only after the synchronised toggle edge (they have been
//     stable for >= 2 clk cycles by then).
//   * Read data is written into rd_shadow in the clk domain and captured by
//     TCK at the NEXT Capture-DR.  Requirement: >= ~10 clk cycles between the
//     Update-DR that requested the read and the Capture-DR that returns it.
//     A USB-Blaster needs microseconds per scan (and an IR scan in between),
//     so this holds with a huge margin.  Timing paths between the two clock
//     domains are cut in the SDC (set_clock_groups -asynchronous).
// ============================================================================
module jtag_reg_bridge #(
    parameter logic [31:0] BRIDGE_MAGIC = 32'h7A61_0001
) (
    // ------------------------------------------ JTAG side (TCK domain)
    input  logic        tck,
    input  logic        tdi,
    output logic        tdo,
    input  logic [1:0]  ir_in,
    input  logic        st_cdr,    // virtual_state_cdr (Capture-DR)
    input  logic        st_sdr,    // virtual_state_sdr (Shift-DR)
    input  logic        st_udr,    // virtual_state_udr (Update-DR)

    // ------------------------------------------ bus side (clk domain)
    input  logic        clk,
    input  logic        rst,
    output logic        bus_we,
    output logic        bus_re,
    output logic [15:0] bus_addr,
    output logic [31:0] bus_wdata,
    input  logic [31:0] bus_rdata,
    input  logic        bus_rvalid
);

    localparam logic [1:0] IR_ID = 2'd0, IR_ADDR = 2'd1, IR_WRITE = 2'd2, IR_READ = 2'd3;

    // ===================================================== TCK domain
    // (no reset: the JTAG hub has none; power-up values via initialisers)
    logic [31:0] dr        = '0;
    logic [15:0] addr_tck  = '0;
    logic [15:0] wr_addr   = '0;
    logic [31:0] wr_data   = '0;
    logic [15:0] rd_addr   = '0;
    logic        wr_tgl    = 1'b0;
    logic        rd_tgl    = 1'b0;
    logic [31:0] rd_shadow;            // clk domain, quasi-static for TCK

    always_ff @(posedge tck) begin
        if (st_cdr) begin
            case (ir_in)
                IR_ID:   dr <= BRIDGE_MAGIC;
                IR_READ: dr <= rd_shadow;
                default: dr <= {16'd0, addr_tck};
            endcase
        end else if (st_sdr) begin
            dr <= {tdi, dr[31:1]};
        end

        if (st_udr) begin
            case (ir_in)
                IR_ADDR: begin
                    addr_tck <= dr[15:0];
                    rd_addr  <= dr[15:0];
                    rd_tgl   <= ~rd_tgl;
                end
                IR_WRITE: begin
                    wr_addr  <= addr_tck;
                    wr_data  <= dr;
                    wr_tgl   <= ~wr_tgl;
                    addr_tck <= addr_tck + 1'b1;
                end
                IR_READ: begin
                    addr_tck <= addr_tck + 1'b1;
                    rd_addr  <= addr_tck + 1'b1;
                    rd_tgl   <= ~rd_tgl;
                end
                default: ;
            endcase
        end
    end

    assign tdo = dr[0];

    // ===================================================== clk domain
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    logic [2:0] wr_sync = '0;
    (* altera_attribute = "-name SYNCHRONIZER_IDENTIFICATION FORCED_IF_ASYNCHRONOUS" *)
    logic [2:0] rd_sync = '0;

    logic wr_pend, rd_pend, rd_busy;

    always_ff @(posedge clk) begin
        wr_sync <= {wr_sync[1:0], wr_tgl};
        rd_sync <= {rd_sync[1:0], rd_tgl};
    end

    wire wr_req = wr_sync[2] ^ wr_sync[1];
    wire rd_req = rd_sync[2] ^ rd_sync[1];

    always_ff @(posedge clk) begin
        if (rst) begin
            wr_pend   <= 1'b0;
            rd_pend   <= 1'b0;
            rd_busy   <= 1'b0;
            bus_we    <= 1'b0;
            bus_re    <= 1'b0;
            bus_addr  <= '0;
            bus_wdata <= '0;
            rd_shadow <= '0;
        end else begin
            bus_we <= 1'b0;
            bus_re <= 1'b0;
            if (wr_req) wr_pend <= 1'b1;
            if (rd_req) rd_pend <= 1'b1;

            // one bus transaction at a time; writes first
            if (!rd_busy && !bus_we && !bus_re) begin
                if (wr_pend || wr_req) begin
                    bus_we    <= 1'b1;
                    bus_addr  <= wr_addr;
                    bus_wdata <= wr_data;
                    wr_pend   <= 1'b0;
                end else if (rd_pend || rd_req) begin
                    bus_re   <= 1'b1;
                    bus_addr <= rd_addr;
                    rd_pend  <= 1'b0;
                    rd_busy  <= 1'b1;
                end
            end

            if (rd_busy && bus_rvalid) begin
                rd_shadow <= bus_rdata;
                rd_busy   <= 1'b0;
            end
        end
    end

endmodule
