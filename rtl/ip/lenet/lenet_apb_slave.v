`timescale 1ns / 1ps

module lenet_apb_slave (
    input                       pclk,
    input                       presetn,
    input                       psel,
    input                       penable,
    input                       pwrite,
    input  [31:0]               paddr,
    input  [31:0]               pwdata,
    input  [3:0]                pstrb,
    output reg [31:0]           prdata,
    output                      pready,
    output                      pslverr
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

assign pready  = 1'b1;
assign pslverr = 1'b0;

wire apb_access = psel & penable;
wire apb_write  = apb_access & pwrite;
wire apb_read   = apb_access & !pwrite;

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
    .clk              (pclk),
    .resetn           (presetn),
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
    if (in_range(paddr[15:0], ADDR_IMAGE, COUNT_IMAGE)) begin
        core_dbg_bank = BANK_IMAGE;
        core_dbg_addr = word_index(paddr[15:0], ADDR_IMAGE);
    end else if (in_range(paddr[15:0], ADDR_FC_OUT, COUNT_FC_OUT)) begin
        core_dbg_bank = BANK_FC_OUT;
        core_dbg_addr = word_index(paddr[15:0], ADDR_FC_OUT);
    end
end

always @(posedge pclk or negedge presetn) begin
    if (!presetn) begin
        prdata            <= 32'b0;
        core_start        <= 1'b0;
        core_cfg_we       <= 1'b0;
        core_cfg_bank     <= 4'b0;
        core_cfg_addr     <= 13'b0;
        core_cfg_wdata    <= 32'b0;
        done_latched      <= 1'b0;
        error_latched     <= 1'b0;
        predicted_latched <= 4'b0;
    end else begin
        core_start  <= 1'b0;
        core_cfg_we <= 1'b0;

        if (core_done) begin
            done_latched      <= 1'b1;
            predicted_latched <= core_predicted_digit;
        end

        if (apb_read) begin
            prdata <= read_word(paddr);
        end

        if (apb_write) begin
            if (paddr[15:0] == ADDR_CTRL) begin
                if (pwdata[1]) begin
                    done_latched  <= 1'b0;
                    error_latched <= 1'b0;
                end
                if (pwdata[0]) begin
                    if (core_busy) begin
                        error_latched <= 1'b1;
                    end else begin
                        core_start   <= 1'b1;
                        done_latched <= 1'b0;
                    end
                end
            end else if (!core_busy) begin
                if (in_range(paddr[15:0], ADDR_IMAGE, COUNT_IMAGE)) begin
                    core_cfg_we    <= 1'b1;
                    core_cfg_bank  <= BANK_IMAGE;
                    core_cfg_addr  <= word_index(paddr[15:0], ADDR_IMAGE);
                    core_cfg_wdata <= apply_wstrb(32'b0, pwdata, pstrb);
                end else if (in_range(paddr[15:0], ADDR_C1_W, COUNT_C1_W)) begin
                    core_cfg_we    <= 1'b1;
                    core_cfg_bank  <= BANK_C1_W;
                    core_cfg_addr  <= word_index(paddr[15:0], ADDR_C1_W);
                    core_cfg_wdata <= apply_wstrb(32'b0, pwdata, pstrb);
                end else if (in_range(paddr[15:0], ADDR_C1_B, COUNT_C1_B)) begin
                    core_cfg_we    <= 1'b1;
                    core_cfg_bank  <= BANK_C1_B;
                    core_cfg_addr  <= word_index(paddr[15:0], ADDR_C1_B);
                    core_cfg_wdata <= apply_wstrb(32'b0, pwdata, pstrb);
                end else if (in_range(paddr[15:0], ADDR_C2_W, COUNT_C2_W)) begin
                    core_cfg_we    <= 1'b1;
                    core_cfg_bank  <= BANK_C2_W;
                    core_cfg_addr  <= word_index(paddr[15:0], ADDR_C2_W);
                    core_cfg_wdata <= apply_wstrb(32'b0, pwdata, pstrb);
                end else if (in_range(paddr[15:0], ADDR_C2_B, COUNT_C2_B)) begin
                    core_cfg_we    <= 1'b1;
                    core_cfg_bank  <= BANK_C2_B;
                    core_cfg_addr  <= word_index(paddr[15:0], ADDR_C2_B);
                    core_cfg_wdata <= apply_wstrb(32'b0, pwdata, pstrb);
                end else if (in_range(paddr[15:0], ADDR_FC_W, COUNT_FC_W)) begin
                    core_cfg_we    <= 1'b1;
                    core_cfg_bank  <= BANK_FC_W;
                    core_cfg_addr  <= word_index(paddr[15:0], ADDR_FC_W);
                    core_cfg_wdata <= apply_wstrb(32'b0, pwdata, pstrb);
                end else if (in_range(paddr[15:0], ADDR_FC_B, COUNT_FC_B)) begin
                    core_cfg_we    <= 1'b1;
                    core_cfg_bank  <= BANK_FC_B;
                    core_cfg_addr  <= word_index(paddr[15:0], ADDR_FC_B);
                    core_cfg_wdata <= apply_wstrb(32'b0, pwdata, pstrb);
                end
            end else begin
                error_latched <= 1'b1;
            end
        end
    end
end

endmodule



