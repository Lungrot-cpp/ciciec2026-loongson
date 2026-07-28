`timescale 1ns / 1ps

module tb_conv2d_int8_dma;

reg clk;
reg rstn;

reg  [4:0]  s_awid;
reg  [31:0] s_awaddr;
reg  [7:0]  s_awlen;
reg  [2:0]  s_awsize;
reg  [1:0]  s_awburst;
reg         s_awlock;
reg  [3:0]  s_awcache;
reg  [2:0]  s_awprot;
reg         s_awvalid;
wire        s_awready;
reg  [31:0] s_wdata;
reg  [3:0]  s_wstrb;
reg         s_wlast;
reg         s_wvalid;
wire        s_wready;
wire [4:0]  s_bid;
wire [1:0]  s_bresp;
wire        s_bvalid;
reg         s_bready;
reg  [4:0]  s_arid;
reg  [31:0] s_araddr;
reg  [7:0]  s_arlen;
reg  [2:0]  s_arsize;
reg  [1:0]  s_arburst;
reg         s_arlock;
reg  [3:0]  s_arcache;
reg  [2:0]  s_arprot;
reg         s_arvalid;
wire        s_arready;
wire [4:0]  s_rid;
wire [1:0]  s_rresp;
wire [31:0] s_rdata;
wire        s_rlast;
wire        s_rvalid;
reg         s_rready;

wire [3:0]  m_awid;
wire [31:0] m_awaddr;
wire [7:0]  m_awlen;
wire [2:0]  m_awsize;
wire [1:0]  m_awburst;
wire        m_awlock;
wire [3:0]  m_awcache;
wire [2:0]  m_awprot;
wire        m_awvalid;
reg         m_awready;
wire [31:0] m_wdata;
wire [3:0]  m_wstrb;
wire        m_wlast;
wire        m_wvalid;
reg         m_wready;
reg  [3:0]  m_bid;
reg  [1:0]  m_bresp;
reg         m_bvalid;
wire        m_bready;
wire [3:0]  m_arid;
wire [31:0] m_araddr;
wire [7:0]  m_arlen;
wire [2:0]  m_arsize;
wire [1:0]  m_arburst;
wire        m_arlock;
wire [3:0]  m_arcache;
wire [2:0]  m_arprot;
wire        m_arvalid;
reg         m_arready;
reg  [3:0]  m_rid;
reg  [31:0] m_rdata;
reg  [1:0]  m_rresp;
reg         m_rlast;
reg         m_rvalid;
wire        m_rready;
wire        dma_active;

reg [31:0] ext_mem [0:255];
reg [31:0] rd_addr_hold;
reg        rd_pending;
reg [31:0] wr_addr_hold;
reg        aw_seen;
integer i;
integer mismatches;

localparam REG_DMA_CTRL  = 32'h0040;
localparam REG_DMA_STAT  = 32'h0044;
localparam REG_DMA_SRC   = 32'h0048;
localparam REG_DMA_DST   = 32'h004c;
localparam REG_DMA_WORDS = 32'h0050;
localparam EXT_BASE      = 32'h1c400000;
localparam CONV_INPUT    = 32'h1f301000;
localparam CONV_OUTPUT   = 32'h1f30c000;

conv2d_int8_axi_slave #(
    .INPUT_BYTES  (64),
    .WEIGHT_BYTES (64),
    .OUT_WORDS    (16),
    .BIAS_WORDS   (8)
) dut (
    .aclk(clk), .aresetn(rstn),
    .s_awid(s_awid), .s_awaddr(s_awaddr), .s_awlen(s_awlen), .s_awsize(s_awsize),
    .s_awburst(s_awburst), .s_awlock(s_awlock), .s_awcache(s_awcache), .s_awprot(s_awprot),
    .s_awvalid(s_awvalid), .s_awready(s_awready),
    .s_wdata(s_wdata), .s_wstrb(s_wstrb), .s_wlast(s_wlast), .s_wvalid(s_wvalid), .s_wready(s_wready),
    .s_bid(s_bid), .s_bresp(s_bresp), .s_bvalid(s_bvalid), .s_bready(s_bready),
    .s_arid(s_arid), .s_araddr(s_araddr), .s_arlen(s_arlen), .s_arsize(s_arsize),
    .s_arburst(s_arburst), .s_arlock(s_arlock), .s_arcache(s_arcache), .s_arprot(s_arprot),
    .s_arvalid(s_arvalid), .s_arready(s_arready),
    .s_rid(s_rid), .s_rresp(s_rresp), .s_rdata(s_rdata), .s_rlast(s_rlast), .s_rvalid(s_rvalid), .s_rready(s_rready),
    .m_awid(m_awid), .m_awaddr(m_awaddr), .m_awlen(m_awlen), .m_awsize(m_awsize),
    .m_awburst(m_awburst), .m_awlock(m_awlock), .m_awcache(m_awcache), .m_awprot(m_awprot),
    .m_awvalid(m_awvalid), .m_awready(m_awready),
    .m_wdata(m_wdata), .m_wstrb(m_wstrb), .m_wlast(m_wlast), .m_wvalid(m_wvalid), .m_wready(m_wready),
    .m_bid(m_bid), .m_bresp(m_bresp), .m_bvalid(m_bvalid), .m_bready(m_bready),
    .m_arid(m_arid), .m_araddr(m_araddr), .m_arlen(m_arlen), .m_arsize(m_arsize),
    .m_arburst(m_arburst), .m_arlock(m_arlock), .m_arcache(m_arcache), .m_arprot(m_arprot),
    .m_arvalid(m_arvalid), .m_arready(m_arready),
    .m_rid(m_rid), .m_rdata(m_rdata), .m_rresp(m_rresp), .m_rlast(m_rlast), .m_rvalid(m_rvalid), .m_rready(m_rready),
    .dma_active(dma_active)
);

always #5 clk = ~clk;

always @(posedge clk or negedge rstn) begin
    if (!rstn) begin
        m_arready <= 1'b0;
        m_rvalid  <= 1'b0;
        m_rdata   <= 32'b0;
        m_rresp   <= 2'b0;
        m_rlast   <= 1'b0;
        rd_pending <= 1'b0;
        rd_addr_hold <= 32'b0;
    end else begin
        m_arready <= 1'b1;
        if (m_arvalid && m_arready) begin
            rd_addr_hold <= m_araddr;
            rd_pending <= 1'b1;
        end
        if (rd_pending && (!m_rvalid || m_rready)) begin
            m_rdata <= ext_mem[(rd_addr_hold - EXT_BASE) >> 2];
            m_rid <= m_arid;
            m_rresp <= 2'b00;
            m_rlast <= 1'b1;
            m_rvalid <= 1'b1;
            rd_pending <= 1'b0;
        end else if (m_rvalid && m_rready) begin
            m_rvalid <= 1'b0;
            m_rlast <= 1'b0;
        end
    end
end

always @(posedge clk or negedge rstn) begin
    if (!rstn) begin
        m_awready <= 1'b0;
        m_wready  <= 1'b0;
        m_bvalid  <= 1'b0;
        m_bresp   <= 2'b0;
        m_bid     <= 4'b0;
        wr_addr_hold <= 32'b0;
        aw_seen <= 1'b0;
    end else begin
        m_awready <= 1'b1;
        m_wready  <= 1'b1;
        if (m_awvalid && m_awready) begin
            wr_addr_hold <= m_awaddr;
            aw_seen <= 1'b1;
        end
        if (m_wvalid && m_wready && (aw_seen || (m_awvalid && m_awready))) begin
            if (m_awvalid && m_awready) begin
                ext_mem[(m_awaddr - EXT_BASE) >> 2] <= m_wdata;
            end else begin
                ext_mem[(wr_addr_hold - EXT_BASE) >> 2] <= m_wdata;
            end
            m_bid <= m_awid;
            m_bresp <= 2'b00;
            m_bvalid <= 1'b1;
            aw_seen <= 1'b0;
        end else if (m_bvalid && m_bready) begin
            m_bvalid <= 1'b0;
        end
    end
end

task axi_write;
    input [31:0] addr;
    input [31:0] data;
    begin
        @(posedge clk);
        s_awaddr <= addr;
        s_wdata <= data;
        s_awvalid <= 1'b1;
        s_wvalid <= 1'b1;
        while (!(s_awready && s_wready)) @(posedge clk);
        @(posedge clk);
        s_awvalid <= 1'b0;
        s_wvalid <= 1'b0;
        s_bready <= 1'b1;
        while (!s_bvalid) @(posedge clk);
        @(posedge clk);
        s_bready <= 1'b0;
    end
endtask

task axi_read;
    input [31:0] addr;
    output [31:0] data;
    begin
        @(posedge clk);
        s_araddr <= addr;
        s_arvalid <= 1'b1;
        while (!s_arready) @(posedge clk);
        @(posedge clk);
        s_arvalid <= 1'b0;
        s_rready <= 1'b1;
        while (!s_rvalid) @(posedge clk);
        data = s_rdata;
        @(posedge clk);
        s_rready <= 1'b0;
    end
endtask

task dma_copy;
    input [31:0] src;
    input [31:0] dst;
    input [31:0] words;
    reg [31:0] status;
    integer timeout;
    begin
        axi_write(REG_DMA_CTRL, 32'h2);
        axi_write(REG_DMA_SRC, src);
        axi_write(REG_DMA_DST, dst);
        axi_write(REG_DMA_WORDS, words);
        axi_write(REG_DMA_CTRL, 32'h1);
        timeout = 10000;
        status = 32'b0;
        while (((status & 32'h2) == 0) && timeout > 0) begin
            axi_read(REG_DMA_STAT, status);
            timeout = timeout - 1;
        end
        if (timeout == 0 || (status & 32'h4) != 0) begin
            $display("[DMA_TB] FAIL: dma status=%h", status);
            $finish;
        end
    end
endtask

initial begin
    clk = 1'b0;
    rstn = 1'b0;
    s_awid = 5'b0; s_awaddr = 32'b0; s_awlen = 8'b0; s_awsize = 3'b010; s_awburst = 2'b01;
    s_awlock = 1'b0; s_awcache = 4'b0; s_awprot = 3'b0; s_awvalid = 1'b0;
    s_wdata = 32'b0; s_wstrb = 4'hf; s_wlast = 1'b1; s_wvalid = 1'b0; s_bready = 1'b0;
    s_arid = 5'b0; s_araddr = 32'b0; s_arlen = 8'b0; s_arsize = 3'b010; s_arburst = 2'b01;
    s_arlock = 1'b0; s_arcache = 4'b0; s_arprot = 3'b0; s_arvalid = 1'b0; s_rready = 1'b0;
    for (i = 0; i < 256; i = i + 1) ext_mem[i] = 32'h0;
    repeat (8) @(posedge clk);
    rstn = 1'b1;
    repeat (4) @(posedge clk);

    ext_mem[0] = 32'h44332211;
    ext_mem[1] = 32'h88776655;
    ext_mem[2] = 32'hccbbaa99;
    ext_mem[3] = 32'h00ffeedd;
    $display("[DMA_TB] copy ExtRAM to conv input SRAM");
    dma_copy(EXT_BASE, CONV_INPUT, 4);

    mismatches = 0;
    if (dut.input_mem[0]  !== 8'h11) mismatches = mismatches + 1;
    if (dut.input_mem[1]  !== 8'h22) mismatches = mismatches + 1;
    if (dut.input_mem[14] !== 8'hff) mismatches = mismatches + 1;
    if (dut.input_mem[15] !== 8'h00) mismatches = mismatches + 1;

    dut.output_mem[0] = 32'h12345678;
    dut.output_mem[1] = 32'h9abcdef0;
    $display("[DMA_TB] copy conv output SRAM to ExtRAM");
    dma_copy(CONV_OUTPUT, EXT_BASE + 32'h40, 2);
    if (ext_mem[16] !== 32'h12345678) mismatches = mismatches + 1;
    if (ext_mem[17] !== 32'h9abcdef0) mismatches = mismatches + 1;

    if (mismatches == 0) begin
        $display("[DMA_TB] PASS: AXI master DMA copied ExtRAM <-> conv local SRAM");
    end else begin
        $display("[DMA_TB] FAIL: mismatches=%0d", mismatches);
    end
    $finish;
end

endmodule