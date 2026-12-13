`timescale 1ns/1ps
// External memory latency and bandwidth model and traffic monitor
// Holds each read address and write response for `delay` cycles, so latency grows while
// outstanding requests still overlap. FIFO latency sets a floor of a few cycles under nonzero delays
// A new `delay` applies once nothing is held or mid-handshake, so switching never strands an
// entry or drops a valid
// Counters observe the upstream side and run from reset, host snapshots them around a run
module axi_mem_delay #(
    // Covers the largest delay at one request per cycle
    parameter integer FIFO_DEPTH = 512
) (
    (* X_INTERFACE_INFO = "xilinx.com:signal:clock:1.0 aclk CLK",
       X_INTERFACE_PARAMETER = "ASSOCIATED_BUSIF S_AXI:M_AXI, ASSOCIATED_RESET aresetn" *)
    input wire aclk,
    (* X_INTERFACE_INFO = "xilinx.com:signal:reset:1.0 aresetn RST",
       X_INTERFACE_PARAMETER = "POLARITY ACTIVE_LOW" *)
    input wire aresetn,
    input wire [7:0] delay,
    output reg [7:0] active_delay,
    input wire [15:0] rate,
    // Packed 64-bit counters, cycles in [63:0], see `assign counters` for the order
    output wire [511:0] counters,

    // 32 outstanding covers every manager behind the external memory interconnect
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWID",
       X_INTERFACE_PARAMETER = "PROTOCOL AXI4, DATA_WIDTH 128, ADDR_WIDTH 32, ID_WIDTH 4, HAS_BURST 1, HAS_LOCK 1, HAS_CACHE 1, HAS_PROT 1, HAS_QOS 0, HAS_REGION 0, NUM_READ_OUTSTANDING 32, NUM_WRITE_OUTSTANDING 32, NUM_READ_THREADS 16, NUM_WRITE_THREADS 16, MAX_BURST_LENGTH 256" *)
    input wire [3:0] s_axi_awid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWADDR" *)
    input wire [31:0] s_axi_awaddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWLEN" *)
    input wire [7:0] s_axi_awlen,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWSIZE" *)
    input wire [2:0] s_axi_awsize,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWBURST" *)
    input wire [1:0] s_axi_awburst,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWLOCK" *)
    input wire s_axi_awlock,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWCACHE" *)
    input wire [3:0] s_axi_awcache,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWPROT" *)
    input wire [2:0] s_axi_awprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWVALID" *)
    input wire s_axi_awvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI AWREADY" *)
    output wire s_axi_awready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WDATA" *)
    input wire [127:0] s_axi_wdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WSTRB" *)
    input wire [15:0] s_axi_wstrb,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WLAST" *)
    input wire s_axi_wlast,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WVALID" *)
    input wire s_axi_wvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI WREADY" *)
    output wire s_axi_wready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BID" *)
    output wire [3:0] s_axi_bid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BRESP" *)
    output wire [1:0] s_axi_bresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BVALID" *)
    output wire s_axi_bvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI BREADY" *)
    input wire s_axi_bready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARID" *)
    input wire [3:0] s_axi_arid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARADDR" *)
    input wire [31:0] s_axi_araddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARLEN" *)
    input wire [7:0] s_axi_arlen,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARSIZE" *)
    input wire [2:0] s_axi_arsize,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARBURST" *)
    input wire [1:0] s_axi_arburst,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARLOCK" *)
    input wire s_axi_arlock,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARCACHE" *)
    input wire [3:0] s_axi_arcache,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARPROT" *)
    input wire [2:0] s_axi_arprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARVALID" *)
    input wire s_axi_arvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI ARREADY" *)
    output wire s_axi_arready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RID" *)
    output wire [3:0] s_axi_rid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RDATA" *)
    output wire [127:0] s_axi_rdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RRESP" *)
    output wire [1:0] s_axi_rresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RLAST" *)
    output wire s_axi_rlast,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RVALID" *)
    output wire s_axi_rvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 S_AXI RREADY" *)
    input wire s_axi_rready,

    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWID",
       X_INTERFACE_PARAMETER = "PROTOCOL AXI4, DATA_WIDTH 128, ADDR_WIDTH 32, ID_WIDTH 4, HAS_BURST 1, HAS_LOCK 1, HAS_CACHE 1, HAS_PROT 1, HAS_QOS 0, HAS_REGION 0, NUM_READ_OUTSTANDING 32, NUM_WRITE_OUTSTANDING 32, NUM_READ_THREADS 16, NUM_WRITE_THREADS 16, MAX_BURST_LENGTH 256" *)
    output wire [3:0] m_axi_awid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWADDR" *)
    output wire [31:0] m_axi_awaddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWLEN" *)
    output wire [7:0] m_axi_awlen,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWSIZE" *)
    output wire [2:0] m_axi_awsize,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWBURST" *)
    output wire [1:0] m_axi_awburst,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWLOCK" *)
    output wire m_axi_awlock,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWCACHE" *)
    output wire [3:0] m_axi_awcache,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWPROT" *)
    output wire [2:0] m_axi_awprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWVALID" *)
    output wire m_axi_awvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI AWREADY" *)
    input wire m_axi_awready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI WDATA" *)
    output wire [127:0] m_axi_wdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI WSTRB" *)
    output wire [15:0] m_axi_wstrb,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI WLAST" *)
    output wire m_axi_wlast,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI WVALID" *)
    output wire m_axi_wvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI WREADY" *)
    input wire m_axi_wready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI BID" *)
    input wire [3:0] m_axi_bid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI BRESP" *)
    input wire [1:0] m_axi_bresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI BVALID" *)
    input wire m_axi_bvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI BREADY" *)
    output wire m_axi_bready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI ARID" *)
    output wire [3:0] m_axi_arid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI ARADDR" *)
    output wire [31:0] m_axi_araddr,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI ARLEN" *)
    output wire [7:0] m_axi_arlen,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI ARSIZE" *)
    output wire [2:0] m_axi_arsize,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI ARBURST" *)
    output wire [1:0] m_axi_arburst,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI ARLOCK" *)
    output wire m_axi_arlock,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI ARCACHE" *)
    output wire [3:0] m_axi_arcache,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI ARPROT" *)
    output wire [2:0] m_axi_arprot,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI ARVALID" *)
    output wire m_axi_arvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI ARREADY" *)
    input wire m_axi_arready,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI RID" *)
    input wire [3:0] m_axi_rid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI RDATA" *)
    input wire [127:0] m_axi_rdata,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI RRESP" *)
    input wire [1:0] m_axi_rresp,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI RLAST" *)
    input wire m_axi_rlast,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI RVALID" *)
    input wire m_axi_rvalid,
    (* X_INTERFACE_INFO = "xilinx.com:interface:aximm:1.0 M_AXI RREADY" *)
    output wire m_axi_rready
);
    localparam integer AR_WIDTH = 4 + 32 + 8 + 3 + 2 + 1 + 4 + 3;
    localparam integer B_WIDTH = 4 + 2;
    localparam integer STAMP_WIDTH = 16;
    localparam integer COUNT_WIDTH = $clog2(FIFO_DEPTH + 1);

    reg [STAMP_WIDTH-1:0] now;
    // Own counts, FWFT empty flags lag a write by several cycles
    reg [COUNT_WIDTH-1:0] ar_count, b_count;
    wire bypass = active_delay == 8'd0;

    wire read_grant, write_grant;
    beat_limiter limiter (
        .clk(aclk),
        .resetn(aresetn),
        .rate(rate),
        .read_valid(m_axi_rvalid),
        .write_valid(s_axi_wvalid),
        .read_grant(read_grant),
        .write_grant(write_grant),
        .read_fire(s_axi_rvalid && s_axi_rready),
        .write_fire(m_axi_wvalid && m_axi_wready)
    );

    // Only the response waits, data beats wait for the bandwidth limit
    assign m_axi_awid = s_axi_awid;
    assign m_axi_awaddr = s_axi_awaddr;
    assign m_axi_awlen = s_axi_awlen;
    assign m_axi_awsize = s_axi_awsize;
    assign m_axi_awburst = s_axi_awburst;
    assign m_axi_awlock = s_axi_awlock;
    assign m_axi_awcache = s_axi_awcache;
    assign m_axi_awprot = s_axi_awprot;
    assign m_axi_awvalid = s_axi_awvalid;
    assign s_axi_awready = m_axi_awready;
    assign m_axi_wdata = s_axi_wdata;
    assign m_axi_wstrb = s_axi_wstrb;
    assign m_axi_wlast = s_axi_wlast;
    assign m_axi_wvalid = s_axi_wvalid && write_grant;
    assign s_axi_wready = m_axi_wready && write_grant;
    assign s_axi_rid = m_axi_rid;
    assign s_axi_rdata = m_axi_rdata;
    assign s_axi_rresp = m_axi_rresp;
    assign s_axi_rlast = m_axi_rlast;
    assign s_axi_rvalid = m_axi_rvalid && read_grant;
    assign m_axi_rready = s_axi_rready && read_grant;

    // Stamp entries on entry, release once `delay` cycles have passed
    wire ar_full, ar_empty, b_full, b_empty;
    wire [STAMP_WIDTH+AR_WIDTH-1:0] ar_head;
    wire [STAMP_WIDTH+B_WIDTH-1:0] b_head;
    // A head stays due until its handshake, the stamp difference wraps after 2^16 waiting cycles
    reg ar_held_due, b_held_due;
    wire ar_due = !ar_empty &&
        (ar_held_due || (now - ar_head[STAMP_WIDTH+AR_WIDTH-1:AR_WIDTH]) >= active_delay);
    wire b_due = !b_empty &&
        (b_held_due || (now - b_head[STAMP_WIDTH+B_WIDTH-1:B_WIDTH]) >= active_delay);
    wire ar_push = !bypass && s_axi_arvalid && !ar_full;
    wire ar_pop = !bypass && ar_due && m_axi_arready;
    wire b_push = !bypass && m_axi_bvalid && !b_full;
    wire b_pop = !bypass && b_due && s_axi_bready;

    assign s_axi_arready = bypass ? m_axi_arready : !ar_full;
    assign m_axi_arvalid = bypass ? s_axi_arvalid : ar_due;
    assign {m_axi_arid, m_axi_araddr, m_axi_arlen, m_axi_arsize, m_axi_arburst, m_axi_arlock,
            m_axi_arcache, m_axi_arprot} = bypass ?
        {s_axi_arid, s_axi_araddr, s_axi_arlen, s_axi_arsize, s_axi_arburst, s_axi_arlock,
         s_axi_arcache, s_axi_arprot} : ar_head[AR_WIDTH-1:0];
    assign m_axi_bready = bypass ? s_axi_bready : !b_full;
    assign s_axi_bvalid = bypass ? m_axi_bvalid : b_due;
    assign {s_axi_bid, s_axi_bresp} = bypass ? {m_axi_bid, m_axi_bresp} : b_head[B_WIDTH-1:0];

    xpm_fifo_sync #(
        .FIFO_MEMORY_TYPE("auto"),
        .FIFO_WRITE_DEPTH(FIFO_DEPTH),
        .WRITE_DATA_WIDTH(STAMP_WIDTH + AR_WIDTH),
        .READ_DATA_WIDTH(STAMP_WIDTH + AR_WIDTH),
        .READ_MODE("fwft"),
        .FIFO_READ_LATENCY(0),
        .USE_ADV_FEATURES("0000")
    ) ar_fifo (
        .wr_clk(aclk),
        .rst(!aresetn),
        .wr_en(ar_push),
        .din({now, s_axi_arid, s_axi_araddr, s_axi_arlen, s_axi_arsize, s_axi_arburst,
              s_axi_arlock, s_axi_arcache, s_axi_arprot}),
        .full(ar_full),
        .rd_en(ar_pop),
        .dout(ar_head),
        .empty(ar_empty),
        .sleep(1'b0),
        .injectsbiterr(1'b0),
        .injectdbiterr(1'b0)
    );

    xpm_fifo_sync #(
        .FIFO_MEMORY_TYPE("auto"),
        .FIFO_WRITE_DEPTH(FIFO_DEPTH),
        .WRITE_DATA_WIDTH(STAMP_WIDTH + B_WIDTH),
        .READ_DATA_WIDTH(STAMP_WIDTH + B_WIDTH),
        .READ_MODE("fwft"),
        .FIFO_READ_LATENCY(0),
        .USE_ADV_FEATURES("0000")
    ) b_fifo (
        .wr_clk(aclk),
        .rst(!aresetn),
        .wr_en(b_push),
        .din({now, m_axi_bid, m_axi_bresp}),
        .full(b_full),
        .rd_en(b_pop),
        .dout(b_head),
        .empty(b_empty),
        .sleep(1'b0),
        .injectsbiterr(1'b0),
        .injectdbiterr(1'b0)
    );

    // Upstream view: a request is outstanding from address accept until its last response
    wire ar_fire = s_axi_arvalid && s_axi_arready;
    wire r_fire = s_axi_rvalid && s_axi_rready;
    wire r_done = r_fire && s_axi_rlast;
    wire aw_fire = s_axi_awvalid && s_axi_awready;
    wire b_fire = s_axi_bvalid && s_axi_bready;
    reg [15:0] reads_open, writes_open;
    reg [63:0] cycles, read_requests, read_beats, read_open_sum, read_busy;
    reg [63:0] write_requests, write_open_sum, write_busy;
    assign counters = {write_busy, write_open_sum, write_requests, read_busy, read_open_sum,
                       read_beats, read_requests, cycles};

    always @(posedge aclk) begin
        if (!aresetn) begin
            now <= 0;
            active_delay <= 0;
            ar_count <= 0;
            b_count <= 0;
            ar_held_due <= 0;
            b_held_due <= 0;
            reads_open <= 0;
            writes_open <= 0;
            cycles <= 0;
            read_requests <= 0;
            read_beats <= 0;
            read_open_sum <= 0;
            read_busy <= 0;
            write_requests <= 0;
            write_open_sum <= 0;
            write_busy <= 0;
        end
        else begin
            now <= now + 1'b1;
            ar_count <= ar_count + ar_push - ar_pop;
            b_count <= b_count + b_push - b_pop;
            ar_held_due <= ar_due && !ar_pop;
            b_held_due <= b_due && !b_pop;
            if (ar_count == 0 && b_count == 0 && !s_axi_arvalid && !m_axi_bvalid)
                active_delay <= delay;
            reads_open <= reads_open + ar_fire - r_done;
            writes_open <= writes_open + aw_fire - b_fire;
            cycles <= cycles + 1'b1;
            read_requests <= read_requests + ar_fire;
            read_beats <= read_beats + r_fire;
            read_open_sum <= read_open_sum + reads_open;
            read_busy <= read_busy + (reads_open != 0);
            write_requests <= write_requests + aw_fire;
            write_open_sum <= write_open_sum + writes_open;
            write_busy <= write_busy + (writes_open != 0);
        end
    end
endmodule
