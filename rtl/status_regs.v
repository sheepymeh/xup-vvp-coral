`timescale 1ns/1ps
`include "../generated/memory_map.svh"
// AXI4-Lite status slave. Only the external memory delay and rate are writable
module status_regs #(
    parameter [31:0] FEATURES = 32'd1
) (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 aclk CLK",
       X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF S_AXI, ASSOCIATED_RESET aresetn" *)
    input wire aclk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 aresetn RST",
       X_INTERFACE_PARAMETER = "POLARITY ACTIVE_LOW" *)
    input wire aresetn,
    input wire extmem_ready,
    input wire core_fault,
    // Eight 64-bit counters from axi_mem_delay, read as low/high words
    input wire [511:0] extmem_counters,
    // Delay in force, it follows extmem_delay once external traffic is idle
    input wire [7:0] extmem_active_delay,
    output reg [7:0] extmem_delay,
    // Bits per cycle, 0 disables
    output reg [15:0] extmem_rate,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWADDR",
       X_INTERFACE_PARAMETER = "PROTOCOL AXI4LITE, DATA_WIDTH 32, ADDR_WIDTH 16, READ_WRITE_MODE READ_WRITE, HAS_BURST 0, HAS_LOCK 0, HAS_CACHE 0, HAS_REGION 0, HAS_QOS 0, SUPPORTS_NARROW_BURST 0, NUM_READ_OUTSTANDING 1, NUM_WRITE_OUTSTANDING 1" *)
    input wire [15:0] s_axi_awaddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWPROT" *)  input wire [2:0] s_axi_awprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWVALID" *) input wire s_axi_awvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWREADY" *) output wire  s_axi_awready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WDATA" *)   input wire [31:0] s_axi_wdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WSTRB" *)   input wire [3:0] s_axi_wstrb,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WVALID" *)  input wire s_axi_wvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WREADY" *)  output wire  s_axi_wready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BRESP" *)   output wire  [1:0] s_axi_bresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BVALID" *)  output reg s_axi_bvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BREADY" *)  input wire s_axi_bready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARADDR" *)  input wire [15:0] s_axi_araddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARPROT" *)  input wire [2:0] s_axi_arprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARVALID" *) input wire s_axi_arvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARREADY" *) output wire  s_axi_arready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RDATA" *)   output reg [31:0] s_axi_rdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RRESP" *)   output reg [1:0] s_axi_rresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RVALID" *)  output reg s_axi_rvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RREADY" *)  input wire s_axi_rready
);
    reg [31:0] heartbeat;
    reg aw_pending, w_pending;
    reg [15:0] write_addr;
    reg [15:0] write_data;
    reg [1:0] write_strb;
    reg [1:0] write_resp;
    reg [31:0] counter_high;
    assign s_axi_awready = aresetn && !aw_pending && !s_axi_bvalid;
    assign s_axi_wready = aresetn && !w_pending && !s_axi_bvalid;
    assign s_axi_arready = aresetn && !s_axi_rvalid;
    assign s_axi_bresp = write_resp;
    wire [15:0] counter_word = s_axi_araddr - `XUP_SHELL_EXTMEM_COUNTERS_OFFSET;
    // Addresses below the block wrap to large words
    wire in_counters = counter_word < 16'd64 && s_axi_araddr[1:0] == 2'd0;

    always @(posedge aclk) begin
        if (!aresetn) begin
            heartbeat <= 32'd0;
            aw_pending <= 1'b0;
            w_pending <= 1'b0;
            write_addr <= 16'd0;
            write_data <= 16'd0;
            write_strb <= 2'd0;
            write_resp <= 2'b00;
            extmem_delay <= 8'd0;
            extmem_rate <= 16'd0;
            s_axi_bvalid <= 1'b0;
            s_axi_rvalid <= 1'b0;
            s_axi_rdata <= 32'd0;
            s_axi_rresp <= 2'b00;
            counter_high <= 32'd0;
        end
        else begin
            heartbeat <= heartbeat + 32'd1;
            if (s_axi_awvalid && s_axi_awready) begin
                aw_pending <= 1'b1;
                write_addr <= s_axi_awaddr;
            end
            if (s_axi_wvalid && s_axi_wready) begin
                w_pending <= 1'b1;
                write_data <= s_axi_wdata[15:0];
                write_strb <= s_axi_wstrb[1:0];
            end
            if (aw_pending && w_pending && !s_axi_bvalid) begin
                aw_pending <= 1'b0;
                w_pending <= 1'b0;
                s_axi_bvalid <= 1'b1;
                if ({16'd0, write_addr} == `XUP_SHELL_EXTMEM_DELAY_OFFSET) begin
                    if (write_strb[0]) extmem_delay <= write_data[7:0];
                    write_resp <= 2'b00;
                end
                else if ({16'd0, write_addr} == `XUP_SHELL_EXTMEM_RATE_OFFSET) begin
                    if (write_strb[0]) extmem_rate[7:0] <= write_data[7:0];
                    if (write_strb[1]) extmem_rate[15:8] <= write_data[15:8];
                    write_resp <= 2'b00;
                end
                else write_resp <= 2'b10; // SLVERR: other registers are read-only
            end
            if (s_axi_bvalid && s_axi_bready) s_axi_bvalid <= 1'b0;
            if (s_axi_rvalid && s_axi_rready) s_axi_rvalid <= 1'b0;
            if (s_axi_arvalid && s_axi_arready) begin
                s_axi_rvalid <= 1'b1;
                s_axi_rresp <= 2'b00;
                case ({16'd0, s_axi_araddr})
                    `XUP_SHELL_HEARTBEAT_OFFSET: s_axi_rdata <= heartbeat;
                    // Bit 0: reset released. Bit 1: memory ready
                    `XUP_SHELL_READINESS_OFFSET: s_axi_rdata <= {30'd0, (aresetn && extmem_ready), aresetn};
                    `XUP_SHELL_FEATURES_OFFSET: s_axi_rdata <= FEATURES; // Bits 0: core present. Bit 1: RVV enabled. Bit 2: VME enabled
                    `XUP_SHELL_FAULT_OFFSET: s_axi_rdata <= {31'd0, core_fault};
                    // Requested delay in [7:0], delay in force in [15:8]
                    `XUP_SHELL_EXTMEM_DELAY_OFFSET: s_axi_rdata <= {16'd0, extmem_active_delay, extmem_delay};
                    `XUP_SHELL_EXTMEM_RATE_OFFSET: s_axi_rdata <= {16'd0, extmem_rate};
                    // Read zero for unused addresses, since XDMA reads cover neighboring words.
                    // A low word latches its high word, so a low then high read is one snapshot
                    default: begin
                        if (in_counters && !counter_word[2])
                            counter_high <= extmem_counters[counter_word[5:3] * 64 + 32 +: 32];
                        s_axi_rdata <= !in_counters ? 32'd0
                            : counter_word[2] ? counter_high : extmem_counters[counter_word[5:3] * 64 +: 32];
                    end
                endcase
            end
        end
    end
endmodule
