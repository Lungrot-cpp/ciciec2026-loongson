`timescale 1ns / 1ps
`include "config.h"

`define UART_PSEL    u_soc_top.u_axi_uart_controller.uart0.PSEL
`define UART_PENABLE u_soc_top.u_axi_uart_controller.uart0.PENABLE
`define UART_PWRITE  u_soc_top.u_axi_uart_controller.uart0.PWRITE
`define UART_WADDR   u_soc_top.u_axi_uart_controller.uart0.PADDR[7:0]
`define UART_WDATA   u_soc_top.u_axi_uart_controller.uart0.PWDATA[7:0]

module tb_person_count_soc;

reg reset;
reg clk;
reg [3:0] touch_btn;
reg [31:0] dip_sw;

wire UART_RX;
wire UART_TX;
wire [2:0] video_red;
wire [2:0] video_green;
wire [1:0] video_blue;
wire video_hsync;
wire video_vsync;
wire video_clk;
wire video_de;
wire [15:0] leds;
wire [7:0] dpy0;
wire [7:0] dpy1;
wire [19:0] base_ram_addr;
wire [3:0] base_ram_be_n;
wire base_ram_ce_n;
wire base_ram_oe_n;
wire base_ram_we_n;
wire [19:0] ext_ram_addr;
wire [3:0] ext_ram_be_n;
wire ext_ram_ce_n;
wire ext_ram_oe_n;
wire ext_ram_we_n;
wire [31:0] base_ram_data;
wire [31:0] ext_ram_data;

integer timeout_cycles;
integer timeout_count;
integer uart_line_len;
integer captured_count;
reg pass_seen;
reg [7:0] uart_line [0:127];

initial begin
    clk = 1'b0;
    reset = 1'b1;
    dip_sw = 32'h0;
    touch_btn = 4'h0;
    pass_seen = 1'b0;
    captured_count = -1;
    uart_line_len = 0;
    if (!$value$plusargs("TIMEOUT_CYCLES=%d", timeout_cycles)) begin
        timeout_cycles = 80000000;
    end
    #2000;
    reset = 1'b0;
end

always #10 clk = ~clk;

soc_top #(.SIMULATION(1'b1)) u_soc_top (
    .clk           (clk),
    .reset         (reset),
    .touch_btn     (touch_btn),
    .dip_sw        (dip_sw),
    .video_red     (video_red),
    .video_green   (video_green),
    .video_blue    (video_blue),
    .video_hsync   (video_hsync),
    .video_vsync   (video_vsync),
    .video_clk     (video_clk),
    .video_de      (video_de),
    .leds          (leds),
    .dpy0          (dpy0),
    .dpy1          (dpy1),
    .base_ram_addr (base_ram_addr),
    .base_ram_be_n (base_ram_be_n),
    .base_ram_ce_n (base_ram_ce_n),
    .base_ram_oe_n (base_ram_oe_n),
    .base_ram_we_n (base_ram_we_n),
    .ext_ram_addr  (ext_ram_addr),
    .ext_ram_be_n  (ext_ram_be_n),
    .ext_ram_ce_n  (ext_ram_ce_n),
    .ext_ram_oe_n  (ext_ram_oe_n),
    .ext_ram_we_n  (ext_ram_we_n),
    .base_ram_data (base_ram_data),
    .ext_ram_data  (ext_ram_data),
    .UART_RX       (UART_RX),
    .UART_TX       (UART_TX)
);

sram_sp #(
    .AW        (18),
    .Init_File (`SRAM_Init_File)
) base_sram_sp (
    .ram_addr (base_ram_addr),
    .ram_be_n (base_ram_be_n),
    .ram_ce_n (base_ram_ce_n),
    .ram_oe_n (base_ram_oe_n),
    .ram_we_n (base_ram_we_n),
    .ram_data (base_ram_data)
);

sram_sp #(
    .AW        (20),
    .Init_File ("none")
) ext_sram_sp (
    .ram_addr (ext_ram_addr),
    .ram_be_n (ext_ram_be_n),
    .ram_ce_n (ext_ram_ce_n),
    .ram_oe_n (ext_ram_oe_n),
    .ram_we_n (ext_ram_we_n),
    .ram_data (ext_ram_data)
);

wire uart_wen;
wire uart_display;
wire [7:0] uart_data;
assign uart_wen = (`UART_PSEL == 1'b1) && (`UART_PENABLE == 1'b1) && (`UART_PWRITE == 1'b1);
assign uart_display = uart_wen && (`UART_WADDR == 8'h0);
assign uart_data = `UART_WDATA;

function line_eq_11;
    input [7:0] c0;
    input [7:0] c1;
    input [7:0] c2;
    input [7:0] c3;
    input [7:0] c4;
    input [7:0] c5;
    input [7:0] c6;
    input [7:0] c7;
    input [7:0] c8;
    input [7:0] c9;
    input [7:0] c10;
    begin
        line_eq_11 = (uart_line_len == 11) &&
            (uart_line[0] == c0) && (uart_line[1] == c1) &&
            (uart_line[2] == c2) && (uart_line[3] == c3) &&
            (uart_line[4] == c4) && (uart_line[5] == c5) &&
            (uart_line[6] == c6) && (uart_line[7] == c7) &&
            (uart_line[8] == c8) && (uart_line[9] == c9) &&
            (uart_line[10] == c10);
    end
endfunction

function line_is_person_pass;
    input dummy;
    begin
        line_is_person_pass = line_eq_11("P","E","R","S","O","N","_","P","A","S","S");
    end
endfunction

function line_is_person_done;
    input dummy;
    begin
        line_is_person_done = line_eq_11("P","E","R","S","O","N","_","D","O","N","E");
    end
endfunction

function line_is_person_fail;
    input dummy;
    begin
        line_is_person_fail = line_eq_11("P","E","R","S","O","N","_","F","A","I","L");
    end
endfunction

function line_is_person_timeout;
    input dummy;
    begin
        line_is_person_timeout = (uart_line_len == 14) &&
            (uart_line[0] == "P") && (uart_line[1] == "E") &&
            (uart_line[2] == "R") && (uart_line[3] == "S") &&
            (uart_line[4] == "O") && (uart_line[5] == "N") &&
            (uart_line[6] == "_") && (uart_line[7] == "T") &&
            (uart_line[8] == "I") && (uart_line[9] == "M") &&
            (uart_line[10] == "E") && (uart_line[11] == "O") &&
            (uart_line[12] == "U") && (uart_line[13] == "T");
    end
endfunction

task process_uart_line;
    begin
        if ((uart_line_len == 14) &&
            (uart_line[0] == "P") && (uart_line[1] == "E") &&
            (uart_line[2] == "R") && (uart_line[3] == "S") &&
            (uart_line[4] == "O") && (uart_line[5] == "N") &&
            (uart_line[6] == "_") && (uart_line[7] == "C") &&
            (uart_line[8] == "O") && (uart_line[9] == "U") &&
            (uart_line[10] == "N") && (uart_line[11] == "T") &&
            (uart_line[12] == "=")) begin
            captured_count = uart_line[13] - "0";
        end
        if (line_is_person_pass(1'b0)) begin
            pass_seen = 1'b1;
        end
        if (line_is_person_fail(1'b0) || line_is_person_timeout(1'b0)) begin
            $display("[PERSON_SOC_TB] FAIL marker detected");
            $finish;
        end
        if (line_is_person_done(1'b0)) begin
            $display("[PERSON_SOC_TB] RESULT: person_count=%0d", captured_count);
            if (pass_seen && captured_count == 4) begin
                $display("[PERSON_SOC_TB] PASS: UART reported PERSON_PASS and PERSON_DONE");
            end else begin
                $display("[PERSON_SOC_TB] FAIL: missing pass or wrong count");
            end
            $finish;
        end
    end
endtask

always @(posedge clk) begin
    if (uart_display) begin
        if (uart_data != 8'hff) begin
            $write("%c", uart_data);
        end
        if (uart_data == 8'h0a) begin
            process_uart_line;
            uart_line_len <= 0;
        end else if (uart_data != 8'h0d) begin
            if (uart_line_len < 128) begin
                uart_line[uart_line_len] <= uart_data;
                uart_line_len <= uart_line_len + 1;
            end else begin
                uart_line_len <= 0;
            end
        end
    end
end

initial begin
    timeout_count = 0;
    while (timeout_count < timeout_cycles) begin
        @(posedge clk);
        timeout_count = timeout_count + 1;
    end
    $display("[PERSON_SOC_TB] FAIL: timeout after %0d cycles", timeout_cycles);
    $finish;
end

endmodule
