`timescale 1ns / 1ps

module lenet_axi_slave (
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

localparam [15:0] ADDR_CTRL    = 16'h0000;
localparam [15:0] ADDR_STATUS  = 16'h0004;
localparam [15:0] ADDR_VERSION = 16'h0008;

localparam [15:0] ADDR_IMAGE   = 16'h0100;
localparam [15:0] ADDR_C1_W    = 16'h1000;
localparam [15:0] ADDR_C1_B    = 16'h1100;
localparam [15:0] ADDR_C2_W    = 16'h1200;
localparam [15:0] ADDR_C2_B    = 16'h2000;
localparam [15:0] ADDR_FC_W    = 16'h2100;
localparam [15:0] ADDR_FC_B    = 16'h7c00;
localparam [15:0] ADDR_FC_OUT  = 16'h7d00;

localparam [12:0] COUNT_IMAGE  = 13'd784;
localparam [12:0] COUNT_C1_W   = 13'd54;
localparam [12:0] COUNT_C1_B   = 13'd6;
localparam [12:0] COUNT_C2_W   = 13'd864;
localparam [12:0] COUNT_C2_B   = 13'd16;
localparam [12:0] COUNT_FC_W   = 13'd5760;
localparam [12:0] COUNT_FC_B   = 13'd10;
localparam [12:0] COUNT_FC_OUT = 13'd10;

localparam [3:0] BANK_IMAGE    = 4'd0;
localparam [3:0] BANK_C1_W     = 4'd1;
localparam [3:0] BANK_C1_B     = 4'd2;
localparam [3:0] BANK_C2_W     = 4'd3;
localparam [3:0] BANK_C2_B     = 4'd4;
localparam [3:0] BANK_FC_W     = 4'd5;
localparam [3:0] BANK_FC_B     = 4'd6;
localparam [3:0] BANK_FC_OUT   = 4'd11;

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
wire        core_busy;
wire        core_done;
wire [3:0]  core_predicted_digit;
wire [3:0]  core_stage;
reg         core_cfg_we;
reg [3:0]   core_cfg_bank;
reg [12:0]  core_cfg_addr;
reg [31:0]  core_cfg_wdata;
reg [3:0]   core_dbg_bank;
reg [12:0]  core_dbg_addr;
wire [31:0] core_dbg_rdata;

reg         done_latched;
reg         error_latched;
reg [3:0]   predicted_latched;

lenet_fixed_core u_lenet_fixed_core (
    .clk              (aclk),
    .resetn           (aresetn),
    .start            (core_start),
    .busy             (core_busy),
    .done             (core_done),
    .predicted_digit  (core_predicted_digit),
    .stage            (core_stage),
    .cfg_we           (core_cfg_we),
    .cfg_bank         (core_cfg_bank),
    .cfg_addr         (core_cfg_addr),
    .cfg_wdata        (core_cfg_wdata),
    .dbg_bank         (core_dbg_bank),
    .dbg_addr         (core_dbg_addr),
    .dbg_rdata        (core_dbg_rdata)
);

function in_range;
    input [15:0] addr;
    input [15:0] base;
    input [12:0] count;
    reg [15:0] byte_count;
    begin
        byte_count = {count, 2'b00};
        in_range = (addr[1:0] == 2'b00) && (addr >= base) && (addr < (base + byte_count));
    end
endfunction

function [12:0] word_index;
    input [15:0] addr;
    input [15:0] base;
    begin
        word_index = (addr - base) >> 2;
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

function [31:0] status_word;
    input dummy;
    begin
        status_word = {20'b0, predicted_latched, core_stage, 1'b0, error_latched, done_latched, core_busy};
    end
endfunction

function [31:0] read_word;
    input [31:0] addr;
    begin
        read_word = 32'b0;
        if (addr[15:0] == ADDR_STATUS) begin
            read_word = status_word(1'b0);
        end else if (addr[15:0] == ADDR_VERSION) begin
            read_word = 32'h4c454e31;
        end else if (in_range(addr[15:0], ADDR_IMAGE, COUNT_IMAGE) ||
                     in_range(addr[15:0], ADDR_FC_OUT, COUNT_FC_OUT)) begin
            read_word = core_dbg_rdata;
        end
    end
endfunction

always @(*) begin
    core_dbg_bank = 4'b0;
    core_dbg_addr = 13'b0;
    if (in_range(s_araddr[15:0], ADDR_IMAGE, COUNT_IMAGE)) begin
        core_dbg_bank = BANK_IMAGE;
        core_dbg_addr = word_index(s_araddr[15:0], ADDR_IMAGE);
    end else if (in_range(s_araddr[15:0], ADDR_FC_OUT, COUNT_FC_OUT)) begin
        core_dbg_bank = BANK_FC_OUT;
        core_dbg_addr = word_index(s_araddr[15:0], ADDR_FC_OUT);
    end
end

always @(posedge aclk or negedge aresetn) begin
    if (!aresetn) begin
        aw_pending       <= 1'b0;
        awid_reg         <= 5'b0;
        awaddr_reg       <= 32'b0;
        s_bid            <= 5'b0;
        s_bvalid         <= 1'b0;
        s_rid            <= 5'b0;
        s_rdata          <= 32'b0;
        s_rlast          <= 1'b0;
        s_rvalid         <= 1'b0;
        core_start       <= 1'b0;
        core_cfg_we      <= 1'b0;
        core_cfg_bank    <= 4'b0;
        core_cfg_addr    <= 13'b0;
        core_cfg_wdata   <= 32'b0;
        done_latched     <= 1'b0;
        error_latched    <= 1'b0;
        predicted_latched <= 4'b0;
    end else begin
        core_start  <= 1'b0;
        core_cfg_we <= 1'b0;

        if (core_done) begin
            done_latched      <= 1'b1;
            predicted_latched <= core_predicted_digit;
        end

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

            if (wr_addr[15:0] == ADDR_CTRL) begin
                if (s_wdata[1]) begin
                    done_latched  <= 1'b0;
                    error_latched <= 1'b0;
                end
                if (s_wdata[0]) begin
                    if (core_busy) begin
                        error_latched <= 1'b1;
                    end else begin
                        core_start   <= 1'b1;
                        done_latched <= 1'b0;
                    end
                end
            end else if (!core_busy) begin
                if (in_range(wr_addr[15:0], ADDR_IMAGE, COUNT_IMAGE)) begin
                    core_cfg_we    <= 1'b1;
                    core_cfg_bank  <= BANK_IMAGE;
                    core_cfg_addr  <= word_index(wr_addr[15:0], ADDR_IMAGE);
                    core_cfg_wdata <= apply_wstrb(32'b0, s_wdata, s_wstrb);
                end else if (in_range(wr_addr[15:0], ADDR_C1_W, COUNT_C1_W)) begin
                    core_cfg_we    <= 1'b1;
                    core_cfg_bank  <= BANK_C1_W;
                    core_cfg_addr  <= word_index(wr_addr[15:0], ADDR_C1_W);
                    core_cfg_wdata <= apply_wstrb(32'b0, s_wdata, s_wstrb);
                end else if (in_range(wr_addr[15:0], ADDR_C1_B, COUNT_C1_B)) begin
                    core_cfg_we    <= 1'b1;
                    core_cfg_bank  <= BANK_C1_B;
                    core_cfg_addr  <= word_index(wr_addr[15:0], ADDR_C1_B);
                    core_cfg_wdata <= apply_wstrb(32'b0, s_wdata, s_wstrb);
                end else if (in_range(wr_addr[15:0], ADDR_C2_W, COUNT_C2_W)) begin
                    core_cfg_we    <= 1'b1;
                    core_cfg_bank  <= BANK_C2_W;
                    core_cfg_addr  <= word_index(wr_addr[15:0], ADDR_C2_W);
                    core_cfg_wdata <= apply_wstrb(32'b0, s_wdata, s_wstrb);
                end else if (in_range(wr_addr[15:0], ADDR_C2_B, COUNT_C2_B)) begin
                    core_cfg_we    <= 1'b1;
                    core_cfg_bank  <= BANK_C2_B;
                    core_cfg_addr  <= word_index(wr_addr[15:0], ADDR_C2_B);
                    core_cfg_wdata <= apply_wstrb(32'b0, s_wdata, s_wstrb);
                end else if (in_range(wr_addr[15:0], ADDR_FC_W, COUNT_FC_W)) begin
                    core_cfg_we    <= 1'b1;
                    core_cfg_bank  <= BANK_FC_W;
                    core_cfg_addr  <= word_index(wr_addr[15:0], ADDR_FC_W);
                    core_cfg_wdata <= apply_wstrb(32'b0, s_wdata, s_wstrb);
                end else if (in_range(wr_addr[15:0], ADDR_FC_B, COUNT_FC_B)) begin
                    core_cfg_we    <= 1'b1;
                    core_cfg_bank  <= BANK_FC_B;
                    core_cfg_addr  <= word_index(wr_addr[15:0], ADDR_FC_B);
                    core_cfg_wdata <= apply_wstrb(32'b0, s_wdata, s_wstrb);
                end
            end else begin
                error_latched <= 1'b1;
            end
        end else if (b_fire) begin
            s_bvalid <= 1'b0;
        end

        if (ar_fire) begin
            s_rid    <= s_arid;
            s_rdata  <= read_word(s_araddr);
            s_rlast  <= 1'b1;
            s_rvalid <= 1'b1;
        end else if (r_fire) begin
            s_rvalid <= 1'b0;
        end
    end
end

endmodule



