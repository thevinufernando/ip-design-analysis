// ============================================================================
// bench_core.sv  -  generic on-FPGA tester for two-operand IP blocks
// ----------------------------------------------------------------------------
// Drives one DUT through the project's standard handshake
//     in_valid/in_ready + a, b   ->   out_valid/out_ready + res
// and measures, in clock cycles:
//   * SINGLE op : latency = cycles from the accepting edge (in_valid&in_ready)
//                 to the cycle out_valid is seen (0 = same cycle).
//   * BURST     : N vectors from the operand RAM are issued back-to-back
//                 (respecting in_ready); results go to the result RAM.
//                 BURST_CYC = cycles from the first in_valid to the last
//                 result (inclusive) -> throughput = N / BURST_CYC ops/cycle.
//                 For a DUT with initiation interval II and latency L:
//                 BURST_CYC = (N-1)*II + L + 1.
// Host access is a simple word-addressed register bus (see bench_pkg.sv);
// every read returns its data exactly 2 cycles after bus_re (bus_rvalid).
// Correctness is checked on the PC (Python big-int golden model).
// ============================================================================
module bench_core
    import bench_pkg::*;
#(
    parameter int          OPW        = 32,          // DUT operand width  (<= 128)
    parameter int          RESW       = 64,          // DUT result width   (<= 256)
    parameter int          VEC_AW     = 8,           // log2(vector RAM depth), <= 9
    parameter int          CLK_HZ     = 50_000_000,  // reported to the host
    parameter logic [7:0]  DUT_CODE   = DUT_MULTIPLIER,
    parameter logic [7:0]  VARIANT    = 8'h00,       // design variant id (project specific)
    parameter bit          DUT_SIGNED = 1'b0,        // operand A signed (reported)
    parameter int          DUT_WIDTH  = OPW,         // operand A width  (reported)
    parameter bit          DUT_SIGNED_B = DUT_SIGNED,// operand B signed (reported)
    parameter int          DUT_WIDTH_B  = DUT_WIDTH, // operand B width  (reported)
    parameter logic [7:0]  DUT_PARAM  = 8'h00        // design specific value (reported)
) (
    input  logic            clk,
    input  logic            rst,          // synchronous, active high

    // ---------------------------------------------------------- host bus
    input  logic            bus_we,
    input  logic            bus_re,
    input  logic [15:0]     bus_addr,
    input  logic [31:0]     bus_wdata,
    output logic [31:0]     bus_rdata,
    output logic            bus_rvalid,

    // --------------------------------------------------------------- DUT
    output logic            dut_rst,      // soft reset pulse (OR with rst at top)
    output logic            dut_in_valid,
    input  logic            dut_in_ready,
    output logic [OPW-1:0]  dut_a,
    output logic [OPW-1:0]  dut_b,
    input  logic            dut_out_valid,
    output logic            dut_out_ready,
    input  logic [RESW-1:0] dut_res,

    // ------------------------------------------------------ status (LEDs)
    output logic            busy,
    output logic            done,
    output logic            error
);

    localparam int OPW_WORDS = (OPW + 31) / 32;
    localparam int RES_WORDS = (RESW + 31) / 32;
    localparam int DEPTH     = 1 << VEC_AW;

    // ------------------------------------------------------------ registers
    logic [OPW_WORDS*32-1:0] a_reg, b_reg;    // single-op operands
    logic [RES_WORDS*32-1:0] result_reg;      // single-op result
    logic [VEC_AW:0]         burst_n;
    logic [31:0]             timeout_lim;
    logic [31:0]             lat_cyc, burst_cyc, first_lat, stall_cyc;
    logic [31:0]             free_cnt, scratch;
    logic                    timeout_err, spurious, last_burst;

    // ------------------------------------------------------------- engine
    typedef enum logic [2:0] {
        S_IDLE,
        S_S_ISSUE,    // single: present operands until accepted
        S_S_WAIT,     // single: wait for the result
        S_B_PREF,     // burst : one cycle to prefetch vector 0 from RAM
        S_B_RUN       // burst : issue / collect
    } state_t;
    state_t st;

    logic [VEC_AW:0] issue_idx, res_idx;
    logic [31:0]     lat_cnt, tmo_cnt, fire_cyc0;
    logic            first_fire_seen;

    wire in_fire  = dut_in_valid  & dut_in_ready;
    wire out_fire = dut_out_valid & dut_out_ready;

    // ------------------------------------------------------- bus decoding
    wire [3:0]        w_region = bus_addr[15:12];
    wire [2:0]        w_word   = bus_addr[2:0];
    wire [VEC_AW-1:0] w_idx    = bus_addr[VEC_AW+2:3];

    wire ctrl_wr      = bus_we && (bus_addr == A_CTRL);
    wire start_single = ctrl_wr && bus_wdata[0] && (st == S_IDLE);
    wire start_burst  = ctrl_wr && bus_wdata[1] && (st == S_IDLE) && !bus_wdata[0];
    wire clear_status = ctrl_wr && bus_wdata[2];

    // ======================================================== vector RAMs
    // One 32-bit RAM per operand/result word so the whole vector is read
    // (or written) in a single cycle while the host still writes 32 bits.
    logic [OPW_WORDS*32-1:0] opa_rd, opb_rd;  // operand RAM outputs (flattened)
    logic [RES_WORDS*32-1:0] res_rd;          // result RAM outputs
    logic [VEC_AW-1:0]       op_raddr, res_raddr;
    logic [VEC_AW-1:0]       eng_raddr;
    logic                    eng_owns_ram;

    assign eng_owns_ram = (st == S_B_PREF) || (st == S_B_RUN);
    assign op_raddr     = eng_owns_ram ? eng_raddr : w_idx;
    assign res_raddr    = w_idx;

    genvar gw;
    generate
        for (gw = 0; gw < OPW_WORDS; gw++) begin : g_opram
            bench_ram #(.AW(VEC_AW), .DW(32)) u_a (
                .clk  (clk),
                .we   (bus_we && w_region == REGION_OPRAM && w_word == gw),
                .waddr(w_idx),
                .wdata(bus_wdata),
                .raddr(op_raddr),
                .rdata(opa_rd[gw*32+:32])
            );
            bench_ram #(.AW(VEC_AW), .DW(32)) u_b (
                .clk  (clk),
                .we   (bus_we && w_region == REGION_OPRAM && w_word == gw + 4),
                .waddr(w_idx),
                .wdata(bus_wdata),
                .raddr(op_raddr),
                .rdata(opb_rd[gw*32+:32])
            );
        end

        for (gw = 0; gw < RES_WORDS; gw++) begin : g_resram
            logic [RES_WORDS*32-1:0] res_ext;
            assign res_ext = {{(RES_WORDS*32-RESW){1'b0}}, dut_res};
            bench_ram #(.AW(VEC_AW), .DW(32)) u_r (
                .clk  (clk),
                .we   ((st == S_B_RUN) && out_fire),
                .waddr(res_idx[VEC_AW-1:0]),
                .wdata(res_ext[gw*32+:32]),
                .raddr(res_raddr),
                .rdata(res_rd[gw*32+:32])
            );
        end
    endgenerate

    // ===================================================== DUT interface
    assign dut_out_ready = 1'b1;  // the bench can always store a result
    assign dut_in_valid  = (st == S_S_ISSUE) ||
                           ((st == S_B_RUN) && (issue_idx < burst_n));
    assign dut_a = (st == S_B_RUN) ? opa_rd[OPW-1:0] : a_reg[OPW-1:0];
    assign dut_b = (st == S_B_RUN) ? opb_rd[OPW-1:0] : b_reg[OPW-1:0];

    // RAM output always shows vector issue_idx while running (1-cycle RAM)
    always_comb begin
        if (st == S_B_RUN && in_fire) eng_raddr = issue_idx[VEC_AW-1:0] + 1'b1;
        else if (st == S_B_RUN)       eng_raddr = issue_idx[VEC_AW-1:0];
        else                          eng_raddr = '0;  // S_B_PREF: vector 0
    end

    assign busy  = (st != S_IDLE);
    assign error = timeout_err | spurious;

    // ===================================================== main sequential
    always_ff @(posedge clk) begin
        if (rst) begin
            st              <= S_IDLE;
            done            <= 1'b0;
            timeout_err     <= 1'b0;
            spurious        <= 1'b0;
            last_burst      <= 1'b0;
            dut_rst         <= 1'b0;
            burst_n         <= '0;
            timeout_lim     <= DEFAULT_TIMEOUT;
            lat_cyc         <= '0;
            burst_cyc       <= '0;
            first_lat       <= '0;
            stall_cyc       <= '0;
            free_cnt        <= '0;
            scratch         <= '0;
            issue_idx       <= '0;
            res_idx         <= '0;
            lat_cnt         <= '0;
            tmo_cnt         <= '0;
            fire_cyc0       <= '0;
            first_fire_seen <= 1'b0;
            a_reg           <= '0;
            b_reg           <= '0;
            result_reg      <= '0;
        end else begin
            free_cnt <= free_cnt + 1'b1;
            dut_rst  <= ctrl_wr && bus_wdata[3];

            // ------------------------------------------ host register writes
            if (bus_we && w_region == REGION_REGS) begin
                case (bus_addr)
                    A_BURST_N: burst_n     <= bus_wdata[VEC_AW:0];
                    A_TIMEOUT: timeout_lim <= bus_wdata;
                    A_SCRATCH: scratch     <= bus_wdata;
                    default: ;
                endcase
                if (bus_addr[15:2] == A_OP_A[15:2] && bus_addr[1:0] < OPW_WORDS)
                    a_reg[bus_addr[1:0]*32+:32] <= bus_wdata;
                if (bus_addr[15:2] == A_OP_B[15:2] && bus_addr[1:0] < OPW_WORDS)
                    b_reg[bus_addr[1:0]*32+:32] <= bus_wdata;
            end
            if (clear_status) begin
                done        <= 1'b0;
                timeout_err <= 1'b0;
                spurious    <= 1'b0;
            end

            // ------------------------------------------------- engine FSM
            case (st)
                S_IDLE: begin
                    if (out_fire && !dut_rst) spurious <= 1'b1;  // nobody asked
                    if (start_single) begin
                        st          <= S_S_ISSUE;
                        done        <= 1'b0;
                        timeout_err <= 1'b0;
                        last_burst  <= 1'b0;
                        tmo_cnt     <= '0;
                    end else if (start_burst) begin
                        last_burst  <= 1'b1;
                        timeout_err <= 1'b0;
                        tmo_cnt     <= '0;
                        if (burst_n == 0) begin
                            done <= 1'b1;
                        end else begin
                            st              <= S_B_PREF;
                            done            <= 1'b0;
                            issue_idx       <= '0;
                            res_idx         <= '0;
                            burst_cyc       <= '0;
                            stall_cyc       <= '0;
                            first_lat       <= '0;
                            first_fire_seen <= 1'b0;
                        end
                    end
                end

                S_S_ISSUE: begin
                    tmo_cnt <= tmo_cnt + 1'b1;
                    if (in_fire) begin
                        if (out_fire) begin  // zero-latency (combinational) DUT
                            result_reg <= {{(RES_WORDS*32-RESW){1'b0}}, dut_res};
                            lat_cyc    <= '0;
                            done       <= 1'b1;
                            st         <= S_IDLE;
                        end else begin
                            lat_cnt <= 32'd1;
                            st      <= S_S_WAIT;
                        end
                    end
                end

                S_S_WAIT: begin
                    tmo_cnt <= tmo_cnt + 1'b1;
                    lat_cnt <= lat_cnt + 1'b1;
                    if (out_fire) begin
                        result_reg <= {{(RES_WORDS*32-RESW){1'b0}}, dut_res};
                        lat_cyc    <= lat_cnt;
                        done       <= 1'b1;
                        st         <= S_IDLE;
                    end
                end

                S_B_PREF: begin
                    st <= S_B_RUN;
                end

                S_B_RUN: begin
                    tmo_cnt   <= tmo_cnt + 1'b1;
                    burst_cyc <= burst_cyc + 1'b1;
                    if (dut_in_valid && !dut_in_ready) stall_cyc <= stall_cyc + 1'b1;
                    if (in_fire) begin
                        issue_idx <= issue_idx + 1'b1;
                        if (!first_fire_seen) begin
                            first_fire_seen <= 1'b1;
                            fire_cyc0       <= burst_cyc;
                        end
                    end
                    if (out_fire) begin
                        res_idx <= res_idx + 1'b1;
                        if (res_idx == 0)
                            first_lat <= first_fire_seen ? (burst_cyc - fire_cyc0) : 32'd0;
                        if (res_idx == burst_n - 1'b1) begin
                            done <= 1'b1;
                            st   <= S_IDLE;
                        end
                    end
                end

                default: st <= S_IDLE;
            endcase

            // --------------------------------------------------- watchdog
            if (st != S_IDLE && tmo_cnt >= timeout_lim) begin
                timeout_err <= 1'b1;
                st          <= S_IDLE;
            end
        end
    end

    // ================================================== bus read path
    // cycle 0: bus_re, address decode, register mux, RAM address
    // cycle 1: select register / RAM word
    // cycle 2: bus_rdata valid, bus_rvalid = 1
    logic [31:0] reg_q;
    logic        re_d1;
    logic [15:0] addr_d1;

    always_ff @(posedge clk) begin
        reg_q <= '0;
        case (bus_addr)
            A_ID:        reg_q <= BENCH_MAGIC;
            A_DUT_INFO:  reg_q <= {DUT_CODE, VARIANT, DUT_SIGNED, 6'd0, 9'(DUT_WIDTH)};
            A_CLK_HZ:    reg_q <= 32'(CLK_HZ);
            A_CAPS:      reg_q <= {8'(VEC_AW), 8'(RES_WORDS), 8'(OPW_WORDS), BENCH_VERSION};
            A_STATUS:    reg_q <= {27'd0, spurious, last_burst, timeout_err, done, busy};
            A_BURST_N:   reg_q <= 32'(burst_n);
            A_TIMEOUT:   reg_q <= timeout_lim;
            A_LAT_CYC:   reg_q <= lat_cyc;
            A_BURST_CYC: reg_q <= burst_cyc;
            A_FIRST_LAT: reg_q <= first_lat;
            A_STALL_CYC: reg_q <= stall_cyc;
            A_FREE_CNT:  reg_q <= free_cnt;
            A_SCRATCH:   reg_q <= scratch;
            A_DUT_INFO2: reg_q <= {8'd0, DUT_PARAM, DUT_SIGNED_B, 6'd0, 9'(DUT_WIDTH_B)};
            default: begin
                if (bus_addr[15:2] == A_OP_A[15:2] && bus_addr[1:0] < OPW_WORDS)
                    reg_q <= a_reg[bus_addr[1:0]*32+:32];
                else if (bus_addr[15:2] == A_OP_B[15:2] && bus_addr[1:0] < OPW_WORDS)
                    reg_q <= b_reg[bus_addr[1:0]*32+:32];
                else if (bus_addr[15:3] == A_RESULT[15:3] && bus_addr[2:0] < RES_WORDS)
                    reg_q <= result_reg[bus_addr[2:0]*32+:32];
            end
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            re_d1      <= 1'b0;
            bus_rvalid <= 1'b0;
            bus_rdata  <= '0;
            addr_d1    <= '0;
        end else begin
            re_d1      <= bus_re;
            addr_d1    <= bus_addr;
            bus_rvalid <= re_d1;
            if (re_d1) begin
                case (addr_d1[15:12])
                    REGION_REGS: bus_rdata <= reg_q;
                    REGION_OPRAM: begin
                        if (addr_d1[2] == 1'b0 && addr_d1[1:0] < OPW_WORDS)
                            bus_rdata <= opa_rd[addr_d1[1:0]*32+:32];
                        else if (addr_d1[2] == 1'b1 && addr_d1[1:0] < OPW_WORDS)
                            bus_rdata <= opb_rd[addr_d1[1:0]*32+:32];
                        else
                            bus_rdata <= '0;
                    end
                    REGION_RESRAM: begin
                        if (addr_d1[2:0] < RES_WORDS)
                            bus_rdata <= res_rd[addr_d1[2:0]*32+:32];
                        else
                            bus_rdata <= '0;
                    end
                    default: bus_rdata <= '0;
                endcase
            end
        end
    end

endmodule
