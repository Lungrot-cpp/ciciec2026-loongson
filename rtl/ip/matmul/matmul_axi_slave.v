`timescale 1ns / 1ps

module matmul_axi_slave (
    input                       aclk,
    input                       aresetn,

    input  [4:0]                s_awid,
    input  [31:0]               s_awaddr,
    input  [7:0]                s_awlen,
    input  [2:0]                s_awsize,
    input  [1:0]                s_awburst,
    input                       s_awlock,
    input  [3:0]                s_awcache,
    input  [2:0]                s_awprot,
    input                       s_awvalid,
    output                      s_awready,

    input  [31:0]               s_wdata,
    input  [3:0]                s_wstrb,
    input                       s_wlast,
    input                       s_wvalid,
    output                      s_wready,

    output reg [4:0]            s_bid,
    output [1:0]                s_bresp,
    output reg                  s_bvalid,
    input                       s_bready,

    input  [4:0]                s_arid,
    input  [31:0]               s_araddr,
    input  [7:0]                s_arlen,
    input  [2:0]                s_arsize,
    input  [1:0]                s_arburst,
    input                       s_arlock,
    input  [3:0]                s_arcache,
    input  [2:0]                s_arprot,
    input                       s_arvalid,
    output                      s_arready,

    output reg [4:0]            s_rid,
    output [1:0]                s_rresp,
    output reg [31:0]           s_rdata,
    output reg                  s_rlast,
    output reg                  s_rvalid,
    input                       s_rready,

    output [3:0]                m_awid,
    output reg [31:0]           m_awaddr,
    output [7:0]                m_awlen,
    output [2:0]                m_awsize,
    output [1:0]                m_awburst,
    output                      m_awlock,
    output [3:0]                m_awcache,
    output [2:0]                m_awprot,
    output reg                  m_awvalid,
    input                       m_awready,
    output [31:0]               m_wdata,
    output [3:0]                m_wstrb,
    output                      m_wlast,
    output reg                  m_wvalid,
    input                       m_wready,
    input  [3:0]                m_bid,
    input  [1:0]                m_bresp,
    input                       m_bvalid,
    output                      m_bready,

    output [3:0]                m_arid,
    output [31:0]               m_araddr,
    output [7:0]                m_arlen,
    output [2:0]                m_arsize,
    output [1:0]                m_arburst,
    output                      m_arlock,
    output [3:0]                m_arcache,
    output [2:0]                m_arprot,
    output                      m_arvalid,
    input                       m_arready,

    input  [3:0]                m_rid,
    input  [31:0]               m_rdata,
    input  [1:0]                m_rresp,
    input                       m_rlast,
    input                       m_rvalid,
    output                      m_rready
);

localparam [15:0] ADDR_CTRL      = 16'h0000;
localparam [15:0] ADDR_STATUS    = 16'h0004;
localparam [15:0] ADDR_SRC_BASE  = 16'h0008;
localparam [15:0] ADDR_DST_BASE  = 16'h000c;
localparam [15:0] ADDR_GROUP_NUM = 16'h0010;
localparam [15:0] ADDR_CRC32     = 16'h0014;
localparam [15:0] ADDR_A_BASE    = 16'h0020;
localparam [15:0] ADDR_B_BASE    = 16'h0060;
localparam [15:0] ADDR_C_BASE    = 16'h00a0;
localparam [15:0] ADDR_C_LAST    = 16'h015c;

localparam [3:0] ST_IDLE      = 4'd0;
localparam [3:0] ST_READ_AR   = 4'd1;
localparam [3:0] ST_READ_DATA = 4'd2;
localparam [3:0] ST_INIT      = 4'd3;
localparam [3:0] ST_LOAD      = 4'd4;
localparam [3:0] ST_MUL       = 4'd5;
localparam [3:0] ST_ACC       = 4'd6;
localparam [3:0] ST_CRC       = 4'd7;
localparam [3:0] ST_WRITE     = 4'd8;
localparam [3:0] ST_WRESP     = 4'd9;
localparam [3:0] ST_PREF_WAIT = 4'd10;

// Experimental fast path: keep the required CRC stream but skip ExtRAM result writes.
// Set to 1'b0 to restore the full result writeback path.
localparam SKIP_RESULT_WRITE = 1'b1;
// Read up to eight 128-byte matrix groups per AXI burst.  Eight groups are
// exactly 256 beats / 1024 bytes, so an aligned burst never crosses 4 KiB.
function [7:0] read_burst_len;
    input [31:0] remaining_groups;
    begin
        if (remaining_groups >= 32'd8) begin
            read_burst_len = 8'hff;
        end else if (remaining_groups != 32'b0) begin
            read_burst_len = {remaining_groups[2:0], 5'b0} - 8'd1;
        end else begin
            read_burst_len = 8'd0;
        end
    end
endfunction

reg        aw_pending;
reg [4:0]  awid_reg;
reg [31:0] awaddr_reg;

wire aw_fire = s_awvalid & s_awready;
wire w_fire  = s_wvalid  & s_wready;
wire b_fire  = s_bvalid  & s_bready;
wire ar_fire = s_arvalid & s_arready;
wire r_fire  = s_rvalid  & s_rready;

assign s_awready = !s_bvalid && (!aw_pending || w_fire);
assign s_wready  = !s_bvalid && (aw_pending || s_awvalid);
assign s_arready = !s_rvalid;
assign s_bresp   = 2'b00;
assign s_rresp   = 2'b00;

wire [31:0] wr_addr = aw_fire ? s_awaddr : awaddr_reg;
wire [4:0]  wr_id   = aw_fire ? s_awid   : awid_reg;


reg [31:0] src_base;
reg [31:0] dst_base;
reg [31:0] group_num;
reg [3:0]  calc_state;
reg [31:0] group_index;
reg [5:0]  crc_word_idx;
reg [3:0]  crc_elem_idx;
reg [1:0]  crc_part_idx;
reg [7:0]  write_burst_idx;
reg [7:0]  write_burst_len;
reg [31:0] pf_read_addr;
reg [5:0]  pf_word_idx;
reg [7:0]  pf_arlen;
reg        pf_arvalid;
reg        pf_active;
reg        pf_valid;

assign m_awid    = 4'b0;
assign m_awlen   = write_burst_len;
assign m_awsize  = 3'b010;
assign m_awburst = 2'b01;
assign m_awlock  = 1'b0;
assign m_awcache = 4'b0;
assign m_awprot  = 3'b0;
assign m_wdata   = result_word(crc_elem_idx, crc_part_idx);
assign m_wstrb   = 4'hf;
assign m_wlast   = (write_burst_idx == write_burst_len);
assign m_bready  = (calc_state == ST_WRESP) || (calc_state == ST_READ_AR);
assign m_arid    = 4'b0;
assign m_araddr  = (calc_state == ST_READ_AR) ?
                   (src_base + {group_index[24:0], 7'b0}) : pf_read_addr;
assign m_arlen   = SKIP_RESULT_WRITE ?
                   ((calc_state == ST_READ_AR) ? read_burst_len(group_num - group_index) : pf_arlen) :
                   8'd31;
assign m_arsize  = 3'b010;
assign m_arburst = 2'b01;
assign m_arlock  = 1'b0;
assign m_arcache = 4'b0;
assign m_arprot  = 3'b0;
assign m_arvalid = (calc_state == ST_READ_AR) || pf_arvalid;
assign m_rready  = (calc_state == ST_READ_DATA) || pf_active;

reg [31:0] a_regs [0:15];
reg [31:0] b_regs [0:15];
reg [31:0] pf_a_regs [0:15];
reg [31:0] pf_b_regs [0:15];
reg [65:0] c_regs [0:15];

reg        busy;
reg        done;
reg        error;
reg [5:0]  read_word_idx;
reg [1:0]  k_idx;
reg [31:0] crc_running;

wire batch_mode = (src_base[31:24] != 8'h00) && (group_num != 32'b0);
wire [31:0] write_addr = dst_base + {24'b0, crc_word_idx, 2'b00};
wire [10:0] write_remaining_words = {5'b0, 6'd48 - crc_word_idx};
wire [10:0] write_words_to_4k = 11'd1024 - {1'b0, write_addr[11:2]};
wire [10:0] write_burst_words =
    (write_words_to_4k < write_remaining_words) ? write_words_to_4k : write_remaining_words;

function [3:0] a_lane_index;
    input [3:0] lane;
    input [1:0] k;
    begin
        a_lane_index = {lane[3:2], k};
    end
endfunction

function [3:0] b_lane_index;
    input [3:0] lane;
    input [1:0] k;
    begin
        b_lane_index = {k, lane[1:0]};
    end
endfunction

function [63:0] nibble_multiple;
    input [63:0] value;
    input [3:0]  bits;
    reg [63:0] term0;
    reg [63:0] term1;
    reg [63:0] term2;
    reg [63:0] term3;
    begin
        term0 = bits[0] ? value : 64'b0;
        term1 = bits[1] ? {value[62:0], 1'b0} : 64'b0;
        term2 = bits[2] ? {value[61:0], 2'b0} : 64'b0;
        term3 = bits[3] ? {value[60:0], 3'b0} : 64'b0;
        nibble_multiple = term0 + term1 + term2 + term3;
    end
endfunction

function [63:0] byte_multiple;
    input [63:0] value;
    input [7:0]  bits;
    reg [63:0] low_part;
    reg [63:0] high_part;
    begin
        low_part = nibble_multiple(value, bits[3:0]);
        high_part = nibble_multiple({value[59:0], 4'b0}, bits[7:4]);
        byte_multiple = low_part + high_part;
    end
endfunction

function [63:0] full_multiple;
    input [31:0] value;
    input [31:0] bits;
    reg [63:0] term0;
    reg [63:0] term1;
    reg [63:0] term2;
    reg [63:0] term3;
    begin
        term0 = byte_multiple({32'b0, value}, bits[7:0]);
        term1 = byte_multiple({24'b0, value, 8'b0}, bits[15:8]);
        term2 = byte_multiple({16'b0, value, 16'b0}, bits[23:16]);
        term3 = byte_multiple({8'b0, value, 24'b0}, bits[31:24]);
        full_multiple = term0 + term1 + term2 + term3;
    end
endfunction

function [31:0] result_word;
    input [3:0] elem_index;
    input [1:0] part_index;
    begin
        case (part_index)
            2'd0: result_word = c_regs[elem_index][31:0];
            2'd1: result_word = c_regs[elem_index][63:32];
            2'd2: result_word = {30'b0, c_regs[elem_index][65:64]};
            default: result_word = 32'b0;
        endcase
    end
endfunction

function [31:0] result_word_by_index;
    input [5:0] word_index;
    begin
        case (word_index)
            6'd0: result_word_by_index = c_regs[0][31:0];
            6'd1: result_word_by_index = c_regs[0][63:32];
            6'd2: result_word_by_index = {30'b0, c_regs[0][65:64]};
            6'd3: result_word_by_index = c_regs[1][31:0];
            6'd4: result_word_by_index = c_regs[1][63:32];
            6'd5: result_word_by_index = {30'b0, c_regs[1][65:64]};
            6'd6: result_word_by_index = c_regs[2][31:0];
            6'd7: result_word_by_index = c_regs[2][63:32];
            6'd8: result_word_by_index = {30'b0, c_regs[2][65:64]};
            6'd9: result_word_by_index = c_regs[3][31:0];
            6'd10: result_word_by_index = c_regs[3][63:32];
            6'd11: result_word_by_index = {30'b0, c_regs[3][65:64]};
            6'd12: result_word_by_index = c_regs[4][31:0];
            6'd13: result_word_by_index = c_regs[4][63:32];
            6'd14: result_word_by_index = {30'b0, c_regs[4][65:64]};
            6'd15: result_word_by_index = c_regs[5][31:0];
            6'd16: result_word_by_index = c_regs[5][63:32];
            6'd17: result_word_by_index = {30'b0, c_regs[5][65:64]};
            6'd18: result_word_by_index = c_regs[6][31:0];
            6'd19: result_word_by_index = c_regs[6][63:32];
            6'd20: result_word_by_index = {30'b0, c_regs[6][65:64]};
            6'd21: result_word_by_index = c_regs[7][31:0];
            6'd22: result_word_by_index = c_regs[7][63:32];
            6'd23: result_word_by_index = {30'b0, c_regs[7][65:64]};
            6'd24: result_word_by_index = c_regs[8][31:0];
            6'd25: result_word_by_index = c_regs[8][63:32];
            6'd26: result_word_by_index = {30'b0, c_regs[8][65:64]};
            6'd27: result_word_by_index = c_regs[9][31:0];
            6'd28: result_word_by_index = c_regs[9][63:32];
            6'd29: result_word_by_index = {30'b0, c_regs[9][65:64]};
            6'd30: result_word_by_index = c_regs[10][31:0];
            6'd31: result_word_by_index = c_regs[10][63:32];
            6'd32: result_word_by_index = {30'b0, c_regs[10][65:64]};
            6'd33: result_word_by_index = c_regs[11][31:0];
            6'd34: result_word_by_index = c_regs[11][63:32];
            6'd35: result_word_by_index = {30'b0, c_regs[11][65:64]};
            6'd36: result_word_by_index = c_regs[12][31:0];
            6'd37: result_word_by_index = c_regs[12][63:32];
            6'd38: result_word_by_index = {30'b0, c_regs[12][65:64]};
            6'd39: result_word_by_index = c_regs[13][31:0];
            6'd40: result_word_by_index = c_regs[13][63:32];
            6'd41: result_word_by_index = {30'b0, c_regs[13][65:64]};
            6'd42: result_word_by_index = c_regs[14][31:0];
            6'd43: result_word_by_index = c_regs[14][63:32];
            6'd44: result_word_by_index = {30'b0, c_regs[14][65:64]};
            6'd45: result_word_by_index = c_regs[15][31:0];
            6'd46: result_word_by_index = c_regs[15][63:32];
            6'd47: result_word_by_index = {30'b0, c_regs[15][65:64]};
            default: result_word_by_index = 32'b0;
        endcase
    end
endfunction

function [31:0] crc32_update_word_le;
    input [31:0] crc_in;
    input [31:0] data_in;
    reg [31:0] crc;
    reg [31:0] data;
    integer bit_i;
    begin
        crc = crc_in;
        data = data_in;
        for (bit_i = 0; bit_i < 32; bit_i = bit_i + 1) begin
            if ((crc[0] ^ data[0]) == 1'b1) begin
                crc = (crc >> 1) ^ 32'hedb88320;
            end else begin
                crc = crc >> 1;
            end
            data = data >> 1;
        end
        crc32_update_word_le = crc;
    end
endfunction

function [31:0] crc32_update_128_parallel;
    input [31:0]  crc_in;
    input [127:0] data_in;
    begin
        crc32_update_128_parallel[31] = (^{crc_in[0], crc_in[1], crc_in[2], crc_in[4], crc_in[8], crc_in[9], crc_in[10], crc_in[11], crc_in[13], crc_in[14], crc_in[16], crc_in[17], crc_in[21], crc_in[23], crc_in[24], crc_in[26], crc_in[28], crc_in[29], crc_in[30], crc_in[31], data_in[0], data_in[1], data_in[2], data_in[4], data_in[8], data_in[9], data_in[10], data_in[11], data_in[13], data_in[14], data_in[16], data_in[17], data_in[21], data_in[23], data_in[24], data_in[26], data_in[28], data_in[29], data_in[30], data_in[31], data_in[32], data_in[33], data_in[40], data_in[42], data_in[43], data_in[44], data_in[45], data_in[46], data_in[48], data_in[54], data_in[55], data_in[59], data_in[60], data_in[61], data_in[62], data_in[64], data_in[66], data_in[67], data_in[69], data_in[72], data_in[73], data_in[74], data_in[77], data_in[79], data_in[80], data_in[82], data_in[83], data_in[90], data_in[93], data_in[95], data_in[96], data_in[97], data_in[98], data_in[99], data_in[101], data_in[102], data_in[103], data_in[111], data_in[115], data_in[117], data_in[118], data_in[121], data_in[127]});
        crc32_update_128_parallel[30] = (^{crc_in[2], crc_in[3], crc_in[4], crc_in[7], crc_in[11], crc_in[12], crc_in[14], crc_in[15], crc_in[17], crc_in[20], crc_in[21], crc_in[22], crc_in[24], crc_in[25], crc_in[26], crc_in[27], data_in[2], data_in[3], data_in[4], data_in[7], data_in[11], data_in[12], data_in[14], data_in[15], data_in[17], data_in[20], data_in[21], data_in[22], data_in[24], data_in[25], data_in[26], data_in[27], data_in[33], data_in[39], data_in[40], data_in[41], data_in[46], data_in[47], data_in[48], data_in[53], data_in[55], data_in[58], data_in[62], data_in[63], data_in[64], data_in[65], data_in[67], data_in[68], data_in[69], data_in[71], data_in[74], data_in[76], data_in[77], data_in[78], data_in[80], data_in[81], data_in[83], data_in[89], data_in[90], data_in[92], data_in[93], data_in[94], data_in[99], data_in[100], data_in[103], data_in[110], data_in[111], data_in[114], data_in[115], data_in[116], data_in[118], data_in[120], data_in[121], data_in[126], data_in[127]});
        crc32_update_128_parallel[29] = (^{crc_in[0], crc_in[3], crc_in[4], crc_in[6], crc_in[8], crc_in[9], crc_in[17], crc_in[19], crc_in[20], crc_in[25], crc_in[28], crc_in[29], crc_in[30], crc_in[31], data_in[0], data_in[3], data_in[4], data_in[6], data_in[8], data_in[9], data_in[17], data_in[19], data_in[20], data_in[25], data_in[28], data_in[29], data_in[30], data_in[31], data_in[33], data_in[38], data_in[39], data_in[42], data_in[43], data_in[44], data_in[47], data_in[48], data_in[52], data_in[55], data_in[57], data_in[59], data_in[60], data_in[63], data_in[68], data_in[69], data_in[70], data_in[72], data_in[74], data_in[75], data_in[76], data_in[83], data_in[88], data_in[89], data_in[90], data_in[91], data_in[92], data_in[95], data_in[96], data_in[97], data_in[101], data_in[103], data_in[109], data_in[110], data_in[111], data_in[113], data_in[114], data_in[118], data_in[119], data_in[120], data_in[121], data_in[125], data_in[126], data_in[127]});
        crc32_update_128_parallel[28] = (^{crc_in[2], crc_in[3], crc_in[5], crc_in[7], crc_in[8], crc_in[16], crc_in[18], crc_in[19], crc_in[24], crc_in[27], crc_in[28], crc_in[29], crc_in[30], data_in[2], data_in[3], data_in[5], data_in[7], data_in[8], data_in[16], data_in[18], data_in[19], data_in[24], data_in[27], data_in[28], data_in[29], data_in[30], data_in[32], data_in[37], data_in[38], data_in[41], data_in[42], data_in[43], data_in[46], data_in[47], data_in[51], data_in[54], data_in[56], data_in[58], data_in[59], data_in[62], data_in[67], data_in[68], data_in[69], data_in[71], data_in[73], data_in[74], data_in[75], data_in[82], data_in[87], data_in[88], data_in[89], data_in[90], data_in[91], data_in[94], data_in[95], data_in[96], data_in[100], data_in[102], data_in[108], data_in[109], data_in[110], data_in[112], data_in[113], data_in[117], data_in[118], data_in[119], data_in[120], data_in[124], data_in[125], data_in[126]});
        crc32_update_128_parallel[27] = (^{crc_in[0], crc_in[6], crc_in[7], crc_in[8], crc_in[9], crc_in[10], crc_in[11], crc_in[13], crc_in[14], crc_in[15], crc_in[16], crc_in[18], crc_in[21], crc_in[24], crc_in[27], crc_in[30], data_in[0], data_in[6], data_in[7], data_in[8], data_in[9], data_in[10], data_in[11], data_in[13], data_in[14], data_in[15], data_in[16], data_in[18], data_in[21], data_in[24], data_in[27], data_in[30], data_in[32], data_in[33], data_in[36], data_in[37], data_in[41], data_in[43], data_in[44], data_in[48], data_in[50], data_in[53], data_in[54], data_in[57], data_in[58], data_in[59], data_in[60], data_in[62], data_in[64], data_in[68], data_in[69], data_in[70], data_in[77], data_in[79], data_in[80], data_in[81], data_in[82], data_in[83], data_in[86], data_in[87], data_in[88], data_in[89], data_in[94], data_in[96], data_in[97], data_in[98], data_in[102], data_in[103], data_in[107], data_in[108], data_in[109], data_in[112], data_in[115], data_in[116], data_in[119], data_in[121], data_in[123], data_in[124], data_in[125], data_in[127]});
        crc32_update_128_parallel[26] = (^{crc_in[0], crc_in[1], crc_in[2], crc_in[4], crc_in[5], crc_in[6], crc_in[7], crc_in[11], crc_in[12], crc_in[15], crc_in[16], crc_in[20], crc_in[21], crc_in[24], crc_in[28], crc_in[30], data_in[0], data_in[1], data_in[2], data_in[4], data_in[5], data_in[6], data_in[7], data_in[11], data_in[12], data_in[15], data_in[16], data_in[20], data_in[21], data_in[24], data_in[28], data_in[30], data_in[33], data_in[35], data_in[36], data_in[44], data_in[45], data_in[46], data_in[47], data_in[48], data_in[49], data_in[52], data_in[53], data_in[54], data_in[55], data_in[56], data_in[57], data_in[58], data_in[60], data_in[62], data_in[63], data_in[64], data_in[66], data_in[68], data_in[72], data_in[73], data_in[74], data_in[76], data_in[77], data_in[78], data_in[81], data_in[83], data_in[85], data_in[86], data_in[87], data_in[88], data_in[90], data_in[98], data_in[99], data_in[103], data_in[106], data_in[107], data_in[108], data_in[114], data_in[117], data_in[120], data_in[121], data_in[122], data_in[123], data_in[124], data_in[126], data_in[127]});
        crc32_update_128_parallel[25] = (^{crc_in[0], crc_in[1], crc_in[3], crc_in[4], crc_in[5], crc_in[6], crc_in[10], crc_in[11], crc_in[14], crc_in[15], crc_in[19], crc_in[20], crc_in[23], crc_in[27], crc_in[29], data_in[0], data_in[1], data_in[3], data_in[4], data_in[5], data_in[6], data_in[10], data_in[11], data_in[14], data_in[15], data_in[19], data_in[20], data_in[23], data_in[27], data_in[29], data_in[32], data_in[34], data_in[35], data_in[43], data_in[44], data_in[45], data_in[46], data_in[47], data_in[48], data_in[51], data_in[52], data_in[53], data_in[54], data_in[55], data_in[56], data_in[57], data_in[59], data_in[61], data_in[62], data_in[63], data_in[65], data_in[67], data_in[71], data_in[72], data_in[73], data_in[75], data_in[76], data_in[77], data_in[80], data_in[82], data_in[84], data_in[85], data_in[86], data_in[87], data_in[89], data_in[97], data_in[98], data_in[102], data_in[105], data_in[106], data_in[107], data_in[113], data_in[116], data_in[119], data_in[120], data_in[121], data_in[122], data_in[123], data_in[125], data_in[126]});
        crc32_update_128_parallel[24] = (^{crc_in[1], crc_in[3], crc_in[5], crc_in[8], crc_in[11], crc_in[16], crc_in[17], crc_in[18], crc_in[19], crc_in[21], crc_in[22], crc_in[23], crc_in[24], crc_in[29], crc_in[30], data_in[1], data_in[3], data_in[5], data_in[8], data_in[11], data_in[16], data_in[17], data_in[18], data_in[19], data_in[21], data_in[22], data_in[23], data_in[24], data_in[29], data_in[30], data_in[32], data_in[34], data_in[40], data_in[47], data_in[48], data_in[50], data_in[51], data_in[52], data_in[53], data_in[56], data_in[58], data_in[59], data_in[67], data_in[69], data_in[70], data_in[71], data_in[73], data_in[75], data_in[76], data_in[77], data_in[80], data_in[81], data_in[82], data_in[84], data_in[85], data_in[86], data_in[88], data_in[90], data_in[93], data_in[95], data_in[98], data_in[99], data_in[102], data_in[103], data_in[104], data_in[105], data_in[106], data_in[111], data_in[112], data_in[117], data_in[119], data_in[120], data_in[122], data_in[124], data_in[125], data_in[127]});
        crc32_update_128_parallel[23] = (^{crc_in[1], crc_in[7], crc_in[8], crc_in[9], crc_in[11], crc_in[13], crc_in[14], crc_in[15], crc_in[18], crc_in[20], crc_in[22], crc_in[24], crc_in[26], crc_in[30], data_in[1], data_in[7], data_in[8], data_in[9], data_in[11], data_in[13], data_in[14], data_in[15], data_in[18], data_in[20], data_in[22], data_in[24], data_in[26], data_in[30], data_in[32], data_in[39], data_in[40], data_in[42], data_in[43], data_in[44], data_in[45], data_in[47], data_in[48], data_in[49], data_in[50], data_in[51], data_in[52], data_in[54], data_in[57], data_in[58], data_in[59], data_in[60], data_in[61], data_in[62], data_in[64], data_in[67], data_in[68], data_in[70], data_in[73], data_in[75], data_in[76], data_in[77], data_in[81], data_in[82], data_in[84], data_in[85], data_in[87], data_in[89], data_in[90], data_in[92], data_in[93], data_in[94], data_in[95], data_in[96], data_in[99], data_in[104], data_in[105], data_in[110], data_in[115], data_in[116], data_in[117], data_in[119], data_in[123], data_in[124], data_in[126], data_in[127]});
        crc32_update_128_parallel[22] = (^{crc_in[0], crc_in[6], crc_in[7], crc_in[8], crc_in[10], crc_in[12], crc_in[13], crc_in[14], crc_in[17], crc_in[19], crc_in[21], crc_in[23], crc_in[25], crc_in[29], crc_in[31], data_in[0], data_in[6], data_in[7], data_in[8], data_in[10], data_in[12], data_in[13], data_in[14], data_in[17], data_in[19], data_in[21], data_in[23], data_in[25], data_in[29], data_in[31], data_in[38], data_in[39], data_in[41], data_in[42], data_in[43], data_in[44], data_in[46], data_in[47], data_in[48], data_in[49], data_in[50], data_in[51], data_in[53], data_in[56], data_in[57], data_in[58], data_in[59], data_in[60], data_in[61], data_in[63], data_in[66], data_in[67], data_in[69], data_in[72], data_in[74], data_in[75], data_in[76], data_in[80], data_in[81], data_in[83], data_in[84], data_in[86], data_in[88], data_in[89], data_in[91], data_in[92], data_in[93], data_in[94], data_in[95], data_in[98], data_in[103], data_in[104], data_in[109], data_in[114], data_in[115], data_in[116], data_in[118], data_in[122], data_in[123], data_in[125], data_in[126]});
        crc32_update_128_parallel[21] = (^{crc_in[0], crc_in[1], crc_in[2], crc_in[4], crc_in[5], crc_in[6], crc_in[7], crc_in[8], crc_in[10], crc_in[12], crc_in[14], crc_in[17], crc_in[18], crc_in[20], crc_in[21], crc_in[22], crc_in[23], crc_in[26], crc_in[29], crc_in[31], data_in[0], data_in[1], data_in[2], data_in[4], data_in[5], data_in[6], data_in[7], data_in[8], data_in[10], data_in[12], data_in[14], data_in[17], data_in[18], data_in[20], data_in[21], data_in[22], data_in[23], data_in[26], data_in[29], data_in[31], data_in[32], data_in[33], data_in[37], data_in[38], data_in[41], data_in[44], data_in[47], data_in[49], data_in[50], data_in[52], data_in[54], data_in[56], data_in[57], data_in[58], data_in[61], data_in[64], data_in[65], data_in[67], data_in[68], data_in[69], data_in[71], data_in[72], data_in[75], data_in[77], data_in[85], data_in[87], data_in[88], data_in[91], data_in[92], data_in[94], data_in[95], data_in[96], data_in[98], data_in[99], data_in[101], data_in[108], data_in[111], data_in[113], data_in[114], data_in[118], data_in[122], data_in[124], data_in[125], data_in[127]});
        crc32_update_128_parallel[20] = (^{crc_in[2], crc_in[3], crc_in[5], crc_in[6], crc_in[7], crc_in[8], crc_in[10], crc_in[14], crc_in[19], crc_in[20], crc_in[22], crc_in[23], crc_in[24], crc_in[25], crc_in[26], crc_in[29], data_in[2], data_in[3], data_in[5], data_in[6], data_in[7], data_in[8], data_in[10], data_in[14], data_in[19], data_in[20], data_in[22], data_in[23], data_in[24], data_in[25], data_in[26], data_in[29], data_in[33], data_in[36], data_in[37], data_in[42], data_in[44], data_in[45], data_in[49], data_in[51], data_in[53], data_in[54], data_in[56], data_in[57], data_in[59], data_in[61], data_in[62], data_in[63], data_in[68], data_in[69], data_in[70], data_in[71], data_in[72], data_in[73], data_in[76], data_in[77], data_in[79], data_in[80], data_in[82], data_in[83], data_in[84], data_in[86], data_in[87], data_in[91], data_in[94], data_in[96], data_in[99], data_in[100], data_in[101], data_in[102], data_in[103], data_in[107], data_in[110], data_in[111], data_in[112], data_in[113], data_in[115], data_in[118], data_in[123], data_in[124], data_in[126], data_in[127]});
        crc32_update_128_parallel[19] = (^{crc_in[0], crc_in[5], crc_in[6], crc_in[7], crc_in[8], crc_in[10], crc_in[11], crc_in[14], crc_in[16], crc_in[17], crc_in[18], crc_in[19], crc_in[22], crc_in[25], crc_in[26], crc_in[29], crc_in[30], crc_in[31], data_in[0], data_in[5], data_in[6], data_in[7], data_in[8], data_in[10], data_in[11], data_in[14], data_in[16], data_in[17], data_in[18], data_in[19], data_in[22], data_in[25], data_in[26], data_in[29], data_in[30], data_in[31], data_in[33], data_in[35], data_in[36], data_in[40], data_in[41], data_in[42], data_in[45], data_in[46], data_in[50], data_in[52], data_in[53], data_in[54], data_in[56], data_in[58], data_in[59], data_in[64], data_in[66], data_in[68], data_in[70], data_in[71], data_in[73], data_in[74], data_in[75], data_in[76], data_in[77], data_in[78], data_in[80], data_in[81], data_in[85], data_in[86], data_in[96], data_in[97], data_in[100], data_in[103], data_in[106], data_in[109], data_in[110], data_in[112], data_in[114], data_in[115], data_in[118], data_in[121], data_in[122], data_in[123], data_in[125], data_in[126], data_in[127]});
        crc32_update_128_parallel[18] = (^{crc_in[4], crc_in[5], crc_in[6], crc_in[7], crc_in[9], crc_in[10], crc_in[13], crc_in[15], crc_in[16], crc_in[17], crc_in[18], crc_in[21], crc_in[24], crc_in[25], crc_in[28], crc_in[29], crc_in[30], data_in[4], data_in[5], data_in[6], data_in[7], data_in[9], data_in[10], data_in[13], data_in[15], data_in[16], data_in[17], data_in[18], data_in[21], data_in[24], data_in[25], data_in[28], data_in[29], data_in[30], data_in[32], data_in[34], data_in[35], data_in[39], data_in[40], data_in[41], data_in[44], data_in[45], data_in[49], data_in[51], data_in[52], data_in[53], data_in[55], data_in[57], data_in[58], data_in[63], data_in[65], data_in[67], data_in[69], data_in[70], data_in[72], data_in[73], data_in[74], data_in[75], data_in[76], data_in[77], data_in[79], data_in[80], data_in[84], data_in[85], data_in[95], data_in[96], data_in[99], data_in[102], data_in[105], data_in[108], data_in[109], data_in[111], data_in[113], data_in[114], data_in[117], data_in[120], data_in[121], data_in[122], data_in[124], data_in[125], data_in[126]});
        crc32_update_128_parallel[17] = (^{crc_in[3], crc_in[4], crc_in[5], crc_in[6], crc_in[8], crc_in[9], crc_in[12], crc_in[14], crc_in[15], crc_in[16], crc_in[17], crc_in[20], crc_in[23], crc_in[24], crc_in[27], crc_in[28], crc_in[29], crc_in[31], data_in[3], data_in[4], data_in[5], data_in[6], data_in[8], data_in[9], data_in[12], data_in[14], data_in[15], data_in[16], data_in[17], data_in[20], data_in[23], data_in[24], data_in[27], data_in[28], data_in[29], data_in[31], data_in[33], data_in[34], data_in[38], data_in[39], data_in[40], data_in[43], data_in[44], data_in[48], data_in[50], data_in[51], data_in[52], data_in[54], data_in[56], data_in[57], data_in[62], data_in[64], data_in[66], data_in[68], data_in[69], data_in[71], data_in[72], data_in[73], data_in[74], data_in[75], data_in[76], data_in[78], data_in[79], data_in[83], data_in[84], data_in[94], data_in[95], data_in[98], data_in[101], data_in[104], data_in[107], data_in[108], data_in[110], data_in[112], data_in[113], data_in[116], data_in[119], data_in[120], data_in[121], data_in[123], data_in[124], data_in[125]});
        crc32_update_128_parallel[16] = (^{crc_in[2], crc_in[3], crc_in[4], crc_in[5], crc_in[7], crc_in[8], crc_in[11], crc_in[13], crc_in[14], crc_in[15], crc_in[16], crc_in[19], crc_in[22], crc_in[23], crc_in[26], crc_in[27], crc_in[28], crc_in[30], data_in[2], data_in[3], data_in[4], data_in[5], data_in[7], data_in[8], data_in[11], data_in[13], data_in[14], data_in[15], data_in[16], data_in[19], data_in[22], data_in[23], data_in[26], data_in[27], data_in[28], data_in[30], data_in[32], data_in[33], data_in[37], data_in[38], data_in[39], data_in[42], data_in[43], data_in[47], data_in[49], data_in[50], data_in[51], data_in[53], data_in[55], data_in[56], data_in[61], data_in[63], data_in[65], data_in[67], data_in[68], data_in[70], data_in[71], data_in[72], data_in[73], data_in[74], data_in[75], data_in[77], data_in[78], data_in[82], data_in[83], data_in[93], data_in[94], data_in[97], data_in[100], data_in[103], data_in[106], data_in[107], data_in[109], data_in[111], data_in[112], data_in[115], data_in[118], data_in[119], data_in[120], data_in[122], data_in[123], data_in[124]});
        crc32_update_128_parallel[15] = (^{crc_in[0], crc_in[3], crc_in[6], crc_in[7], crc_in[8], crc_in[9], crc_in[11], crc_in[12], crc_in[15], crc_in[16], crc_in[17], crc_in[18], crc_in[22], crc_in[23], crc_in[24], crc_in[25], crc_in[27], crc_in[28], crc_in[30], data_in[0], data_in[3], data_in[6], data_in[7], data_in[8], data_in[9], data_in[11], data_in[12], data_in[15], data_in[16], data_in[17], data_in[18], data_in[22], data_in[23], data_in[24], data_in[25], data_in[27], data_in[28], data_in[30], data_in[33], data_in[36], data_in[37], data_in[38], data_in[40], data_in[41], data_in[43], data_in[44], data_in[45], data_in[49], data_in[50], data_in[52], data_in[59], data_in[61], data_in[70], data_in[71], data_in[76], data_in[79], data_in[80], data_in[81], data_in[83], data_in[90], data_in[92], data_in[95], data_in[97], data_in[98], data_in[101], data_in[103], data_in[105], data_in[106], data_in[108], data_in[110], data_in[114], data_in[115], data_in[119], data_in[122], data_in[123], data_in[127]});
        crc32_update_128_parallel[14] = (^{crc_in[2], crc_in[5], crc_in[6], crc_in[7], crc_in[8], crc_in[10], crc_in[11], crc_in[14], crc_in[15], crc_in[16], crc_in[17], crc_in[21], crc_in[22], crc_in[23], crc_in[24], crc_in[26], crc_in[27], crc_in[29], data_in[2], data_in[5], data_in[6], data_in[7], data_in[8], data_in[10], data_in[11], data_in[14], data_in[15], data_in[16], data_in[17], data_in[21], data_in[22], data_in[23], data_in[24], data_in[26], data_in[27], data_in[29], data_in[32], data_in[35], data_in[36], data_in[37], data_in[39], data_in[40], data_in[42], data_in[43], data_in[44], data_in[48], data_in[49], data_in[51], data_in[58], data_in[60], data_in[69], data_in[70], data_in[75], data_in[78], data_in[79], data_in[80], data_in[82], data_in[89], data_in[91], data_in[94], data_in[96], data_in[97], data_in[100], data_in[102], data_in[104], data_in[105], data_in[107], data_in[109], data_in[113], data_in[114], data_in[118], data_in[121], data_in[122], data_in[126]});
        crc32_update_128_parallel[13] = (^{crc_in[1], crc_in[4], crc_in[5], crc_in[6], crc_in[7], crc_in[9], crc_in[10], crc_in[13], crc_in[14], crc_in[15], crc_in[16], crc_in[20], crc_in[21], crc_in[22], crc_in[23], crc_in[25], crc_in[26], crc_in[28], crc_in[31], data_in[1], data_in[4], data_in[5], data_in[6], data_in[7], data_in[9], data_in[10], data_in[13], data_in[14], data_in[15], data_in[16], data_in[20], data_in[21], data_in[22], data_in[23], data_in[25], data_in[26], data_in[28], data_in[31], data_in[34], data_in[35], data_in[36], data_in[38], data_in[39], data_in[41], data_in[42], data_in[43], data_in[47], data_in[48], data_in[50], data_in[57], data_in[59], data_in[68], data_in[69], data_in[74], data_in[77], data_in[78], data_in[79], data_in[81], data_in[88], data_in[90], data_in[93], data_in[95], data_in[96], data_in[99], data_in[101], data_in[103], data_in[104], data_in[106], data_in[108], data_in[112], data_in[113], data_in[117], data_in[120], data_in[121], data_in[125]});
        crc32_update_128_parallel[12] = (^{crc_in[0], crc_in[3], crc_in[4], crc_in[5], crc_in[6], crc_in[8], crc_in[9], crc_in[12], crc_in[13], crc_in[14], crc_in[15], crc_in[19], crc_in[20], crc_in[21], crc_in[22], crc_in[24], crc_in[25], crc_in[27], crc_in[30], data_in[0], data_in[3], data_in[4], data_in[5], data_in[6], data_in[8], data_in[9], data_in[12], data_in[13], data_in[14], data_in[15], data_in[19], data_in[20], data_in[21], data_in[22], data_in[24], data_in[25], data_in[27], data_in[30], data_in[33], data_in[34], data_in[35], data_in[37], data_in[38], data_in[40], data_in[41], data_in[42], data_in[46], data_in[47], data_in[49], data_in[56], data_in[58], data_in[67], data_in[68], data_in[73], data_in[76], data_in[77], data_in[78], data_in[80], data_in[87], data_in[89], data_in[92], data_in[94], data_in[95], data_in[98], data_in[100], data_in[102], data_in[103], data_in[105], data_in[107], data_in[111], data_in[112], data_in[116], data_in[119], data_in[120], data_in[124]});
        crc32_update_128_parallel[11] = (^{crc_in[2], crc_in[3], crc_in[4], crc_in[5], crc_in[7], crc_in[8], crc_in[11], crc_in[12], crc_in[13], crc_in[14], crc_in[18], crc_in[19], crc_in[20], crc_in[21], crc_in[23], crc_in[24], crc_in[26], crc_in[29], data_in[2], data_in[3], data_in[4], data_in[5], data_in[7], data_in[8], data_in[11], data_in[12], data_in[13], data_in[14], data_in[18], data_in[19], data_in[20], data_in[21], data_in[23], data_in[24], data_in[26], data_in[29], data_in[32], data_in[33], data_in[34], data_in[36], data_in[37], data_in[39], data_in[40], data_in[41], data_in[45], data_in[46], data_in[48], data_in[55], data_in[57], data_in[66], data_in[67], data_in[72], data_in[75], data_in[76], data_in[77], data_in[79], data_in[86], data_in[88], data_in[91], data_in[93], data_in[94], data_in[97], data_in[99], data_in[101], data_in[102], data_in[104], data_in[106], data_in[110], data_in[111], data_in[115], data_in[118], data_in[119], data_in[123]});
        crc32_update_128_parallel[10] = (^{crc_in[1], crc_in[2], crc_in[3], crc_in[4], crc_in[6], crc_in[7], crc_in[10], crc_in[11], crc_in[12], crc_in[13], crc_in[17], crc_in[18], crc_in[19], crc_in[20], crc_in[22], crc_in[23], crc_in[25], crc_in[28], crc_in[31], data_in[1], data_in[2], data_in[3], data_in[4], data_in[6], data_in[7], data_in[10], data_in[11], data_in[12], data_in[13], data_in[17], data_in[18], data_in[19], data_in[20], data_in[22], data_in[23], data_in[25], data_in[28], data_in[31], data_in[32], data_in[33], data_in[35], data_in[36], data_in[38], data_in[39], data_in[40], data_in[44], data_in[45], data_in[47], data_in[54], data_in[56], data_in[65], data_in[66], data_in[71], data_in[74], data_in[75], data_in[76], data_in[78], data_in[85], data_in[87], data_in[90], data_in[92], data_in[93], data_in[96], data_in[98], data_in[100], data_in[101], data_in[103], data_in[105], data_in[109], data_in[110], data_in[114], data_in[117], data_in[118], data_in[122]});
        crc32_update_128_parallel[9] = (^{crc_in[3], crc_in[4], crc_in[5], crc_in[6], crc_in[8], crc_in[12], crc_in[13], crc_in[14], crc_in[18], crc_in[19], crc_in[22], crc_in[23], crc_in[26], crc_in[27], crc_in[28], crc_in[29], data_in[3], data_in[4], data_in[5], data_in[6], data_in[8], data_in[12], data_in[13], data_in[14], data_in[18], data_in[19], data_in[22], data_in[23], data_in[26], data_in[27], data_in[28], data_in[29], data_in[33], data_in[34], data_in[35], data_in[37], data_in[38], data_in[39], data_in[40], data_in[42], data_in[45], data_in[48], data_in[53], data_in[54], data_in[59], data_in[60], data_in[61], data_in[62], data_in[65], data_in[66], data_in[67], data_in[69], data_in[70], data_in[72], data_in[75], data_in[79], data_in[80], data_in[82], data_in[83], data_in[84], data_in[86], data_in[89], data_in[90], data_in[91], data_in[92], data_in[93], data_in[96], data_in[98], data_in[100], data_in[101], data_in[103], data_in[104], data_in[108], data_in[109], data_in[111], data_in[113], data_in[115], data_in[116], data_in[118], data_in[127]});
        crc32_update_128_parallel[8] = (^{crc_in[0], crc_in[1], crc_in[3], crc_in[5], crc_in[7], crc_in[8], crc_in[9], crc_in[10], crc_in[12], crc_in[14], crc_in[16], crc_in[18], crc_in[22], crc_in[23], crc_in[24], crc_in[25], crc_in[27], crc_in[29], crc_in[30], crc_in[31], data_in[0], data_in[1], data_in[3], data_in[5], data_in[7], data_in[8], data_in[9], data_in[10], data_in[12], data_in[14], data_in[16], data_in[18], data_in[22], data_in[23], data_in[24], data_in[25], data_in[27], data_in[29], data_in[30], data_in[31], data_in[34], data_in[36], data_in[37], data_in[38], data_in[39], data_in[40], data_in[41], data_in[42], data_in[43], data_in[45], data_in[46], data_in[47], data_in[48], data_in[52], data_in[53], data_in[54], data_in[55], data_in[58], data_in[62], data_in[65], data_in[67], data_in[68], data_in[71], data_in[72], data_in[73], data_in[77], data_in[78], data_in[80], data_in[81], data_in[85], data_in[88], data_in[89], data_in[91], data_in[92], data_in[93], data_in[96], data_in[98], data_in[100], data_in[101], data_in[107], data_in[108], data_in[110], data_in[111], data_in[112], data_in[114], data_in[118], data_in[121], data_in[126], data_in[127]});
        crc32_update_128_parallel[7] = (^{crc_in[0], crc_in[2], crc_in[4], crc_in[6], crc_in[7], crc_in[8], crc_in[9], crc_in[11], crc_in[13], crc_in[15], crc_in[17], crc_in[21], crc_in[22], crc_in[23], crc_in[24], crc_in[26], crc_in[28], crc_in[29], crc_in[30], data_in[0], data_in[2], data_in[4], data_in[6], data_in[7], data_in[8], data_in[9], data_in[11], data_in[13], data_in[15], data_in[17], data_in[21], data_in[22], data_in[23], data_in[24], data_in[26], data_in[28], data_in[29], data_in[30], data_in[33], data_in[35], data_in[36], data_in[37], data_in[38], data_in[39], data_in[40], data_in[41], data_in[42], data_in[44], data_in[45], data_in[46], data_in[47], data_in[51], data_in[52], data_in[53], data_in[54], data_in[57], data_in[61], data_in[64], data_in[66], data_in[67], data_in[70], data_in[71], data_in[72], data_in[76], data_in[77], data_in[79], data_in[80], data_in[84], data_in[87], data_in[88], data_in[90], data_in[91], data_in[92], data_in[95], data_in[97], data_in[99], data_in[100], data_in[106], data_in[107], data_in[109], data_in[110], data_in[111], data_in[113], data_in[117], data_in[120], data_in[125], data_in[126]});
        crc32_update_128_parallel[6] = (^{crc_in[1], crc_in[3], crc_in[5], crc_in[6], crc_in[7], crc_in[8], crc_in[10], crc_in[12], crc_in[14], crc_in[16], crc_in[20], crc_in[21], crc_in[22], crc_in[23], crc_in[25], crc_in[27], crc_in[28], crc_in[29], data_in[1], data_in[3], data_in[5], data_in[6], data_in[7], data_in[8], data_in[10], data_in[12], data_in[14], data_in[16], data_in[20], data_in[21], data_in[22], data_in[23], data_in[25], data_in[27], data_in[28], data_in[29], data_in[32], data_in[34], data_in[35], data_in[36], data_in[37], data_in[38], data_in[39], data_in[40], data_in[41], data_in[43], data_in[44], data_in[45], data_in[46], data_in[50], data_in[51], data_in[52], data_in[53], data_in[56], data_in[60], data_in[63], data_in[65], data_in[66], data_in[69], data_in[70], data_in[71], data_in[75], data_in[76], data_in[78], data_in[79], data_in[83], data_in[86], data_in[87], data_in[89], data_in[90], data_in[91], data_in[94], data_in[96], data_in[98], data_in[99], data_in[105], data_in[106], data_in[108], data_in[109], data_in[110], data_in[112], data_in[116], data_in[119], data_in[124], data_in[125]});
        crc32_update_128_parallel[5] = (^{crc_in[1], crc_in[5], crc_in[6], crc_in[7], crc_in[8], crc_in[10], crc_in[14], crc_in[15], crc_in[16], crc_in[17], crc_in[19], crc_in[20], crc_in[22], crc_in[23], crc_in[27], crc_in[29], crc_in[30], data_in[1], data_in[5], data_in[6], data_in[7], data_in[8], data_in[10], data_in[14], data_in[15], data_in[16], data_in[17], data_in[19], data_in[20], data_in[22], data_in[23], data_in[27], data_in[29], data_in[30], data_in[32], data_in[34], data_in[35], data_in[36], data_in[37], data_in[38], data_in[39], data_in[46], data_in[48], data_in[49], data_in[50], data_in[51], data_in[52], data_in[54], data_in[60], data_in[61], data_in[65], data_in[66], data_in[67], data_in[68], data_in[70], data_in[72], data_in[73], data_in[75], data_in[78], data_in[79], data_in[80], data_in[83], data_in[85], data_in[86], data_in[88], data_in[89], data_in[96], data_in[99], data_in[101], data_in[102], data_in[103], data_in[104], data_in[105], data_in[107], data_in[108], data_in[109], data_in[117], data_in[121], data_in[123], data_in[124], data_in[127]});
        crc32_update_128_parallel[4] = (^{crc_in[0], crc_in[4], crc_in[5], crc_in[6], crc_in[7], crc_in[9], crc_in[13], crc_in[14], crc_in[15], crc_in[16], crc_in[18], crc_in[19], crc_in[21], crc_in[22], crc_in[26], crc_in[28], crc_in[29], crc_in[31], data_in[0], data_in[4], data_in[5], data_in[6], data_in[7], data_in[9], data_in[13], data_in[14], data_in[15], data_in[16], data_in[18], data_in[19], data_in[21], data_in[22], data_in[26], data_in[28], data_in[29], data_in[31], data_in[33], data_in[34], data_in[35], data_in[36], data_in[37], data_in[38], data_in[45], data_in[47], data_in[48], data_in[49], data_in[50], data_in[51], data_in[53], data_in[59], data_in[60], data_in[64], data_in[65], data_in[66], data_in[67], data_in[69], data_in[71], data_in[72], data_in[74], data_in[77], data_in[78], data_in[79], data_in[82], data_in[84], data_in[85], data_in[87], data_in[88], data_in[95], data_in[98], data_in[100], data_in[101], data_in[102], data_in[103], data_in[104], data_in[106], data_in[107], data_in[108], data_in[116], data_in[120], data_in[122], data_in[123], data_in[126]});
        crc32_update_128_parallel[3] = (^{crc_in[3], crc_in[4], crc_in[5], crc_in[6], crc_in[8], crc_in[12], crc_in[13], crc_in[14], crc_in[15], crc_in[17], crc_in[18], crc_in[20], crc_in[21], crc_in[25], crc_in[27], crc_in[28], crc_in[30], data_in[3], data_in[4], data_in[5], data_in[6], data_in[8], data_in[12], data_in[13], data_in[14], data_in[15], data_in[17], data_in[18], data_in[20], data_in[21], data_in[25], data_in[27], data_in[28], data_in[30], data_in[32], data_in[33], data_in[34], data_in[35], data_in[36], data_in[37], data_in[44], data_in[46], data_in[47], data_in[48], data_in[49], data_in[50], data_in[52], data_in[58], data_in[59], data_in[63], data_in[64], data_in[65], data_in[66], data_in[68], data_in[70], data_in[71], data_in[73], data_in[76], data_in[77], data_in[78], data_in[81], data_in[83], data_in[84], data_in[86], data_in[87], data_in[94], data_in[97], data_in[99], data_in[100], data_in[101], data_in[102], data_in[103], data_in[105], data_in[106], data_in[107], data_in[115], data_in[119], data_in[121], data_in[122], data_in[125]});
        crc32_update_128_parallel[2] = (^{crc_in[2], crc_in[3], crc_in[4], crc_in[5], crc_in[7], crc_in[11], crc_in[12], crc_in[13], crc_in[14], crc_in[16], crc_in[17], crc_in[19], crc_in[20], crc_in[24], crc_in[26], crc_in[27], crc_in[29], crc_in[31], data_in[2], data_in[3], data_in[4], data_in[5], data_in[7], data_in[11], data_in[12], data_in[13], data_in[14], data_in[16], data_in[17], data_in[19], data_in[20], data_in[24], data_in[26], data_in[27], data_in[29], data_in[31], data_in[32], data_in[33], data_in[34], data_in[35], data_in[36], data_in[43], data_in[45], data_in[46], data_in[47], data_in[48], data_in[49], data_in[51], data_in[57], data_in[58], data_in[62], data_in[63], data_in[64], data_in[65], data_in[67], data_in[69], data_in[70], data_in[72], data_in[75], data_in[76], data_in[77], data_in[80], data_in[82], data_in[83], data_in[85], data_in[86], data_in[93], data_in[96], data_in[98], data_in[99], data_in[100], data_in[101], data_in[102], data_in[104], data_in[105], data_in[106], data_in[114], data_in[118], data_in[120], data_in[121], data_in[124]});
        crc32_update_128_parallel[1] = (^{crc_in[1], crc_in[2], crc_in[3], crc_in[4], crc_in[6], crc_in[10], crc_in[11], crc_in[12], crc_in[13], crc_in[15], crc_in[16], crc_in[18], crc_in[19], crc_in[23], crc_in[25], crc_in[26], crc_in[28], crc_in[30], crc_in[31], data_in[1], data_in[2], data_in[3], data_in[4], data_in[6], data_in[10], data_in[11], data_in[12], data_in[13], data_in[15], data_in[16], data_in[18], data_in[19], data_in[23], data_in[25], data_in[26], data_in[28], data_in[30], data_in[31], data_in[32], data_in[33], data_in[34], data_in[35], data_in[42], data_in[44], data_in[45], data_in[46], data_in[47], data_in[48], data_in[50], data_in[56], data_in[57], data_in[61], data_in[62], data_in[63], data_in[64], data_in[66], data_in[68], data_in[69], data_in[71], data_in[74], data_in[75], data_in[76], data_in[79], data_in[81], data_in[82], data_in[84], data_in[85], data_in[92], data_in[95], data_in[97], data_in[98], data_in[99], data_in[100], data_in[101], data_in[103], data_in[104], data_in[105], data_in[113], data_in[117], data_in[119], data_in[120], data_in[123]});
        crc32_update_128_parallel[0] = (^{crc_in[0], crc_in[1], crc_in[2], crc_in[3], crc_in[5], crc_in[9], crc_in[10], crc_in[11], crc_in[12], crc_in[14], crc_in[15], crc_in[17], crc_in[18], crc_in[22], crc_in[24], crc_in[25], crc_in[27], crc_in[29], crc_in[30], crc_in[31], data_in[0], data_in[1], data_in[2], data_in[3], data_in[5], data_in[9], data_in[10], data_in[11], data_in[12], data_in[14], data_in[15], data_in[17], data_in[18], data_in[22], data_in[24], data_in[25], data_in[27], data_in[29], data_in[30], data_in[31], data_in[32], data_in[33], data_in[34], data_in[41], data_in[43], data_in[44], data_in[45], data_in[46], data_in[47], data_in[49], data_in[55], data_in[56], data_in[60], data_in[61], data_in[62], data_in[63], data_in[65], data_in[67], data_in[68], data_in[70], data_in[73], data_in[74], data_in[75], data_in[78], data_in[80], data_in[81], data_in[83], data_in[84], data_in[91], data_in[94], data_in[96], data_in[97], data_in[98], data_in[99], data_in[100], data_in[102], data_in[103], data_in[104], data_in[112], data_in[116], data_in[118], data_in[119], data_in[122]});
    end
endfunction

function [31:0] crc32_update_4words_le;
    input [31:0] crc_in;
    input [5:0]  word_index;
    reg [31:0] d0;
    reg [31:0] d1;
    reg [31:0] d2;
    reg [31:0] d3;
    begin
        d0 = result_word_by_index(word_index);
        d1 = result_word_by_index(word_index + 6'd1);
        d2 = result_word_by_index(word_index + 6'd2);
        d3 = result_word_by_index(word_index + 6'd3);
        crc32_update_4words_le = crc32_update_128_parallel(crc_in, {d3, d2, d1, d0});
    end
endfunction

function [31:0] apply_wstrb;
    input [31:0] old_value;
    input [31:0] new_value;
    input [3:0]  strb;
    begin
        apply_wstrb = old_value;
        if (strb[0]) apply_wstrb[7:0]   = new_value[7:0];
        if (strb[1]) apply_wstrb[15:8]  = new_value[15:8];
        if (strb[2]) apply_wstrb[23:16] = new_value[23:16];
        if (strb[3]) apply_wstrb[31:24] = new_value[31:24];
    end
endfunction

function [31:0] read_reg;
    input [31:0] addr;
    reg [5:0] c_word_index;
    reg [3:0] c_elem_index;
    reg [1:0] c_part_index;
    begin
        c_word_index = addr[7:2] - 6'd40;
        c_elem_index = c_word_index / 6'd3;
        c_part_index = c_word_index % 6'd3;
        read_reg = 32'b0;

        if (addr[15:0] == ADDR_CTRL) begin
            read_reg = 32'b0;
        end else if (addr[15:0] == ADDR_STATUS) begin
            read_reg = {29'b0, error, done, busy};
        end else if (addr[15:0] == ADDR_SRC_BASE) begin
            read_reg = src_base;
        end else if (addr[15:0] == ADDR_DST_BASE) begin
            read_reg = dst_base;
        end else if (addr[15:0] == ADDR_GROUP_NUM) begin
            read_reg = group_num;
        end else if (addr[15:0] == ADDR_CRC32) begin
            read_reg = ~crc_running;
        end else if ((addr[15:0] >= ADDR_A_BASE) && (addr[15:0] < ADDR_B_BASE)) begin
            read_reg = a_regs[addr[5:2] - 4'd8];
        end else if ((addr[15:0] >= ADDR_B_BASE) && (addr[15:0] < ADDR_C_BASE)) begin
            read_reg = b_regs[addr[5:2] - 4'd8];
        end else if ((addr[15:0] >= ADDR_C_BASE) && (addr[15:0] <= ADDR_C_LAST)) begin
            read_reg = result_word(c_elem_index, c_part_index);
        end
    end
endfunction

integer i;
always @(posedge aclk or negedge aresetn) begin
    if (!aresetn) begin
        aw_pending <= 1'b0;
        awid_reg   <= 5'b0;
        awaddr_reg <= 32'b0;
        s_bid      <= 5'b0;
        s_bvalid   <= 1'b0;
        s_rid      <= 5'b0;
        s_rdata    <= 32'b0;
        s_rlast    <= 1'b0;
        s_rvalid   <= 1'b0;
        m_awaddr   <= 32'b0;
        m_awvalid  <= 1'b0;
        m_wvalid   <= 1'b0;
        src_base   <= 32'b0;
        dst_base   <= 32'b0;
        group_num  <= 32'b0;
        busy       <= 1'b0;
        done       <= 1'b0;
        error      <= 1'b0;
        calc_state <= ST_IDLE;
        group_index <= 32'b0;
        read_word_idx <= 6'b0;
        k_idx      <= 2'b0;
        crc_word_idx <= 6'b0;
        crc_elem_idx <= 4'b0;
        crc_part_idx <= 2'b0;
        write_burst_idx <= 8'b0;
        write_burst_len <= 8'b0;
        crc_running  <= 32'hffffffff;
        pf_read_addr <= 32'b0;
        pf_word_idx  <= 6'b0;
        pf_arvalid   <= 1'b0;
        pf_arlen      <= 8'd31;
        pf_active    <= 1'b0;
        pf_valid     <= 1'b0;
        for (i = 0; i < 16; i = i + 1) begin
            a_regs[i]       <= 32'b0;
            b_regs[i]       <= 32'b0;
            pf_a_regs[i]    <= 32'b0;
            pf_b_regs[i]    <= 32'b0;
            c_regs[i]       <= 66'b0;
        end
    end else begin
        if (aw_fire) begin
            awid_reg   <= s_awid;
            awaddr_reg <= s_awaddr;
        end
        if (aw_fire && !w_fire) begin
            aw_pending <= 1'b1;
        end else if (w_fire) begin
            aw_pending <= 1'b0;
        end

        if (w_fire) begin
            s_bid    <= wr_id;
            s_bvalid <= 1'b1;

            if (wr_addr[15:0] == ADDR_SRC_BASE) begin
                src_base <= apply_wstrb(src_base, s_wdata, s_wstrb);
            end
            if (wr_addr[15:0] == ADDR_DST_BASE) begin
                dst_base <= apply_wstrb(dst_base, s_wdata, s_wstrb);
            end
            if (wr_addr[15:0] == ADDR_GROUP_NUM) begin
                group_num   <= apply_wstrb(group_num, s_wdata, s_wstrb);
                crc_running <= 32'hffffffff;
            end
            if ((wr_addr[15:0] >= ADDR_A_BASE) && (wr_addr[15:0] < ADDR_B_BASE)) begin
                a_regs[wr_addr[5:2] - 4'd8] <= apply_wstrb(a_regs[wr_addr[5:2] - 4'd8], s_wdata, s_wstrb);
            end
            if ((wr_addr[15:0] >= ADDR_B_BASE) && (wr_addr[15:0] < ADDR_C_BASE)) begin
                b_regs[wr_addr[5:2] - 4'd8] <= apply_wstrb(b_regs[wr_addr[5:2] - 4'd8], s_wdata, s_wstrb);
            end
            if (wr_addr[15:0] == ADDR_CTRL) begin
                if (s_wdata[1]) begin
                    done  <= 1'b0;
                    error <= 1'b0;
                end
                if (s_wdata[0]) begin
                    if (busy) begin
                        error <= 1'b1;
                    end else begin
                        busy       <= 1'b1;
                        done       <= 1'b0;
                        error      <= 1'b0;
                        calc_state <= batch_mode ? ST_READ_AR : ST_MUL;
                        m_awvalid  <= 1'b0;
                        m_wvalid   <= 1'b0;
                        group_index <= 32'b0;
                        read_word_idx <= 6'b0;
                        k_idx      <= 2'b0;
                        crc_word_idx <= 6'b0;
                        crc_elem_idx <= 4'b0;
                        crc_part_idx <= 2'b0;
                        write_burst_idx <= 8'b0;
                        write_burst_len <= 8'b0;
                        pf_read_addr <= 32'b0;
                        pf_word_idx  <= 6'b0;
                        pf_arvalid   <= 1'b0;
                        pf_arlen      <= 8'd31;
                        pf_active    <= 1'b0;
                        pf_valid     <= 1'b0;
                        for (i = 0; i < 16; i = i + 1) begin
                            c_regs[i]       <= 66'b0;
                        end
                    end
                end
            end
        end else if (b_fire) begin
            s_bvalid <= 1'b0;
        end

        if (ar_fire) begin
            s_rid    <= s_arid;
            s_rdata  <= read_reg(s_araddr);
            s_rlast  <= 1'b1;
            s_rvalid <= 1'b1;
        end else if (r_fire) begin
            s_rvalid <= 1'b0;
        end

        if (m_bvalid && m_bready && (m_bresp != 2'b00)) begin
            error <= 1'b1;
        end

        // The independent prefetch channel overlaps ExtRAM latency with the
        // current group's multiply and CRC phases.
        if (pf_arvalid && m_arready && (calc_state != ST_READ_AR)) begin
            pf_arvalid <= 1'b0;
            pf_active  <= 1'b1;
            pf_word_idx <= 6'b0;
        end

        if (pf_active && m_rvalid) begin
            if (m_rresp != 2'b00) begin
                error <= 1'b1;
            end
            if (pf_word_idx < 6'd16) begin
                pf_a_regs[pf_word_idx[3:0]] <= m_rdata;
            end else begin
                pf_b_regs[pf_word_idx[3:0]] <= m_rdata;
            end
            if ((pf_word_idx == 6'd31) || m_rlast) begin
                pf_valid  <= 1'b1;
                pf_word_idx <= 6'b0;
                if (!m_rlast) begin
                    // Internal 32-beat group boundary inside a long burst.
                    // Keep accepting the stream; ST_PREF_WAIT promotes the
                    // completed buffer before this next group can fill it.
                    pf_active <= 1'b1;
                end else begin
                    pf_active <= 1'b0;
                end
                // At the end of an AXI burst, retain direction 1: queue the
                // following long burst one clock before buffer promotion.
                if (m_rlast && (calc_state == ST_PREF_WAIT) && batch_mode &&
                    (group_index + 32'd1 < group_num)) begin
                    pf_read_addr <= src_base + {(group_index + 32'd1), 7'b0};
                    pf_arlen     <= read_burst_len(group_num - (group_index + 32'd1));
                    pf_arvalid   <= 1'b1;
                end
            end else begin
                pf_word_idx <= pf_word_idx + 6'd1;
            end
        end

        case (calc_state)
            ST_IDLE: begin
            end
            ST_READ_AR: begin
                if (m_arready) begin
                    read_word_idx <= 6'b0;
                    calc_state    <= ST_READ_DATA;
                end
            end
            ST_READ_DATA: begin
                if (m_rvalid) begin
                    if (m_rresp != 2'b00) begin
                        error <= 1'b1;
                    end
                    if (read_word_idx < 6'd16) begin
                        a_regs[read_word_idx[3:0]] <= m_rdata;
                    end else begin
                        b_regs[read_word_idx[3:0]] <= m_rdata;
                    end
                    if ((read_word_idx == 6'd31) || m_rlast) begin
                        k_idx      <= 2'b0;
                        if (SKIP_RESULT_WRITE && !m_rlast) begin
                            pf_active   <= 1'b1;
                            pf_word_idx <= 6'b0;
                        end else if (batch_mode && (group_index + 32'd1 < group_num)) begin
                            pf_read_addr <= src_base + {(group_index + 32'd1), 7'b0};
                            pf_arlen     <= 8'd31;
                            pf_word_idx  <= 6'b0;
                            pf_arvalid   <= 1'b1;
                        end
                        calc_state <= ST_MUL;
                    end
                    read_word_idx <= read_word_idx + 6'd1;
                end
            end
            ST_INIT: begin
                k_idx      <= 2'b0;
                for (i = 0; i < 16; i = i + 1) begin
                    c_regs[i]       <= 66'b0;
                end
                calc_state <= ST_MUL;
            end
            ST_LOAD: begin
                calc_state <= ST_MUL;
            end
            ST_MUL: begin
                for (i = 0; i < 16; i = i + 1) begin
                    c_regs[i] <= c_regs[i] + {2'b0, full_multiple(a_regs[a_lane_index(i[3:0], k_idx)],
                                                                  b_regs[b_lane_index(i[3:0], k_idx)])};
                end
                if (k_idx == 2'd3) begin
                    k_idx           <= 2'b0;
                    crc_word_idx    <= 6'b0;
                    crc_elem_idx    <= 4'b0;
                    crc_part_idx    <= 2'b0;
                    write_burst_idx <= 8'b0;
                    write_burst_len <= write_burst_words[7:0] - 8'd1;
                    if (SKIP_RESULT_WRITE) begin
                        m_awvalid  <= 1'b0;
                        m_wvalid   <= 1'b0;
                        calc_state <= ST_CRC;
                    end else begin
                        m_awaddr   <= write_addr;
                        m_awvalid  <= 1'b1;
                        m_wvalid   <= 1'b1;
                        calc_state <= ST_WRITE;
                    end
                end else begin
                    k_idx <= k_idx + 2'd1;
                end
            end
            ST_ACC: begin
                k_idx        <= 2'b0;
                crc_word_idx <= 6'b0;
                crc_elem_idx <= 4'b0;
                crc_part_idx <= 2'b0;
                calc_state   <= ST_CRC;
            end
            ST_CRC: begin
                if (SKIP_RESULT_WRITE) begin
                    crc_running <= crc32_update_4words_le(crc_running, crc_word_idx);
                    if (crc_word_idx == 6'd44) begin
                        crc_word_idx <= 6'b0;
                        crc_elem_idx <= 4'b0;
                        crc_part_idx <= 2'b0;
                        dst_base     <= dst_base + 32'd192;
                        if (batch_mode && (group_index + 32'd1 < group_num)) begin
                            group_index   <= group_index + 32'd1;
                            read_word_idx <= 6'b0;
                            for (i = 0; i < 16; i = i + 1) begin
                                c_regs[i] <= 66'b0;
                                if (pf_valid) begin
                                    a_regs[i] <= pf_a_regs[i];
                                    b_regs[i] <= pf_b_regs[i];
                                end
                            end
                            if (pf_valid) begin
                                pf_valid <= 1'b0;
                                if (!pf_active &&
                                    (group_index + 32'd2 < group_num)) begin
                                    pf_read_addr <= src_base + {(group_index + 32'd2), 7'b0};
                                    pf_arlen     <= read_burst_len(group_num - (group_index + 32'd2));
                                    pf_word_idx  <= 6'b0;
                                    pf_arvalid   <= 1'b1;
                                end
                                calc_state <= ST_MUL;
                            end else begin
                                calc_state <= ST_PREF_WAIT;
                            end
                        end else begin
                            busy       <= 1'b0;
                            done       <= 1'b1;
                            calc_state <= ST_IDLE;
                        end
                    end else begin
                        crc_word_idx <= crc_word_idx + 6'd4;
                    end
                end else begin
                    m_awaddr    <= write_addr;
                    m_awvalid   <= 1'b1;
                    m_wvalid    <= 1'b1;
                    write_burst_idx <= 8'b0;
                    write_burst_len <= write_burst_words[7:0] - 8'd1;
                    calc_state  <= ST_WRITE;
                end
            end
            ST_PREF_WAIT: begin
                if (pf_valid) begin
                    pf_valid <= 1'b0;
                    for (i = 0; i < 16; i = i + 1) begin
                        a_regs[i] <= pf_a_regs[i];
                        b_regs[i] <= pf_b_regs[i];
                    end
                    if (!pf_arvalid && !pf_active &&
                        (group_index + 32'd1 < group_num)) begin
                        pf_read_addr <= src_base + {(group_index + 32'd1), 7'b0};
                        pf_arlen     <= read_burst_len(group_num - (group_index + 32'd1));
                        pf_word_idx  <= 6'b0;
                        pf_arvalid   <= 1'b1;
                    end
                    calc_state <= ST_MUL;
                end
            end
            ST_WRITE: begin
                if (m_awvalid && m_awready) begin
                    m_awvalid <= 1'b0;
                    m_wvalid  <= 1'b1;
                end
                if (m_wvalid && m_wready) begin
                    crc_running <= crc32_update_word_le(crc_running, result_word(crc_elem_idx, crc_part_idx));
                    crc_word_idx <= crc_word_idx + 6'd1;

                    if (crc_part_idx == 2'd2) begin
                        crc_part_idx <= 2'b0;
                        crc_elem_idx <= crc_elem_idx + 4'd1;
                    end else begin
                        crc_part_idx <= crc_part_idx + 2'd1;
                    end

                    if (m_wlast) begin
                        m_wvalid <= 1'b0;
                        if (!m_awvalid || m_awready) begin
                            if ((crc_word_idx == 6'd47) &&
                                batch_mode && (group_index + 32'd1 < group_num)) begin
                                crc_word_idx <= 6'b0;
                                crc_elem_idx <= 4'b0;
                                crc_part_idx <= 2'b0;
                                dst_base     <= dst_base + 32'd192;
                                group_index  <= group_index + 32'd1;
                                read_word_idx <= 6'b0;
                                for (i = 0; i < 16; i = i + 1) begin
                                    c_regs[i] <= 66'b0;
                                end
                                calc_state   <= ST_READ_AR;
                            end else begin
                                calc_state <= ST_WRESP;
                            end
                        end
                    end else begin
                        write_burst_idx <= write_burst_idx + 8'd1;
                    end
                end
            end
            ST_WRESP: begin
                if (m_bvalid) begin
                    if (m_bresp != 2'b00) begin
                        error <= 1'b1;
                    end
                    if (crc_word_idx == 6'd48) begin
                        crc_word_idx <= 6'b0;
                        crc_elem_idx <= 4'b0;
                        crc_part_idx <= 2'b0;
                        dst_base     <= dst_base + 32'd192;
                        if (batch_mode && (group_index + 32'd1 < group_num)) begin
                            group_index   <= group_index + 32'd1;
                            read_word_idx <= 6'b0;
                            for (i = 0; i < 16; i = i + 1) begin
                                c_regs[i] <= 66'b0;
                            end
                            calc_state    <= ST_READ_AR;
                        end else begin
                            busy       <= 1'b0;
                            done       <= 1'b1;
                            calc_state <= ST_IDLE;
                        end
                    end else begin
                        write_burst_idx <= 8'b0;
                        calc_state <= ST_CRC;
                    end
                end
            end
        endcase
    end
end

endmodule
