`timescale 1ns / 1ps

module video_fb_axi #(
    parameter FB_WIDTH  = 320,
    parameter FB_HEIGHT = 240,
    parameter FB_WORDS  = 19200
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

    output reg                  video_clk,
    output [2:0]                video_red,
    output [2:0]                video_green,
    output [1:0]                video_blue,
    output                      video_hsync,
    output                      video_vsync,
    output                      video_de
);

localparam [19:0] FB0_BASE = 20'h10000;
localparam [19:0] FB1_BASE = 20'h30000;
localparam [19:0] FB0_LAST = FB0_BASE + (FB_WORDS * 4) - 1;
localparam [19:0] FB1_LAST = FB1_BASE + (FB_WORDS * 4) - 1;
localparam [11:0] REG_VERSION = 12'h000;
localparam [11:0] REG_CTRL    = 12'h004;
localparam [11:0] REG_WIDTH   = 12'h008;
localparam [11:0] REG_HEIGHT  = 12'h00c;
localparam [11:0] REG_STATUS  = 12'h010;
localparam [11:0] REG_FRAMES  = 12'h014;
localparam [11:0] REG_CAPS    = 12'h018;

localparam H_VISIBLE = 10'd640;
localparam H_FRONT   = 10'd16;
localparam H_SYNC    = 10'd96;
localparam H_TOTAL   = 10'd800;
localparam V_VISIBLE = 10'd480;
localparam V_FRONT   = 10'd10;
localparam V_SYNC    = 10'd2;
localparam V_TOTAL   = 10'd525;

(* ram_style = "block" *) reg [31:0] fb0_words [0:FB_WORDS-1];
(* ram_style = "block" *) reg [31:0] fb1_words [0:FB_WORDS-1];

reg        aw_pending;
reg [4:0]  awid_reg;
reg [31:0] awaddr_reg;
reg        display_enable;
reg        swap_toggle_axi;
reg [1:0]  active_bank_sync_axi;
reg [1:0]  applied_toggle_sync_axi;
reg [31:0] frame_count_sync_axi_0;
reg [31:0] frame_count_sync_axi_1;

reg        active_bank_video;
reg        applied_toggle_video;
reg [1:0]  swap_toggle_sync_video;
reg [31:0] frame_count_video;

wire swap_pending_axi = swap_toggle_axi != applied_toggle_sync_axi[1];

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
wire [19:0] wr_off  = wr_addr[19:0];
wire        wr_fb0  = (wr_off >= FB0_BASE) && (wr_off <= FB0_LAST);
wire        wr_fb1  = (wr_off >= FB1_BASE) && (wr_off <= FB1_LAST);
wire [14:0] wr_word0 = (wr_off - FB0_BASE) >> 2;
wire [14:0] wr_word1 = (wr_off - FB1_BASE) >> 2;

function [31:0] merge_wstrb;
    input [31:0] old_value;
    input [31:0] new_value;
    input [3:0]  strb;
    begin
        merge_wstrb = old_value;
        if (strb[0]) merge_wstrb[7:0]   = new_value[7:0];
        if (strb[1]) merge_wstrb[15:8]  = new_value[15:8];
        if (strb[2]) merge_wstrb[23:16] = new_value[23:16];
        if (strb[3]) merge_wstrb[31:24] = new_value[31:24];
    end
endfunction

always @(posedge aclk or negedge aresetn) begin
    if (!aresetn) begin
        aw_pending    <= 1'b0;
        awid_reg      <= 5'b0;
        awaddr_reg    <= 32'b0;
        s_bid         <= 5'b0;
        s_bvalid      <= 1'b0;
        s_rid         <= 5'b0;
        s_rdata       <= 32'b0;
        s_rlast       <= 1'b0;
        s_rvalid      <= 1'b0;
        display_enable <= 1'b1;
        swap_toggle_axi <= 1'b0;
        active_bank_sync_axi <= 2'b0;
        applied_toggle_sync_axi <= 2'b0;
        frame_count_sync_axi_0 <= 32'b0;
        frame_count_sync_axi_1 <= 32'b0;
    end else begin
        active_bank_sync_axi <= {active_bank_sync_axi[0], active_bank_video};
        applied_toggle_sync_axi <= {applied_toggle_sync_axi[0], applied_toggle_video};
        frame_count_sync_axi_0 <= frame_count_video;
        frame_count_sync_axi_1 <= frame_count_sync_axi_0;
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
            if (!wr_fb0 && !wr_fb1 && (wr_addr[11:0] == REG_CTRL)) begin
                display_enable <= s_wdata[0];
                if (s_wdata[1] && !swap_pending_axi) begin
                    swap_toggle_axi <= ~swap_toggle_axi;
                end
            end
        end else if (b_fire) begin
            s_bvalid <= 1'b0;
        end

        if (ar_fire) begin
            s_rid    <= s_arid;
            s_rlast  <= 1'b1;
            s_rvalid <= 1'b1;
            case (s_araddr[11:0])
                REG_VERSION: s_rdata <= 32'h44564931; // DVI1
                REG_CTRL:    s_rdata <= {31'b0, display_enable};
                REG_WIDTH:   s_rdata <= FB_WIDTH;
                REG_HEIGHT:  s_rdata <= FB_HEIGHT;
                REG_STATUS:  s_rdata <= {30'b0, swap_pending_axi, active_bank_sync_axi[1]};
                REG_FRAMES:  s_rdata <= frame_count_sync_axi_1;
                REG_CAPS:    s_rdata <= 32'h00000003;
                default:     s_rdata <= 32'b0;
            endcase
        end else if (r_fire) begin
            s_rvalid <= 1'b0;
            s_rlast  <= 1'b0;
        end
    end
end

always @(posedge aclk) begin
    if (w_fire && wr_fb0 && (wr_word0 < FB_WORDS)) begin
        fb0_words[wr_word0] <= merge_wstrb(fb0_words[wr_word0], s_wdata, s_wstrb);
    end
    if (w_fire && wr_fb1 && (wr_word1 < FB_WORDS)) begin
        fb1_words[wr_word1] <= merge_wstrb(fb1_words[wr_word1], s_wdata, s_wstrb);
    end
end

reg [9:0] h_cnt;
reg [9:0] v_cnt;
reg [31:0] pix_word0;
reg [31:0] pix_word1;
reg [1:0] pix_lane;
reg visible_d;
reg hsync_d;
reg vsync_d;
reg [7:0] pixel8;

wire [31:0] pix_word = active_bank_video ? pix_word1 : pix_word0;

wire visible = (h_cnt < H_VISIBLE) && (v_cnt < V_VISIBLE);
wire hsync_active = (h_cnt >= (H_VISIBLE + H_FRONT)) &&
                    (h_cnt <  (H_VISIBLE + H_FRONT + H_SYNC));
wire vsync_active = (v_cnt >= (V_VISIBLE + V_FRONT)) &&
                    (v_cnt <  (V_VISIBLE + V_FRONT + V_SYNC));
wire [8:0] src_x = h_cnt[9:1];
wire [7:0] src_y = v_cnt[8:1];
wire [16:0] src_index = {src_y, 8'b0} + {src_y, 6'b0} + src_x;
wire [14:0] rd_word = src_index[16:2];

always @(posedge aclk or negedge aresetn) begin
    if (!aresetn) begin
        video_clk <= 1'b0;
    end else begin
        video_clk <= ~video_clk;
    end
end

always @(posedge video_clk or negedge aresetn) begin
    if (!aresetn) begin
        h_cnt <= 10'd0;
        v_cnt <= 10'd0;
        pix_lane <= 2'b0;
        visible_d <= 1'b0;
        hsync_d <= 1'b1;
        vsync_d <= 1'b1;
        active_bank_video <= 1'b0;
        applied_toggle_video <= 1'b0;
        swap_toggle_sync_video <= 2'b0;
        frame_count_video <= 32'b0;
    end else begin
        swap_toggle_sync_video <= {swap_toggle_sync_video[0], swap_toggle_axi};

        if ((h_cnt == H_TOTAL - 10'd1) && (v_cnt == V_TOTAL - 10'd1)) begin
            frame_count_video <= frame_count_video + 32'd1;
            if (swap_toggle_sync_video[1] != applied_toggle_video) begin
                active_bank_video <= ~active_bank_video;
                applied_toggle_video <= swap_toggle_sync_video[1];
            end
        end

        if (h_cnt == H_TOTAL - 10'd1) begin
            h_cnt <= 10'd0;
            if (v_cnt == V_TOTAL - 10'd1) begin
                v_cnt <= 10'd0;
            end else begin
                v_cnt <= v_cnt + 10'd1;
            end
        end else begin
            h_cnt <= h_cnt + 10'd1;
        end

        pix_lane <= src_x[1:0];
        visible_d <= visible;
        hsync_d <= ~hsync_active;
        vsync_d <= ~vsync_active;
    end
end

always @(posedge video_clk) begin
    if (visible && (src_x < FB_WIDTH) && (src_y < FB_HEIGHT)) begin
        pix_word0 <= fb0_words[rd_word];
        pix_word1 <= fb1_words[rd_word];
    end else begin
        pix_word0 <= 32'b0;
        pix_word1 <= 32'b0;
    end
end

always @(*) begin
    case (pix_lane)
        2'd0: pixel8 = pix_word[7:0];
        2'd1: pixel8 = pix_word[15:8];
        2'd2: pixel8 = pix_word[23:16];
        default: pixel8 = pix_word[31:24];
    endcase
end

assign video_hsync = hsync_d;
assign video_vsync = vsync_d;
assign video_de    = visible_d & display_enable;
assign video_red   = (visible_d & display_enable) ? pixel8[7:5] : 3'b0;
assign video_green = (visible_d & display_enable) ? pixel8[4:2] : 3'b0;
assign video_blue  = (visible_d & display_enable) ? pixel8[1:0] : 2'b0;

endmodule
