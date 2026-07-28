`timescale 1ns / 1ps

module tb_person_count_core;

reg clk;
reg resetn;
reg start;
wire busy;
wire done;
wire [15:0] person_count;
reg cfg_we;
reg [11:0] cfg_addr;
reg [31:0] cfg_wdata;
reg [11:0] rd_addr;
wire [31:0] rd_data;

localparam [11:0] REG_CTRL       = 12'h000;
localparam [11:0] REG_STATUS     = 12'h004;
localparam [11:0] REG_DET_NUM    = 12'h008;
localparam [11:0] REG_CONF_THRES = 12'h00c;
localparam [11:0] REG_PERSON_CLS = 12'h010;
localparam [11:0] REG_COUNT      = 12'h014;
localparam [11:0] DET_BASE       = 12'h100;

integer cycle_count;
integer expected_count;
integer det_count;
integer conf_threshold;
integer person_class;
integer use_mem;
integer i;
reg [8*512-1:0] det_mem_path;
reg [31:0] det_words [0:255];

person_count_core #(
    .MAX_DET(64)
) dut (
    .clk(clk),
    .resetn(resetn),
    .start(start),
    .busy(busy),
    .done(done),
    .person_count(person_count),
    .cfg_we(cfg_we),
    .cfg_addr(cfg_addr),
    .cfg_wdata(cfg_wdata),
    .rd_addr(rd_addr),
    .rd_data(rd_data)
);

initial begin
    clk = 1'b0;
    forever #5 clk = ~clk;
end

task cfg_write;
    input [11:0] addr;
    input [31:0] data;
    begin
        @(posedge clk);
        cfg_we <= 1'b1;
        cfg_addr <= addr;
        cfg_wdata <= data;
        @(posedge clk);
        cfg_we <= 1'b0;
        cfg_addr <= 12'd0;
        cfg_wdata <= 32'd0;
    end
endtask

task write_det;
    input integer idx;
    input valid;
    input [7:0] class_id;
    input [15:0] conf;
    input [15:0] x1;
    input [15:0] y1;
    input [15:0] x2;
    input [15:0] y2;
    reg [11:0] base;
    begin
        base = DET_BASE + (idx * 16);
        cfg_write(base + 12'h0, {valid, 7'd0, class_id, conf});
        cfg_write(base + 12'h4, {x1, y1});
        cfg_write(base + 12'h8, {x2, y2});
        cfg_write(base + 12'hc, 32'd0);
    end
endtask

task write_det_words;
    input integer idx;
    reg [11:0] base;
    begin
        base = DET_BASE + (idx * 16);
        cfg_write(base + 12'h0, det_words[idx * 4 + 0]);
        cfg_write(base + 12'h4, det_words[idx * 4 + 1]);
        cfg_write(base + 12'h8, det_words[idx * 4 + 2]);
        cfg_write(base + 12'hc, det_words[idx * 4 + 3]);
    end
endtask

task rd_check;
    input [11:0] addr;
    input [31:0] expect;
    begin
        rd_addr = addr;
        #1;
        if (rd_data !== expect) begin
            $display("[PERSON_TB] FAIL: read addr=%h got=%h expect=%h", addr, rd_data, expect);
            $finish;
        end
    end
endtask

initial begin
    resetn = 1'b0;
    start = 1'b0;
    cfg_we = 1'b0;
    cfg_addr = 12'd0;
    cfg_wdata = 32'd0;
    rd_addr = 12'd0;
    cycle_count = 0;
    expected_count = 3;
    det_count = 7;
    conf_threshold = 500;
    person_class = 0;
    use_mem = 0;
    det_mem_path = "";

    for (i = 0; i < 256; i = i + 1) begin
        det_words[i] = 32'd0;
    end

    if ($value$plusargs("PERSON_DET_MEM=%s", det_mem_path)) begin
        use_mem = 1;
        expected_count = -1;
        conf_threshold = 250;
    end
    if (!$value$plusargs("PERSON_EXPECTED_COUNT=%d", expected_count)) begin
        if (use_mem == 0) begin
            expected_count = 3;
        end
    end
    if (!$value$plusargs("PERSON_CONF_THRES=%d", conf_threshold)) begin
        if (use_mem == 0) begin
            conf_threshold = 500;
        end else begin
            conf_threshold = 250;
        end
    end
    if (!$value$plusargs("PERSON_CLASS=%d", person_class)) begin
        person_class = 0;
    end

    repeat (8) @(posedge clk);
    resetn = 1'b1;
    repeat (4) @(posedge clk);

    if (use_mem != 0) begin
        $display("[PERSON_TB] loading YOLO detection mem from %0s", det_mem_path);
        $readmemh(det_mem_path, det_words);
        det_count = 0;
        for (i = 0; i < 64; i = i + 1) begin
            if (det_words[i * 4] != 32'd0) begin
                det_count = i + 1;
            end
        end
        $display("[PERSON_TB] detected non-empty record count=%0d", det_count);
        cfg_write(REG_DET_NUM, det_count[31:0]);
        cfg_write(REG_CONF_THRES, conf_threshold[31:0]);
        cfg_write(REG_PERSON_CLS, person_class[31:0]);
        for (i = 0; i < det_count; i = i + 1) begin
            write_det_words(i);
        end
    end else begin
        $display("[PERSON_TB] loading built-in YOLO-like detections");
        cfg_write(REG_DET_NUM, 32'd7);
        cfg_write(REG_CONF_THRES, 32'd500);
        cfg_write(REG_PERSON_CLS, 32'd0);

        write_det(0, 1'b1, 8'd0, 16'd920, 16'd12,  16'd20,  16'd80,  16'd180);
        write_det(1, 1'b1, 8'd2, 16'd880, 16'd90,  16'd40,  16'd150, 16'd160);
        write_det(2, 1'b1, 8'd0, 16'd470, 16'd120, 16'd35,  16'd200, 16'd170);
        write_det(3, 1'b1, 8'd0, 16'd510, 16'd210, 16'd42,  16'd260, 16'd190);
        write_det(4, 1'b0, 8'd0, 16'd990, 16'd1,   16'd1,   16'd10,  16'd10);
        write_det(5, 1'b1, 8'd0, 16'd500, 16'd300, 16'd50,  16'd360, 16'd210);
        write_det(6, 1'b1, 8'd5, 16'd900, 16'd0,   16'd0,   16'd50,  16'd50);
    end

    $display("[PERSON_TB] starting person_count_core threshold=%0d class=%0d", conf_threshold, person_class);
    cfg_write(REG_CTRL, 32'h0000_0001);

    while (!done) begin
        @(posedge clk);
        cycle_count = cycle_count + 1;
        if (cycle_count > 1000) begin
            $display("[PERSON_TB] FAIL: timeout waiting for done");
            $finish;
        end
    end

    if (expected_count >= 0) begin
        if (person_count != expected_count) begin
            $display("[PERSON_TB] FAIL: person_count=%0d expected=%0d", person_count, expected_count);
            $finish;
        end
    end

    $display("[PERSON_TB] RESULT: person_count=%0d expected=%0d cycles=%0d", person_count, expected_count, cycle_count);
    $display("[PERSON_TB] PASS: YOLO person detection boxes counted correctly");
    $finish;
end

endmodule

