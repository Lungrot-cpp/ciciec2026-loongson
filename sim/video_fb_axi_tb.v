`timescale 1ns / 1ps

module tb_video_fb_axi;

reg clk = 1'b0;
reg resetn = 1'b0;
always #5 clk = ~clk;

reg [4:0] awid = 5'b0;
reg [31:0] awaddr = 32'b0;
reg awvalid = 1'b0;
wire awready;
reg [31:0] wdata = 32'b0;
reg [3:0] wstrb = 4'b0;
reg wlast = 1'b0;
reg wvalid = 1'b0;
wire wready;
wire [4:0] bid;
wire [1:0] bresp;
wire bvalid;
reg bready = 1'b0;
reg [4:0] arid = 5'b0;
reg [31:0] araddr = 32'b0;
reg arvalid = 1'b0;
wire arready;
wire [4:0] rid;
wire [1:0] rresp;
wire [31:0] rdata;
wire rlast;
wire rvalid;
reg rready = 1'b0;
wire video_clk;
wire [2:0] video_red;
wire [2:0] video_green;
wire [1:0] video_blue;
wire video_hsync;
wire video_vsync;
wire video_de;

video_fb_axi #(
    .FB_WIDTH(320),
    .FB_HEIGHT(240),
    .FB_WORDS(19200)
) dut (
    .aclk(clk),
    .aresetn(resetn),
    .s_awid(awid),
    .s_awaddr(awaddr),
    .s_awlen(8'b0),
    .s_awsize(3'b010),
    .s_awburst(2'b01),
    .s_awlock(1'b0),
    .s_awcache(4'b0),
    .s_awprot(3'b0),
    .s_awvalid(awvalid),
    .s_awready(awready),
    .s_wdata(wdata),
    .s_wstrb(wstrb),
    .s_wlast(wlast),
    .s_wvalid(wvalid),
    .s_wready(wready),
    .s_bid(bid),
    .s_bresp(bresp),
    .s_bvalid(bvalid),
    .s_bready(bready),
    .s_arid(arid),
    .s_araddr(araddr),
    .s_arlen(8'b0),
    .s_arsize(3'b010),
    .s_arburst(2'b01),
    .s_arlock(1'b0),
    .s_arcache(4'b0),
    .s_arprot(3'b0),
    .s_arvalid(arvalid),
    .s_arready(arready),
    .s_rid(rid),
    .s_rresp(rresp),
    .s_rdata(rdata),
    .s_rlast(rlast),
    .s_rvalid(rvalid),
    .s_rready(rready),
    .video_clk(video_clk),
    .video_red(video_red),
    .video_green(video_green),
    .video_blue(video_blue),
    .video_hsync(video_hsync),
    .video_vsync(video_vsync),
    .video_de(video_de)
);

task axi_write;
    input [31:0] address;
    input [31:0] value;
    begin
        @(negedge clk);
        awaddr = address;
        awvalid = 1'b1;
        wdata = value;
        wstrb = 4'hf;
        wlast = 1'b1;
        wvalid = 1'b1;
        bready = 1'b1;
        @(posedge clk);
        while (!(awready && wready)) @(posedge clk);
        @(negedge clk);
        awvalid = 1'b0;
        wvalid = 1'b0;
        wlast = 1'b0;
        while (!bvalid) @(posedge clk);
        @(negedge clk);
        bready = 1'b0;
    end
endtask

task axi_read;
    input [31:0] address;
    output [31:0] value;
    begin
        @(negedge clk);
        araddr = address;
        arvalid = 1'b1;
        rready = 1'b1;
        @(posedge clk);
        while (!arready) @(posedge clk);
        @(negedge clk);
        arvalid = 1'b0;
        while (!rvalid) @(posedge clk);
        value = rdata;
        @(negedge clk);
        rready = 1'b0;
    end
endtask

reg [31:0] value;

initial begin
    repeat (8) @(posedge clk);
    resetn = 1'b1;
    repeat (8) @(posedge clk);

    axi_read(32'h00000018, value);
    if (value != 32'h00000003) begin
        $display("VIDEO_FB_FAIL caps=%08x", value);
        $finish;
    end

    axi_write(32'h00030000, 32'h44332211);
    if (dut.fb1_words[0] != 32'h44332211) begin
        $display("VIDEO_FB_FAIL fb1=%08x", dut.fb1_words[0]);
        $finish;
    end

    axi_write(32'h00000004, 32'h00000003);
    repeat (4) @(posedge video_clk);
    @(negedge video_clk);
    dut.h_cnt = 10'd799;
    dut.v_cnt = 10'd524;
    @(posedge video_clk);
    repeat (8) @(posedge clk);

    axi_read(32'h00000010, value);
    if (value[1:0] != 2'b01) begin
        $display("VIDEO_FB_FAIL status=%08x", value);
        $finish;
    end

    $display("VIDEO_FB_PASS status=%08x", value);
    $finish;
end

endmodule
