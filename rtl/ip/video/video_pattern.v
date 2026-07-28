`timescale 1ns / 1ps

module video_pattern (
    input        clk,
    input        resetn,
    output reg   video_clk,
    output [2:0] video_red,
    output [2:0] video_green,
    output [1:0] video_blue,
    output       video_hsync,
    output       video_vsync,
    output       video_de
);

localparam H_VISIBLE = 10'd640;
localparam H_FRONT   = 10'd16;
localparam H_SYNC    = 10'd96;
localparam H_BACK    = 10'd48;
localparam H_TOTAL   = 10'd800;
localparam V_VISIBLE = 10'd480;
localparam V_FRONT   = 10'd10;
localparam V_SYNC    = 10'd2;
localparam V_BACK    = 10'd33;
localparam V_TOTAL   = 10'd525;

reg [9:0] h_cnt;
reg [9:0] v_cnt;
reg [7:0] r8;
reg [7:0] g8;
reg [7:0] b8;

wire visible = (h_cnt < H_VISIBLE) && (v_cnt < V_VISIBLE);
wire hsync_active = (h_cnt >= (H_VISIBLE + H_FRONT)) &&
                    (h_cnt <  (H_VISIBLE + H_FRONT + H_SYNC));
wire vsync_active = (v_cnt >= (V_VISIBLE + V_FRONT)) &&
                    (v_cnt <  (V_VISIBLE + V_FRONT + V_SYNC));

wire box0 = (h_cnt >= 10'd39  && h_cnt <= 10'd196 && v_cnt >= 10'd212 && v_cnt <= 10'd479);
wire box1 = (h_cnt >= 10'd535 && h_cnt <= 10'd639 && v_cnt >= 10'd209 && v_cnt <= 10'd467);
wire box2 = (h_cnt >= 10'd177 && h_cnt <= 10'd276 && v_cnt >= 10'd216 && v_cnt <= 10'd457);
wire box3 = (h_cnt >= 10'd0   && h_cnt <= 10'd50  && v_cnt >= 10'd293 && v_cnt <= 10'd465);

wire edge0 = box0 && ((h_cnt < 10'd42)  || (h_cnt > 10'd193) || (v_cnt < 10'd215) || (v_cnt > 10'd476));
wire edge1 = box1 && ((h_cnt < 10'd538) || (h_cnt > 10'd636) || (v_cnt < 10'd212) || (v_cnt > 10'd464));
wire edge2 = box2 && ((h_cnt < 10'd180) || (h_cnt > 10'd273) || (v_cnt < 10'd219) || (v_cnt > 10'd454));
wire edge3 = box3 && ((h_cnt < 10'd3)   || (h_cnt > 10'd47)  || (v_cnt < 10'd296) || (v_cnt > 10'd462));
wire any_edge = edge0 || edge1 || edge2 || edge3;

always @(posedge clk or negedge resetn) begin
    if (!resetn) begin
        video_clk <= 1'b0;
    end else begin
        video_clk <= ~video_clk;
    end
end

always @(posedge video_clk or negedge resetn) begin
    if (!resetn) begin
        h_cnt <= 10'd0;
        v_cnt <= 10'd0;
    end else if (h_cnt == H_TOTAL - 10'd1) begin
        h_cnt <= 10'd0;
        if (v_cnt == V_TOTAL - 10'd1) begin
            v_cnt <= 10'd0;
        end else begin
            v_cnt <= v_cnt + 10'd1;
        end
    end else begin
        h_cnt <= h_cnt + 10'd1;
    end
end

always @(*) begin
    if (!visible) begin
        r8 = 8'd0;
        g8 = 8'd0;
        b8 = 8'd0;
    end else if (any_edge) begin
        r8 = 8'd255;
        g8 = 8'd220;
        b8 = 8'd0;
    end else if (box0 || box1 || box2 || box3) begin
        r8 = 8'd32;
        g8 = 8'd96;
        b8 = 8'd128;
    end else if (v_cnt < 10'd80) begin
        r8 = 8'd0;
        g8 = 8'd80;
        b8 = 8'd160;
    end else if (h_cnt[7]) begin
        r8 = 8'd28;
        g8 = 8'd44;
        b8 = 8'd68;
    end else begin
        r8 = 8'd16;
        g8 = 8'd28;
        b8 = 8'd48;
    end
end

assign video_hsync = ~hsync_active;
assign video_vsync = ~vsync_active;
assign video_de    = visible;
assign video_red   = r8[7:5];
assign video_green = g8[7:5];
assign video_blue  = b8[7:6];

endmodule
