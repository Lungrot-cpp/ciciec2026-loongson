`timescale 1ns / 1ps
module tb_conv2d_int8_yolov5n;

`include "yolov5n_first_conv_cfg.vh"

reg clk;
reg resetn;

reg  [4:0]  awid;
reg  [31:0] awaddr;
reg  [7:0]  awlen;
reg  [2:0]  awsize;
reg  [1:0]  awburst;
reg         awlock;
reg  [3:0]  awcache;
reg  [2:0]  awprot;
reg         awvalid;
wire        awready;
reg  [31:0] wdata;
reg  [3:0]  wstrb;
reg         wlast;
reg         wvalid;
wire        wready;
wire [4:0]  bid;
wire [1:0]  bresp;
wire        bvalid;
reg         bready;
reg  [4:0]  arid;
reg  [31:0] araddr;
reg  [7:0]  arlen;
reg  [2:0]  arsize;
reg  [1:0]  arburst;
reg         arlock;
reg  [3:0]  arcache;
reg  [2:0]  arprot;
reg         arvalid;
wire        arready;
wire [4:0]  rid;
wire [1:0]  rresp;
wire [31:0] rdata;
wire        rlast;
wire        rvalid;
reg         rready;

localparam REG_CTRL    = 32'h0000;
localparam REG_STATUS  = 32'h0004;
localparam REG_IN_W    = 32'h0008;
localparam REG_IN_H    = 32'h000c;
localparam REG_IN_C    = 32'h0010;
localparam REG_OUT_C   = 32'h0014;
localparam REG_KERNEL  = 32'h0018;
localparam REG_STRIDE  = 32'h001c;
localparam REG_PAD     = 32'h0020;
localparam REG_OUT_W   = 32'h0024;
localparam REG_OUT_H   = 32'h0028;
localparam REG_VERSION = 32'h0030;
localparam INPUT_BASE  = 32'h1000;
localparam WEIGHT_BASE = 32'h4000;
localparam BIAS_BASE   = 32'h8000;
localparam OUTPUT_BASE = 32'hc000;

reg [31:0] input_words [0:Y5_INPUT_WORDS-1];
reg [31:0] weight_words [0:Y5_WEIGHT_WORDS-1];
reg [31:0] bias_words [0:Y5_BIAS_WORDS-1];
reg [31:0] expected_words [0:Y5_OUTPUT_WORDS-1];

integer i;
integer timeout;
integer errors;
integer shown;
reg [31:0] rd;

conv2d_int8_axi_slave #(
    .INPUT_BYTES(Y5_INPUT_BYTES),
    .WEIGHT_BYTES(Y5_WEIGHT_BYTES),
    .OUT_WORDS(Y5_OUTPUT_WORDS),
    .BIAS_WORDS(Y5_BIAS_WORDS)
) dut (
    .aclk(clk),
    .aresetn(resetn),
    .s_awid(awid),
    .s_awaddr(awaddr),
    .s_awlen(awlen),
    .s_awsize(awsize),
    .s_awburst(awburst),
    .s_awlock(awlock),
    .s_awcache(awcache),
    .s_awprot(awprot),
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
    .s_arlen(arlen),
    .s_arsize(arsize),
    .s_arburst(arburst),
    .s_arlock(arlock),
    .s_arcache(arcache),
    .s_arprot(arprot),
    .s_arvalid(arvalid),
    .s_arready(arready),
    .s_rid(rid),
    .s_rresp(rresp),
    .s_rdata(rdata),
    .s_rlast(rlast),
    .s_rvalid(rvalid),
    .s_rready(rready)
);

always #5 clk = ~clk;

task axi_write;
    input [31:0] addr;
    input [31:0] data;
    begin
        @(posedge clk);
        awaddr <= addr;
        wdata <= data;
        wstrb <= 4'hf;
        awvalid <= 1'b1;
        wvalid <= 1'b1;
        while (!(awready && wready)) @(posedge clk);
        @(posedge clk);
        awvalid <= 1'b0;
        wvalid <= 1'b0;
        while (!bvalid) @(posedge clk);
        @(posedge clk);
    end
endtask

task axi_read;
    input [31:0] addr;
    output [31:0] data;
    begin
        @(posedge clk);
        araddr <= addr;
        arvalid <= 1'b1;
        while (!arready) @(posedge clk);
        @(posedge clk);
        arvalid <= 1'b0;
        while (!rvalid) @(posedge clk);
        data = rdata;
        @(posedge clk);
    end
endtask

initial begin
    clk = 1'b0;
    resetn = 1'b0;
    awid = 5'd0;
    awaddr = 32'd0;
    awlen = 8'd0;
    awsize = 3'd2;
    awburst = 2'd1;
    awlock = 1'b0;
    awcache = 4'd0;
    awprot = 3'd0;
    awvalid = 1'b0;
    wdata = 32'd0;
    wstrb = 4'hf;
    wlast = 1'b1;
    wvalid = 1'b0;
    bready = 1'b1;
    arid = 5'd0;
    araddr = 32'd0;
    arlen = 8'd0;
    arsize = 3'd2;
    arburst = 2'd1;
    arlock = 1'b0;
    arcache = 4'd0;
    arprot = 3'd0;
    arvalid = 1'b0;
    rready = 1'b1;
    errors = 0;
    shown = 0;

    $readmemh("input_words.mem", input_words);
    $readmemh("weight_words.mem", weight_words);
    $readmemh("bias_words.mem", bias_words);
    $readmemh("expected_words.mem", expected_words);

    repeat (8) @(posedge clk);
    resetn = 1'b1;
    repeat (4) @(posedge clk);

    axi_read(REG_VERSION, rd);
    if (rd != 32'h43324931) begin
        $display("[Y5_FIRST_CONV_TB] FAIL: bad version %08x", rd);
        $finish;
    end

    axi_write(REG_IN_W, Y5_IN_W);
    axi_write(REG_IN_H, Y5_IN_H);
    axi_write(REG_IN_C, Y5_IN_C);
    axi_write(REG_OUT_C, Y5_OUT_C);
    axi_write(REG_KERNEL, Y5_KERNEL);
    axi_write(REG_STRIDE, Y5_STRIDE);
    axi_write(REG_PAD, Y5_PAD);
    axi_write(REG_OUT_W, Y5_OUT_W);
    axi_write(REG_OUT_H, Y5_OUT_H);

    for (i = 0; i < Y5_INPUT_WORDS; i = i + 1) begin
        axi_write(INPUT_BASE + (i << 2), input_words[i]);
    end
    for (i = 0; i < Y5_WEIGHT_WORDS; i = i + 1) begin
        axi_write(WEIGHT_BASE + (i << 2), weight_words[i]);
    end
    for (i = 0; i < Y5_BIAS_WORDS; i = i + 1) begin
        axi_write(BIAS_BASE + (i << 2), bias_words[i]);
    end

    $display("[Y5_FIRST_CONV_TB] starting YOLOv5n first conv patch");
    $display("[Y5_FIRST_CONV_TB] in=%0dx%0dx%0d out=%0dx%0dx%0d k=%0d stride=%0d pad=%0d",
        Y5_IN_H, Y5_IN_W, Y5_IN_C, Y5_OUT_H, Y5_OUT_W, Y5_OUT_C, Y5_KERNEL, Y5_STRIDE, Y5_PAD);
    axi_write(REG_CTRL, 32'd3);

    timeout = 0;
    rd = 32'd0;
    while (rd[1] == 1'b0 && timeout < 300000) begin
        axi_read(REG_STATUS, rd);
        timeout = timeout + 1;
    end
    if (timeout >= 300000) begin
        $display("[Y5_FIRST_CONV_TB] FAIL: timeout");
        $finish;
    end

    for (i = 0; i < Y5_OUTPUT_WORDS; i = i + 1) begin
        axi_read(OUTPUT_BASE + (i << 2), rd);
        if (rd !== expected_words[i]) begin
            errors = errors + 1;
            if (shown < 12) begin
                $display("[Y5_FIRST_CONV_TB] mismatch out[%0d] got=%0d expected=%0d", i, $signed(rd), $signed(expected_words[i]));
                shown = shown + 1;
            end
        end
    end

    if (errors == 0) begin
        $display("[Y5_FIRST_CONV_TB] PASS: YOLOv5n first conv patch matched golden outputs");
    end else begin
        $display("[Y5_FIRST_CONV_TB] FAIL: mismatches=%0d", errors);
    end
    $finish;
end

endmodule
