`timescale 1ns / 1ps
module tb_conv2d_int8_pipeline;

`include "yolov5n_first_conv_cfg.vh"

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

localparam L1_IN_W = 8;
localparam L1_IN_H = 8;
localparam L1_IN_C = 16;
localparam L1_OUT_C = 8;
localparam L1_KERNEL = 3;
localparam L1_STRIDE = 1;
localparam L1_PAD = 1;
localparam L1_OUT_W = 8;
localparam L1_OUT_H = 8;
localparam L1_INPUT_WORDS = 256;
localparam L1_WEIGHT_WORDS = 288;
localparam L1_BIAS_WORDS = 8;
localparam L1_OUTPUT_WORDS = 512;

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

reg [31:0] y5_input_words [0:Y5_INPUT_WORDS-1];
reg [31:0] y5_weight_words [0:Y5_WEIGHT_WORDS-1];
reg [31:0] y5_bias_words [0:Y5_BIAS_WORDS-1];
reg [31:0] y5_expected_words [0:Y5_OUTPUT_WORDS-1];
reg [31:0] fmap_a [0:2047];
reg [31:0] fmap_b [0:2047];
reg [31:0] fmap_c [0:L1_INPUT_WORDS-1];
reg [31:0] l1_weight_words [0:L1_WEIGHT_WORDS-1];
reg [31:0] l1_bias_words [0:L1_BIAS_WORDS-1];

integer i;
integer y;
integer x;
integer c;
integer oc;
integer ic;
integer kh;
integer kw;
integer errors;
integer shown;
integer idx;
integer word;
integer lane;
reg [31:0] rd;
reg signed [31:0] signed_tmp;

conv2d_int8_axi_slave #(
    .INPUT_BYTES(4096),
    .WEIGHT_BYTES(8192),
    .OUT_WORDS(2048),
    .BIAS_WORDS(64)
) dut (
    .aclk(clk), .aresetn(resetn),
    .s_awid(awid), .s_awaddr(awaddr), .s_awlen(awlen), .s_awsize(awsize),
    .s_awburst(awburst), .s_awlock(awlock), .s_awcache(awcache), .s_awprot(awprot),
    .s_awvalid(awvalid), .s_awready(awready),
    .s_wdata(wdata), .s_wstrb(wstrb), .s_wlast(wlast), .s_wvalid(wvalid), .s_wready(wready),
    .s_bid(bid), .s_bresp(bresp), .s_bvalid(bvalid), .s_bready(bready),
    .s_arid(arid), .s_araddr(araddr), .s_arlen(arlen), .s_arsize(arsize),
    .s_arburst(arburst), .s_arlock(arlock), .s_arcache(arcache), .s_arprot(arprot),
    .s_arvalid(arvalid), .s_arready(arready),
    .s_rid(rid), .s_rresp(rresp), .s_rdata(rdata), .s_rlast(rlast), .s_rvalid(rvalid), .s_rready(rready)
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

task wait_done;
    integer timeout;
    begin
        timeout = 0;
        rd = 32'd0;
        while (rd[1] == 1'b0 && timeout < 500000) begin
            axi_read(REG_STATUS, rd);
            timeout = timeout + 1;
        end
        if (timeout >= 500000) begin
            $display("[PIPE_TB] FAIL: timeout waiting for conv done");
            $finish;
        end
    end
endtask

function signed [31:0] s8_from_word;
    input [31:0] packed_word;
    input integer lane_no;
    reg [7:0] value;
    begin
        value = (packed_word >> (lane_no * 8)) & 8'hff;
        s8_from_word = value[7] ? {24'hffffff, value} : {24'h000000, value};
    end
endfunction

function signed [31:0] get_fmap_c_s8;
    input integer byte_index;
    begin
        get_fmap_c_s8 = s8_from_word(fmap_c[byte_index / 4], byte_index % 4);
    end
endfunction

function signed [31:0] get_l1_weight_s8;
    input integer byte_index;
    begin
        get_l1_weight_s8 = s8_from_word(l1_weight_words[byte_index / 4], byte_index % 4);
    end
endfunction

function signed [31:0] clamp_shift10_s8;
    input signed [31:0] value;
    reg signed [31:0] rounded;
    begin
        if (value >= 0) rounded = (value + 32'sd512) >>> 10;
        else rounded = -(((-value) + 32'sd512) >>> 10);
        if (rounded > 127) rounded = 127;
        if (rounded < -128) rounded = -128;
        clamp_shift10_s8 = rounded;
    end
endfunction

function signed [31:0] l1_expected_one;
    input integer out_c;
    input integer out_y;
    input integer out_x;
    integer fic;
    integer fkh;
    integer fkw;
    integer iy;
    integer ix;
    integer in_index;
    integer wt_index;
    reg signed [31:0] acc;
    begin
        acc = $signed(l1_bias_words[out_c]);
        for (fic = 0; fic < L1_IN_C; fic = fic + 1) begin
            for (fkh = 0; fkh < L1_KERNEL; fkh = fkh + 1) begin
                for (fkw = 0; fkw < L1_KERNEL; fkw = fkw + 1) begin
                    iy = out_y + fkh - L1_PAD;
                    ix = out_x + fkw - L1_PAD;
                    if (iy >= 0 && iy < L1_IN_H && ix >= 0 && ix < L1_IN_W) begin
                        in_index = ((iy * L1_IN_W + ix) * L1_IN_C) + fic;
                        wt_index = (((out_c * L1_IN_C + fic) * L1_KERNEL + fkh) * L1_KERNEL) + fkw;
                        acc = acc + get_fmap_c_s8(in_index) * get_l1_weight_s8(wt_index);
                    end
                end
            end
        end
        l1_expected_one = acc;
    end
endfunction

initial begin
    clk = 1'b0;
    resetn = 1'b0;
    awid = 5'd0; awaddr = 32'd0; awlen = 8'd0; awsize = 3'd2; awburst = 2'd1;
    awlock = 1'b0; awcache = 4'd0; awprot = 3'd0; awvalid = 1'b0;
    wdata = 32'd0; wstrb = 4'hf; wlast = 1'b1; wvalid = 1'b0; bready = 1'b1;
    arid = 5'd0; araddr = 32'd0; arlen = 8'd0; arsize = 3'd2; arburst = 2'd1;
    arlock = 1'b0; arcache = 4'd0; arprot = 3'd0; arvalid = 1'b0; rready = 1'b1;
    errors = 0; shown = 0;

    $readmemh("input_words.mem", y5_input_words);
    $readmemh("weight_words.mem", y5_weight_words);
    $readmemh("bias_words.mem", y5_bias_words);
    $readmemh("expected_words.mem", y5_expected_words);

    for (i = 0; i < 2048; i = i + 1) begin
        fmap_a[i] = 32'd0;
        fmap_b[i] = 32'd0;
    end
    for (i = 0; i < L1_INPUT_WORDS; i = i + 1) fmap_c[i] = 32'd0;
    for (i = 0; i < Y5_INPUT_WORDS; i = i + 1) fmap_a[i] = y5_input_words[i];
    for (i = 0; i < L1_WEIGHT_WORDS; i = i + 1) l1_weight_words[i] = 32'd0;
    for (oc = 0; oc < L1_OUT_C; oc = oc + 1) begin
        l1_bias_words[oc] = oc - 4;
        for (ic = 0; ic < L1_IN_C; ic = ic + 1) begin
            for (kh = 0; kh < L1_KERNEL; kh = kh + 1) begin
                for (kw = 0; kw < L1_KERNEL; kw = kw + 1) begin
                    idx = (((oc * L1_IN_C + ic) * L1_KERNEL + kh) * L1_KERNEL) + kw;
                    word = idx / 4;
                    lane = idx % 4;
                    l1_weight_words[word] = l1_weight_words[word] | ((((oc * 17 + ic * 7 + kh * 5 + kw * 3 + 11) % 11) - 5) & 8'hff) << (lane * 8);
                end
            end
        end
    end

    repeat (8) @(posedge clk);
    resetn = 1'b1;
    repeat (4) @(posedge clk);

    axi_read(REG_VERSION, rd);
    if (rd != 32'h43324931) begin
        $display("[PIPE_TB] FAIL: bad version %08x", rd);
        $finish;
    end

    $display("[PIPE_TB] L0 start: YOLOv5n first conv, external fmap A -> B");
    axi_write(REG_IN_W, Y5_IN_W); axi_write(REG_IN_H, Y5_IN_H); axi_write(REG_IN_C, Y5_IN_C);
    axi_write(REG_OUT_C, Y5_OUT_C); axi_write(REG_KERNEL, Y5_KERNEL); axi_write(REG_STRIDE, Y5_STRIDE);
    axi_write(REG_PAD, Y5_PAD); axi_write(REG_OUT_W, Y5_OUT_W); axi_write(REG_OUT_H, Y5_OUT_H);
    for (i = 0; i < Y5_INPUT_WORDS; i = i + 1) axi_write(INPUT_BASE + (i << 2), fmap_a[i]);
    for (i = 0; i < Y5_WEIGHT_WORDS; i = i + 1) axi_write(WEIGHT_BASE + (i << 2), y5_weight_words[i]);
    for (i = 0; i < Y5_BIAS_WORDS; i = i + 1) axi_write(BIAS_BASE + (i << 2), y5_bias_words[i]);
    axi_write(REG_CTRL, 32'd3);
    wait_done;
    for (i = 0; i < Y5_OUTPUT_WORDS; i = i + 1) begin
        axi_read(OUTPUT_BASE + (i << 2), fmap_b[i]);
        if (fmap_b[i] !== y5_expected_words[i]) begin
            errors = errors + 1;
            if (shown < 8) begin
                $display("[PIPE_TB] L0 mismatch[%0d] got=%0d expected=%0d", i, $signed(fmap_b[i]), $signed(y5_expected_words[i]));
                shown = shown + 1;
            end
        end
    end
    $display("[PIPE_TB] L0 mismatches=%0d", errors);

    for (y = 0; y < L1_IN_H; y = y + 1) begin
        for (x = 0; x < L1_IN_W; x = x + 1) begin
            for (c = 0; c < L1_IN_C; c = c + 1) begin
                idx = (y * L1_IN_W + x) * L1_IN_C + c;
                word = idx / 4;
                lane = idx % 4;
                signed_tmp = clamp_shift10_s8($signed(fmap_b[(c * L1_IN_H + y) * L1_IN_W + x]));
                fmap_c[word] = (fmap_c[word] & ~(32'hff << (lane * 8))) | ((signed_tmp[7:0] & 8'hff) << (lane * 8));
            end
        end
    end
    $display("[PIPE_TB] requantized L0 output to L1 NHWC input");

    $display("[PIPE_TB] L1 start: synthetic 3x3 conv, external fmap C -> A");
    axi_write(REG_IN_W, L1_IN_W); axi_write(REG_IN_H, L1_IN_H); axi_write(REG_IN_C, L1_IN_C);
    axi_write(REG_OUT_C, L1_OUT_C); axi_write(REG_KERNEL, L1_KERNEL); axi_write(REG_STRIDE, L1_STRIDE);
    axi_write(REG_PAD, L1_PAD); axi_write(REG_OUT_W, L1_OUT_W); axi_write(REG_OUT_H, L1_OUT_H);
    for (i = 0; i < L1_INPUT_WORDS; i = i + 1) axi_write(INPUT_BASE + (i << 2), fmap_c[i]);
    for (i = 0; i < L1_WEIGHT_WORDS; i = i + 1) axi_write(WEIGHT_BASE + (i << 2), l1_weight_words[i]);
    for (i = 0; i < L1_BIAS_WORDS; i = i + 1) axi_write(BIAS_BASE + (i << 2), l1_bias_words[i]);
    axi_write(REG_CTRL, 32'd3);
    wait_done;
    for (i = 0; i < L1_OUTPUT_WORDS; i = i + 1) begin
        axi_read(OUTPUT_BASE + (i << 2), fmap_a[i]);
    end

    for (oc = 0; oc < L1_OUT_C; oc = oc + 1) begin
        for (y = 0; y < L1_OUT_H; y = y + 1) begin
            for (x = 0; x < L1_OUT_W; x = x + 1) begin
                idx = (oc * L1_OUT_H + y) * L1_OUT_W + x;
                signed_tmp = l1_expected_one(oc, y, x);
                if (fmap_a[idx] !== signed_tmp) begin
                    errors = errors + 1;
                    if (shown < 16) begin
                        $display("[PIPE_TB] L1 mismatch[%0d] got=%0d expected=%0d", idx, $signed(fmap_a[idx]), signed_tmp);
                        shown = shown + 1;
                    end
                end
            end
        end
    end

    if (errors == 0) begin
        $display("[PIPE_TB] PASS: two-layer schedule, feature-map storage, and DMA-style loads/stores matched golden outputs");
    end else begin
        $display("[PIPE_TB] FAIL: total mismatches=%0d", errors);
    end
    $finish;
end

endmodule
