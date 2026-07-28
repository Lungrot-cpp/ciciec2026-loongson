`timescale 1ns / 1ps

module person_count_axi_slave (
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
    input                       s_rready
);

localparam [11:0] ADDR_VERSION = 12'h018;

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

reg         core_start;
reg         core_cfg_we;
wire        core_busy;
wire        core_done;
wire [15:0] core_count;
reg [11:0]  core_cfg_addr;
reg [31:0]  core_cfg_wdata;
reg [11:0]  core_rd_addr;
wire [31:0] core_rd_data;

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

person_count_core #(
    .MAX_DET(64)
) u_person_count_core (
    .clk          (aclk),
    .resetn       (aresetn),
    .start        (core_start),
    .busy         (core_busy),
    .done         (core_done),
    .person_count (core_count),
    .cfg_we       (core_cfg_we),
    .cfg_addr     (core_cfg_addr),
    .cfg_wdata    (core_cfg_wdata),
    .rd_addr      (core_rd_addr),
    .rd_data      (core_rd_data)
);

always @(*) begin
    core_rd_addr = s_araddr[11:0];
end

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
        core_start    <= 1'b0;
        core_cfg_we   <= 1'b0;
        core_cfg_addr <= 12'b0;
        core_cfg_wdata <= 32'b0;
    end else begin
        core_start  <= 1'b0;
        core_cfg_we <= 1'b0;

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
            core_cfg_we <= 1'b1;
            core_cfg_addr <= wr_addr[11:0];
            core_cfg_wdata <= s_wdata;
            if (wr_addr[11:0] == 12'h000 && s_wdata[0]) begin
                core_start <= 1'b1;
            end
        end else if (b_fire) begin
            s_bvalid <= 1'b0;
        end

        if (ar_fire) begin
            s_rid    <= s_arid;
            s_rlast  <= 1'b1;
            s_rvalid <= 1'b1;
            if (s_araddr[11:0] == ADDR_VERSION) begin
                s_rdata <= 32'h50434e31;
            end else begin
                s_rdata <= core_rd_data;
            end
        end else if (r_fire) begin
            s_rvalid <= 1'b0;
            s_rlast  <= 1'b0;
        end
    end
end

endmodule

