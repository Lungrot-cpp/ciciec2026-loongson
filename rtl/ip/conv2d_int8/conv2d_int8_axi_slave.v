`timescale 1ns / 1ps

module conv2d_int8_axi_slave #(
    parameter INPUT_BYTES  = 8192,
    parameter WEIGHT_BYTES = 8192,
    parameter OUT_WORDS    = 4096,
    parameter BIAS_WORDS   = 64
)(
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
    output reg [31:0]           m_araddr,
    output [7:0]                m_arlen,
    output [2:0]                m_arsize,
    output [1:0]                m_arburst,
    output                      m_arlock,
    output [3:0]                m_arcache,
    output [2:0]                m_arprot,
    output reg                  m_arvalid,
    input                       m_arready,

    input  [3:0]                m_rid,
    input  [31:0]               m_rdata,
    input  [1:0]                m_rresp,
    input                       m_rlast,
    input                       m_rvalid,
    output                      m_rready,

    output                      dma_active
);

localparam [15:0] REG_CTRL      = 16'h0000;
localparam [15:0] REG_STATUS    = 16'h0004;
localparam [15:0] REG_IN_W      = 16'h0008;
localparam [15:0] REG_IN_H      = 16'h000c;
localparam [15:0] REG_IN_C      = 16'h0010;
localparam [15:0] REG_OUT_C     = 16'h0014;
localparam [15:0] REG_KERNEL    = 16'h0018;
localparam [15:0] REG_STRIDE    = 16'h001c;
localparam [15:0] REG_PAD       = 16'h0020;
localparam [15:0] REG_OUT_W     = 16'h0024;
localparam [15:0] REG_OUT_H     = 16'h0028;
localparam [15:0] REG_VERSION   = 16'h0030;
localparam [15:0] REG_DMA_CTRL  = 16'h0040;
localparam [15:0] REG_DMA_STAT  = 16'h0044;
localparam [15:0] REG_DMA_SRC   = 16'h0048;
localparam [15:0] REG_DMA_DST   = 16'h004c;
localparam [15:0] REG_DMA_WORDS = 16'h0050;
localparam [15:0] REG_DMA_VER   = 16'h0054;

localparam [15:0] INPUT_BASE    = 16'h1000;
localparam [15:0] WEIGHT_BASE   = 16'h4000;
localparam [15:0] BIAS_BASE     = 16'h8000;
localparam [15:0] OUTPUT_BASE   = 16'hc000;

localparam ST_IDLE  = 3'd0;
localparam ST_INIT  = 3'd1;
localparam ST_MAC   = 3'd2;
localparam ST_WRITE = 3'd3;
localparam ST_DONE  = 3'd4;

localparam DMA_IDLE = 3'd0;
localparam DMA_AR   = 3'd1;
localparam DMA_R    = 3'd2;
localparam DMA_AW   = 3'd3;
localparam DMA_B    = 3'd4;

reg [7:0] input_mem [0:INPUT_BYTES-1];
reg [7:0] weight_mem [0:WEIGHT_BYTES-1];
reg [31:0] bias_mem [0:BIAS_WORDS-1];
reg [31:0] output_mem [0:OUT_WORDS-1];

reg [15:0] cfg_in_w;
reg [15:0] cfg_in_h;
reg [15:0] cfg_in_c;
reg [15:0] cfg_out_c;
reg [7:0]  cfg_kernel;
reg [7:0]  cfg_stride;
reg [7:0]  cfg_pad;
reg [15:0] cfg_out_w;
reg [15:0] cfg_out_h;

reg [2:0] state;
reg busy;
reg done;

reg [15:0] oc;
reg [15:0] oh;
reg [15:0] ow;
reg [15:0] ic;
reg [7:0] kh;
reg [7:0] kw;
reg signed [31:0] acc;

reg [31:0] in_index;
reg [31:0] weight_index;
reg [31:0] out_index;
reg signed [31:0] in_y;
reg signed [31:0] in_x;

reg [2:0]  dma_state;
reg        dma_busy;
reg        dma_done;
reg        dma_error;
reg [31:0] dma_src_addr;
reg [31:0] dma_dst_addr;
reg [31:0] dma_words;
reg [31:0] dma_index;
reg [31:0] dma_data;
reg        dma_aw_done;
reg        dma_w_done;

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

assign m_awid    = 4'b0;
assign m_awlen   = 8'd0;
assign m_awsize  = 3'b010;
assign m_awburst = 2'b01;
assign m_awlock  = 1'b0;
assign m_awcache = 4'b0;
assign m_awprot  = 3'b0;
assign m_wdata   = dma_data;
assign m_wstrb   = 4'hf;
assign m_wlast   = 1'b1;
assign m_bready  = (dma_state == DMA_B);
assign m_arid    = 4'b0;
assign m_arlen   = 8'd0;
assign m_arsize  = 3'b010;
assign m_arburst = 2'b01;
assign m_arlock  = 1'b0;
assign m_arcache = 4'b0;
assign m_arprot  = 3'b0;
assign m_rready  = (dma_state == DMA_R);
assign dma_active = dma_busy;

wire [31:0] wr_addr = aw_fire ? s_awaddr : awaddr_reg;
wire [4:0]  wr_id   = aw_fire ? s_awid   : awid_reg;
wire [15:0] wr_off  = wr_addr[15:0];
wire [15:0] rd_off  = s_araddr[15:0];

function signed [31:0] s8_to_s32;
    input [7:0] value;
    begin
        s8_to_s32 = {{24{value[7]}}, value};
    end
endfunction

function [31:0] apply_wstrb;
    input [31:0] old_value;
    input [31:0] new_value;
    input [3:0] strb;
    begin
        apply_wstrb = old_value;
        if (strb[0]) apply_wstrb[7:0]   = new_value[7:0];
        if (strb[1]) apply_wstrb[15:8]  = new_value[15:8];
        if (strb[2]) apply_wstrb[23:16] = new_value[23:16];
        if (strb[3]) apply_wstrb[31:24] = new_value[31:24];
    end
endfunction

task write_byte_region;
    input [15:0] base;
    input [31:0] max_bytes;
    input is_weight;
    integer byte_index;
    begin
        byte_index = wr_off - base;
        if (byte_index + 0 < max_bytes && s_wstrb[0]) begin
            if (is_weight) weight_mem[byte_index + 0] <= s_wdata[7:0];
            else input_mem[byte_index + 0] <= s_wdata[7:0];
        end
        if (byte_index + 1 < max_bytes && s_wstrb[1]) begin
            if (is_weight) weight_mem[byte_index + 1] <= s_wdata[15:8];
            else input_mem[byte_index + 1] <= s_wdata[15:8];
        end
        if (byte_index + 2 < max_bytes && s_wstrb[2]) begin
            if (is_weight) weight_mem[byte_index + 2] <= s_wdata[23:16];
            else input_mem[byte_index + 2] <= s_wdata[23:16];
        end
        if (byte_index + 3 < max_bytes && s_wstrb[3]) begin
            if (is_weight) weight_mem[byte_index + 3] <= s_wdata[31:24];
            else input_mem[byte_index + 3] <= s_wdata[31:24];
        end
    end
endtask

function is_local_conv_addr;
    input [31:0] addr;
    begin
        is_local_conv_addr = (addr[31:16] == 16'h1f30);
    end
endfunction

function [31:0] read_local_word;
    input [31:0] addr;
    reg [15:0] off;
    reg [31:0] byte_index;
    begin
        off = addr[15:0];
        read_local_word = 32'b0;
        if (off >= OUTPUT_BASE && off < OUTPUT_BASE + (OUT_WORDS * 4)) begin
            read_local_word = output_mem[(off - OUTPUT_BASE) >> 2];
        end else if (off >= BIAS_BASE && off < BIAS_BASE + (BIAS_WORDS * 4)) begin
            read_local_word = bias_mem[(off - BIAS_BASE) >> 2];
        end else if (off >= INPUT_BASE && off < INPUT_BASE + INPUT_BYTES) begin
            byte_index = off - INPUT_BASE;
            read_local_word[7:0] = input_mem[byte_index];
            if (byte_index + 1 < INPUT_BYTES) read_local_word[15:8] = input_mem[byte_index + 1];
            if (byte_index + 2 < INPUT_BYTES) read_local_word[23:16] = input_mem[byte_index + 2];
            if (byte_index + 3 < INPUT_BYTES) read_local_word[31:24] = input_mem[byte_index + 3];
        end else if (off >= WEIGHT_BASE && off < WEIGHT_BASE + WEIGHT_BYTES) begin
            byte_index = off - WEIGHT_BASE;
            read_local_word[7:0] = weight_mem[byte_index];
            if (byte_index + 1 < WEIGHT_BYTES) read_local_word[15:8] = weight_mem[byte_index + 1];
            if (byte_index + 2 < WEIGHT_BYTES) read_local_word[23:16] = weight_mem[byte_index + 2];
            if (byte_index + 3 < WEIGHT_BYTES) read_local_word[31:24] = weight_mem[byte_index + 3];
        end
    end
endfunction

task write_local_word;
    input [31:0] addr;
    input [31:0] data;
    reg [15:0] off;
    reg [31:0] byte_index;
    begin
        off = addr[15:0];
        if (off >= INPUT_BASE && off < INPUT_BASE + INPUT_BYTES) begin
            byte_index = off - INPUT_BASE;
            input_mem[byte_index] <= data[7:0];
            if (byte_index + 1 < INPUT_BYTES) input_mem[byte_index + 1] <= data[15:8];
            if (byte_index + 2 < INPUT_BYTES) input_mem[byte_index + 2] <= data[23:16];
            if (byte_index + 3 < INPUT_BYTES) input_mem[byte_index + 3] <= data[31:24];
        end else if (off >= WEIGHT_BASE && off < WEIGHT_BASE + WEIGHT_BYTES) begin
            byte_index = off - WEIGHT_BASE;
            weight_mem[byte_index] <= data[7:0];
            if (byte_index + 1 < WEIGHT_BYTES) weight_mem[byte_index + 1] <= data[15:8];
            if (byte_index + 2 < WEIGHT_BYTES) weight_mem[byte_index + 2] <= data[23:16];
            if (byte_index + 3 < WEIGHT_BYTES) weight_mem[byte_index + 3] <= data[31:24];
        end else if (off >= BIAS_BASE && off < BIAS_BASE + (BIAS_WORDS * 4)) begin
            bias_mem[(off - BIAS_BASE) >> 2] <= data;
        end
    end
endtask
always @(posedge aclk or negedge aresetn) begin
    if (!aresetn) begin
        cfg_in_w    <= 16'd0;
        cfg_in_h    <= 16'd0;
        cfg_in_c    <= 16'd0;
        cfg_out_c   <= 16'd0;
        cfg_kernel  <= 8'd3;
        cfg_stride  <= 8'd1;
        cfg_pad     <= 8'd0;
        cfg_out_w   <= 16'd0;
        cfg_out_h   <= 16'd0;
        state       <= ST_IDLE;
        busy        <= 1'b0;
        done        <= 1'b0;
        oc          <= 16'd0;
        oh          <= 16'd0;
        ow          <= 16'd0;
        ic          <= 16'd0;
        kh          <= 8'd0;
        kw          <= 8'd0;
        acc         <= 32'sd0;
        aw_pending  <= 1'b0;
        awid_reg    <= 5'd0;
        awaddr_reg  <= 32'd0;
        s_bid       <= 5'd0;
        s_bvalid    <= 1'b0;
        s_rid       <= 5'd0;
        s_rdata     <= 32'd0;
        s_rlast     <= 1'b0;
        s_rvalid    <= 1'b0;
        dma_state   <= DMA_IDLE;
        dma_busy    <= 1'b0;
        dma_done    <= 1'b0;
        dma_error   <= 1'b0;
        dma_src_addr <= 32'd0;
        dma_dst_addr <= 32'd0;
        dma_words   <= 32'd0;
        dma_index   <= 32'd0;
        dma_data    <= 32'd0;
        dma_aw_done <= 1'b0;
        dma_w_done  <= 1'b0;
        m_awaddr    <= 32'd0;
        m_awvalid   <= 1'b0;
        m_wvalid    <= 1'b0;
        m_araddr    <= 32'd0;
        m_arvalid   <= 1'b0;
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
            if (wr_off >= INPUT_BASE && wr_off < INPUT_BASE + INPUT_BYTES) begin
                write_byte_region(INPUT_BASE, INPUT_BYTES, 1'b0);
            end else if (wr_off >= WEIGHT_BASE && wr_off < WEIGHT_BASE + WEIGHT_BYTES) begin
                write_byte_region(WEIGHT_BASE, WEIGHT_BYTES, 1'b1);
            end else if (wr_off >= BIAS_BASE && wr_off < BIAS_BASE + (BIAS_WORDS * 4)) begin
                bias_mem[(wr_off - BIAS_BASE) >> 2] <= apply_wstrb(bias_mem[(wr_off - BIAS_BASE) >> 2], s_wdata, s_wstrb);
            end else begin
                case (wr_off)
                    REG_CTRL: begin
                        if (s_wdata[1]) done <= 1'b0;
                        if (s_wdata[0] && !busy) begin
                            state <= ST_INIT;
                            busy  <= 1'b1;
                            done  <= 1'b0;
                        end
                    end
                    REG_IN_W:    cfg_in_w   <= s_wdata[15:0];
                    REG_IN_H:    cfg_in_h   <= s_wdata[15:0];
                    REG_IN_C:    cfg_in_c   <= s_wdata[15:0];
                    REG_OUT_C:   cfg_out_c  <= s_wdata[15:0];
                    REG_KERNEL:  cfg_kernel <= s_wdata[7:0];
                    REG_STRIDE:  cfg_stride <= s_wdata[7:0];
                    REG_PAD:     cfg_pad    <= s_wdata[7:0];
                    REG_OUT_W:   cfg_out_w  <= s_wdata[15:0];
                    REG_OUT_H:   cfg_out_h  <= s_wdata[15:0];
                    REG_DMA_CTRL: begin
                        if (s_wdata[1]) begin
                            dma_done  <= 1'b0;
                            dma_error <= 1'b0;
                        end
                        if (s_wdata[0] && !dma_busy) begin
                            if (dma_words == 32'd0) begin
                                dma_done  <= 1'b1;
                                dma_error <= 1'b0;
                            end else begin
                                dma_state   <= DMA_AR;
                                dma_busy    <= 1'b1;
                                dma_done    <= 1'b0;
                                dma_error   <= 1'b0;
                                dma_index   <= 32'd0;
                                dma_aw_done <= 1'b0;
                                dma_w_done  <= 1'b0;
                            end
                        end
                    end
                    REG_DMA_SRC:   dma_src_addr <= s_wdata;
                    REG_DMA_DST:   dma_dst_addr <= s_wdata;
                    REG_DMA_WORDS: dma_words    <= s_wdata;
                    default: begin end
                endcase
            end
        end else if (b_fire) begin
            s_bvalid <= 1'b0;
        end

        if (ar_fire) begin
            s_rid    <= s_arid;
            s_rlast  <= 1'b1;
            s_rvalid <= 1'b1;
            if (rd_off >= OUTPUT_BASE && rd_off < OUTPUT_BASE + (OUT_WORDS * 4)) begin
                s_rdata <= output_mem[(rd_off - OUTPUT_BASE) >> 2];
            end else begin
                case (rd_off)
                    REG_STATUS:  s_rdata <= {30'b0, done, busy};
                    REG_IN_W:    s_rdata <= {16'b0, cfg_in_w};
                    REG_IN_H:    s_rdata <= {16'b0, cfg_in_h};
                    REG_IN_C:    s_rdata <= {16'b0, cfg_in_c};
                    REG_OUT_C:   s_rdata <= {16'b0, cfg_out_c};
                    REG_KERNEL:  s_rdata <= {24'b0, cfg_kernel};
                    REG_STRIDE:  s_rdata <= {24'b0, cfg_stride};
                    REG_PAD:     s_rdata <= {24'b0, cfg_pad};
                    REG_OUT_W:   s_rdata <= {16'b0, cfg_out_w};
                    REG_OUT_H:   s_rdata <= {16'b0, cfg_out_h};
                    REG_VERSION:   s_rdata <= 32'h43324931; // C2I1
                    REG_DMA_STAT:  s_rdata <= {29'b0, dma_error, dma_done, dma_busy};
                    REG_DMA_SRC:   s_rdata <= dma_src_addr;
                    REG_DMA_DST:   s_rdata <= dma_dst_addr;
                    REG_DMA_WORDS: s_rdata <= dma_words;
                    REG_DMA_VER:   s_rdata <= 32'h444d4131; // DMA1
                    default:       s_rdata <= 32'b0;
                endcase
            end
        end else if (r_fire) begin
            s_rvalid <= 1'b0;
            s_rlast  <= 1'b0;
        end

        case (dma_state)
            DMA_IDLE: begin
                m_arvalid <= 1'b0;
                m_awvalid <= 1'b0;
                m_wvalid  <= 1'b0;
            end
            DMA_AR: begin
                if (is_local_conv_addr(dma_src_addr + {dma_index[29:0], 2'b00})) begin
                    dma_data  <= read_local_word(dma_src_addr + {dma_index[29:0], 2'b00});
                    dma_state <= DMA_AW;
                end else if (!m_arvalid) begin
                    m_araddr  <= dma_src_addr + {dma_index[29:0], 2'b00};
                    m_arvalid <= 1'b1;
                end else if (m_arready) begin
                    m_arvalid <= 1'b0;
                    dma_state <= DMA_R;
                end
            end
            DMA_R: begin
                if (m_rvalid) begin
                    dma_data <= m_rdata;
                    if (m_rresp != 2'b00) begin
                        dma_error <= 1'b1;
                        dma_done  <= 1'b1;
                        dma_busy  <= 1'b0;
                        dma_state <= DMA_IDLE;
                    end else if (is_local_conv_addr(dma_dst_addr + {dma_index[29:0], 2'b00})) begin
                        write_local_word(dma_dst_addr + {dma_index[29:0], 2'b00}, m_rdata);
                        if (dma_index + 1'b1 < dma_words) begin
                            dma_index <= dma_index + 1'b1;
                            dma_state <= DMA_AR;
                        end else begin
                            dma_done  <= 1'b1;
                            dma_busy  <= 1'b0;
                            dma_state <= DMA_IDLE;
                        end
                    end else begin
                        dma_state <= DMA_AW;
                    end
                end
            end
            DMA_AW: begin
                if (!dma_aw_done && !m_awvalid) begin
                    m_awaddr  <= dma_dst_addr + {dma_index[29:0], 2'b00};
                    m_awvalid <= 1'b1;
                end
                if (!dma_w_done && !m_wvalid) begin
                    m_wvalid <= 1'b1;
                end
                if (m_awvalid && m_awready) begin
                    m_awvalid   <= 1'b0;
                    dma_aw_done <= 1'b1;
                end
                if (m_wvalid && m_wready) begin
                    m_wvalid   <= 1'b0;
                    dma_w_done <= 1'b1;
                end
                if ((dma_aw_done || (m_awvalid && m_awready)) &&
                    (dma_w_done  || (m_wvalid  && m_wready))) begin
                    dma_aw_done <= 1'b0;
                    dma_w_done  <= 1'b0;
                    dma_state   <= DMA_B;
                end
            end
            DMA_B: begin
                if (m_bvalid) begin
                    if (m_bresp != 2'b00) begin
                        dma_error <= 1'b1;
                        dma_done  <= 1'b1;
                        dma_busy  <= 1'b0;
                        dma_state <= DMA_IDLE;
                    end else if (dma_index + 1'b1 < dma_words) begin
                        dma_index <= dma_index + 1'b1;
                        dma_state <= DMA_AR;
                    end else begin
                        dma_done  <= 1'b1;
                        dma_busy  <= 1'b0;
                        dma_state <= DMA_IDLE;
                    end
                end
            end
            default: begin
                dma_state <= DMA_IDLE;
                dma_busy  <= 1'b0;
                dma_error <= 1'b1;
            end
        endcase
        case (state)
            ST_IDLE: begin
                busy <= 1'b0;
            end
            ST_INIT: begin
                oc <= 16'd0;
                oh <= 16'd0;
                ow <= 16'd0;
                ic <= 16'd0;
                kh <= 8'd0;
                kw <= 8'd0;
                acc <= bias_mem[0];
                state <= ST_MAC;
            end
            ST_MAC: begin
                in_y = $signed({1'b0, oh}) * $signed({1'b0, cfg_stride}) + $signed({1'b0, kh}) - $signed({1'b0, cfg_pad});
                in_x = $signed({1'b0, ow}) * $signed({1'b0, cfg_stride}) + $signed({1'b0, kw}) - $signed({1'b0, cfg_pad});
                in_index = ((in_y * cfg_in_w + in_x) * cfg_in_c) + ic;
                weight_index = (((oc * cfg_in_c + ic) * cfg_kernel + kh) * cfg_kernel) + kw;
                if (in_y >= 0 && in_y < cfg_in_h && in_x >= 0 && in_x < cfg_in_w &&
                    in_index < INPUT_BYTES && weight_index < WEIGHT_BYTES) begin
                    acc <= acc + s8_to_s32(input_mem[in_index]) * s8_to_s32(weight_mem[weight_index]);
                end

                if (kw + 1 < cfg_kernel) begin
                    kw <= kw + 1'b1;
                end else begin
                    kw <= 8'd0;
                    if (kh + 1 < cfg_kernel) begin
                        kh <= kh + 1'b1;
                    end else begin
                        kh <= 8'd0;
                        if (ic + 1 < cfg_in_c) begin
                            ic <= ic + 1'b1;
                        end else begin
                            ic <= 16'd0;
                            state <= ST_WRITE;
                        end
                    end
                end
            end
            ST_WRITE: begin
                out_index = (oc * cfg_out_h + oh) * cfg_out_w + ow;
                if (out_index < OUT_WORDS) begin
                    output_mem[out_index] <= acc;
                end
                acc <= bias_mem[oc];
                if (ow + 1 < cfg_out_w) begin
                    ow <= ow + 1'b1;
                    state <= ST_MAC;
                end else begin
                    ow <= 16'd0;
                    if (oh + 1 < cfg_out_h) begin
                        oh <= oh + 1'b1;
                        state <= ST_MAC;
                    end else begin
                        oh <= 16'd0;
                        if (oc + 1 < cfg_out_c) begin
                            oc <= oc + 1'b1;
                            acc <= bias_mem[oc + 1'b1];
                            state <= ST_MAC;
                        end else begin
                            state <= ST_DONE;
                        end
                    end
                end
            end
            ST_DONE: begin
                busy <= 1'b0;
                done <= 1'b1;
                state <= ST_IDLE;
            end
            default: state <= ST_IDLE;
        endcase
    end
end

endmodule
