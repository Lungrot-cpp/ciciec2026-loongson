`timescale 1ns / 1ps

module person_count_core #(
    parameter MAX_DET = 64
) (
    input             clk,
    input             resetn,

    input             start,
    output reg        busy,
    output reg        done,
    output reg [15:0] person_count,

    input             cfg_we,
    input      [11:0] cfg_addr,
    input      [31:0] cfg_wdata,

    input      [11:0] rd_addr,
    output reg [31:0] rd_data
);

localparam [9:0] REG_CTRL        = 10'h000;
localparam [9:0] REG_STATUS      = 10'h001;
localparam [9:0] REG_DET_NUM     = 10'h002;
localparam [9:0] REG_CONF_THRES  = 10'h003;
localparam [9:0] REG_PERSON_CLS  = 10'h004;
localparam [9:0] REG_COUNT       = 10'h005;
localparam [9:0] REG_SCAN_INDEX  = 10'h006;
localparam [9:0] REG_CYCLES      = 10'h007;
localparam [9:0] DET_BASE_WORD   = 10'h040;

wire [9:0] cfg_word_addr = cfg_addr[11:2];
wire [9:0] rd_word_addr  = rd_addr[11:2];
wire       cfg_det_sel   = (cfg_word_addr >= DET_BASE_WORD);
wire       rd_det_sel    = (rd_word_addr  >= DET_BASE_WORD);
wire [9:0] cfg_det_word  = cfg_word_addr - DET_BASE_WORD;
wire [9:0] rd_det_word   = rd_word_addr  - DET_BASE_WORD;
wire [5:0] cfg_det_idx   = cfg_det_word[9:2];
wire [5:0] rd_det_idx    = rd_det_word[9:2];
wire [1:0] cfg_det_field = cfg_det_word[1:0];
wire [1:0] rd_det_field  = rd_det_word[1:0];
wire       cfg_det_valid = cfg_det_sel && (cfg_det_idx < MAX_DET);
wire       rd_det_valid  = rd_det_sel  && (rd_det_idx  < MAX_DET);
wire       sw_start      = start || (cfg_we && (cfg_word_addr == REG_CTRL) && cfg_wdata[0]);

reg [15:0] det_num;
reg [15:0] conf_threshold;
reg [7:0]  person_class;
reg [6:0]  scan_index;
reg [31:0] cycle_count;

reg        det_valid [0:MAX_DET-1];
reg [7:0]  det_class [0:MAX_DET-1];
reg [15:0] det_conf  [0:MAX_DET-1];
reg [15:0] det_x1    [0:MAX_DET-1];
reg [15:0] det_y1    [0:MAX_DET-1];
reg [15:0] det_x2    [0:MAX_DET-1];
reg [15:0] det_y2    [0:MAX_DET-1];

integer clear_i;

always @(posedge clk) begin
    if (!resetn) begin
        busy <= 1'b0;
        done <= 1'b0;
        person_count <= 16'd0;
        det_num <= 16'd0;
        conf_threshold <= 16'd250;
        person_class <= 8'd0;
        scan_index <= 7'd0;
        cycle_count <= 32'd0;
        for (clear_i = 0; clear_i < MAX_DET; clear_i = clear_i + 1) begin
            det_valid[clear_i] <= 1'b0;
            det_class[clear_i] <= 8'd0;
            det_conf[clear_i] <= 16'd0;
            det_x1[clear_i] <= 16'd0;
            det_y1[clear_i] <= 16'd0;
            det_x2[clear_i] <= 16'd0;
            det_y2[clear_i] <= 16'd0;
        end
    end else begin
        if (cfg_we && !busy) begin
            case (cfg_word_addr)
                REG_CTRL: begin
                    if (cfg_wdata[1]) begin
                        done <= 1'b0;
                        person_count <= 16'd0;
                    end
                end
                REG_DET_NUM: begin
                    det_num <= (cfg_wdata[15:0] > MAX_DET) ? MAX_DET : cfg_wdata[15:0];
                end
                REG_CONF_THRES: begin
                    conf_threshold <= cfg_wdata[15:0];
                end
                REG_PERSON_CLS: begin
                    person_class <= cfg_wdata[7:0];
                end
                default: begin
                    if (cfg_det_valid) begin
                        case (cfg_det_field)
                            2'd0: begin
                                det_valid[cfg_det_idx] <= cfg_wdata[31];
                                det_class[cfg_det_idx] <= cfg_wdata[23:16];
                                det_conf[cfg_det_idx] <= cfg_wdata[15:0];
                            end
                            2'd1: begin
                                det_x1[cfg_det_idx] <= cfg_wdata[31:16];
                                det_y1[cfg_det_idx] <= cfg_wdata[15:0];
                            end
                            2'd2: begin
                                det_x2[cfg_det_idx] <= cfg_wdata[31:16];
                                det_y2[cfg_det_idx] <= cfg_wdata[15:0];
                            end
                            default: begin
                            end
                        endcase
                    end
                end
            endcase
        end

        if (sw_start && !busy) begin
            busy <= 1'b1;
            done <= 1'b0;
            person_count <= 16'd0;
            scan_index <= 7'd0;
            cycle_count <= 32'd0;
        end else if (busy) begin
            cycle_count <= cycle_count + 32'd1;
            if (scan_index < det_num[6:0]) begin
                if (det_valid[scan_index] &&
                    (det_class[scan_index] == person_class) &&
                    (det_conf[scan_index] >= conf_threshold)) begin
                    person_count <= person_count + 16'd1;
                end
                scan_index <= scan_index + 7'd1;
            end else begin
                busy <= 1'b0;
                done <= 1'b1;
            end
        end
    end
end

always @(*) begin
    rd_data = 32'd0;
    case (rd_word_addr)
        REG_CTRL:       rd_data = 32'd0;
        REG_STATUS:     rd_data = {29'd0, 1'b0, done, busy};
        REG_DET_NUM:    rd_data = {16'd0, det_num};
        REG_CONF_THRES: rd_data = {16'd0, conf_threshold};
        REG_PERSON_CLS: rd_data = {24'd0, person_class};
        REG_COUNT:      rd_data = {16'd0, person_count};
        REG_SCAN_INDEX: rd_data = {25'd0, scan_index};
        REG_CYCLES:     rd_data = cycle_count;
        default: begin
            if (rd_det_valid) begin
                case (rd_det_field)
                    2'd0: rd_data = {det_valid[rd_det_idx], 7'd0, det_class[rd_det_idx], det_conf[rd_det_idx]};
                    2'd1: rd_data = {det_x1[rd_det_idx], det_y1[rd_det_idx]};
                    2'd2: rd_data = {det_x2[rd_det_idx], det_y2[rd_det_idx]};
                    default: rd_data = 32'd0;
                endcase
            end
        end
    endcase
end

endmodule

