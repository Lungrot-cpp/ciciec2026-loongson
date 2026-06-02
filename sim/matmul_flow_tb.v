`timescale 1ns / 1ps
`include "config.h"

`define UART_PSEL   u_soc_top.u_axi_uart_controller.uart0.PSEL
`define UART_PENABLE u_soc_top.u_axi_uart_controller.uart0.PENABLE
`define UART_PWRITE u_soc_top.u_axi_uart_controller.uart0.PWRITE
`define UART_WADDR  u_soc_top.u_axi_uart_controller.uart0.PADDR[7:0]
`define UART_WDATA  u_soc_top.u_axi_uart_controller.uart0.PWDATA[7:0]

module tb_matmul_flow;

localparam EXTRAM_WORDS = 1048576;
localparam DONE_LEN = 12;
localparam WORDS_PER_SOURCE_GROUP = 32;
localparam WORDS_PER_RESULT_GROUP = 48;
localparam DEFAULT_GROUPS = 32'd50;
localparam FULL_EVAL_GROUPS = 32'd5000;
localparam UART_LINE_MAX = 80;
localparam PC_CALL_MAIN        = 32'h1c0001bc;
localparam PC_MAIN_ENTRY       = 32'h1c000240;
localparam PC_MATMUL_INIT      = 32'h1c000274;
localparam PC_START_PRINTF     = 32'h1c0002a8;
localparam PC_MATMUL_LOAD_LOOP = 32'h1c000314;
localparam PC_MATMUL_WAIT      = 32'h1c000488;
localparam PC_MATMUL_STORE     = 32'h1c00049c;
localparam PC_CRC32_RESULTS    = 32'h1c0004f8;
localparam PC_PRINT_CRC32      = 32'h1c0007bc;
localparam PC_PRINT_DONE       = 32'h1c0007e0;
localparam PC_MAIN_RETURN      = 32'h1c0007f4;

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

reg [31:0] expected_mem [0:EXTRAM_WORDS-1];
reg [8*256-1:0] boot_bin;
reg [8*256-1:0] input_hex;
reg [31:0] group_num;
reg [31:0] timeout_cycles;
reg [31:0] progress_cycles;
reg [31:0] verbose_progress;
reg [31:0] uart_shift [0:DONE_LEN-1];
reg [7:0] uart_line [0:UART_LINE_MAX-1];
reg boot_bin_from_plusarg;
reg input_hex_from_plusarg;
reg done_seen;
reg start_seen;
reg crc_seen;
reg crc_match;
reg [31:0] expected_crc32;
reg [31:0] reported_crc32;
integer i;
integer err_count;
integer check_words;
integer source_words;
integer result_base_word;
integer result_words;
integer result_end_word;
integer timeout_count;
integer uart_count;
integer uart_line_len;
integer file_fd;
integer boot_word_count;
integer boot_byte_count;
integer boot_c0;
integer boot_c1;
integer boot_c2;
integer boot_c3;
integer preload_unknown_count;
integer matmul_write_rsp_count;
integer matmul_read_rsp_count;
integer ram_read_rsp_count;
integer cpu_read_req_count;
integer cpu_write_rsp_count;
integer group_index;
integer row_index;
integer col_index;
integer k_index;
integer c_index;
reg [65:0] c_acc;
reg [63:0] c_product;
reg [31:0] last_debug_pc;
reg [31:0] same_pc_cycles;
reg main_seen;
reg matmul_access_seen;
reg done_printf_seen;
reg [8*32-1:0] phase_text;

initial begin
    clk = 1'b0;
    forever #10 clk = ~clk;
end

initial begin
    // SIM_FIX: default names are relative; resolve_input_files tries common xsim/Vivado working directories.
    boot_bin = "sdk/user-sample.bin";
    input_hex = "tools/matmul_testdata/matmul_source_ab.hex";
    // Default local simulation is short. For full evaluation:
    //   1. Rebuild software with MATMUL_GROUP_NUM=5000.
    //   2. Run simulation with +GROUPS=5000.
    // Keep software MATMUL_GROUP_NUM and testbench +GROUPS identical.
    group_num = DEFAULT_GROUPS;
    timeout_cycles = 32'd20000000;
    progress_cycles = 32'd100000;
    verbose_progress = 1'b0;

    boot_bin_from_plusarg = $value$plusargs("BOOT_BIN=%s", boot_bin);
    input_hex_from_plusarg = $value$plusargs("INPUT_HEX=%s", input_hex);
    if (!$value$plusargs("GROUPS=%d", group_num)) begin
    end
    if (!$value$plusargs("TIMEOUT_CYCLES=%d", timeout_cycles)) begin
    end
    if (!$value$plusargs("PROGRESS_CYCLES=%d", progress_cycles)) begin
    end
    if (!$value$plusargs("VERBOSE_PROGRESS=%d", verbose_progress)) begin
    end

    reset = 1'b1;
    touch_btn = 4'h0;
    dip_sw = 32'h0000_abcd;
    done_seen = 1'b0;
    start_seen = 1'b0;
    crc_seen = 1'b0;
    crc_match = 1'b0;
    expected_crc32 = 32'b0;
    reported_crc32 = 32'b0;
    timeout_count = 0;
    uart_count = 0;
    uart_line_len = 0;
    matmul_write_rsp_count = 0;
    matmul_read_rsp_count = 0;
    ram_read_rsp_count = 0;
    cpu_read_req_count = 0;
    cpu_write_rsp_count = 0;
    last_debug_pc = 32'b0;
    same_pc_cycles = 32'b0;
    main_seen = 1'b0;
    matmul_access_seen = 1'b0;
    done_printf_seen = 1'b0;

    for (i = 0; i < DONE_LEN; i = i + 1) begin
        uart_shift[i] = 32'b0;
    end
    for (i = 0; i < UART_LINE_MAX; i = i + 1) begin
        uart_line[i] = 8'b0;
    end

    source_words = group_num * WORDS_PER_SOURCE_GROUP;
    result_base_word = source_words;
    result_words = group_num * WORDS_PER_RESULT_GROUP;
    result_end_word = result_base_word + result_words;

    if (result_end_word > EXTRAM_WORDS) begin
        $display("[MATMUL_TB] CONFIG ERROR: groups=%0d needs %0d words, ExtRAM only has %0d words",
                 group_num, result_end_word, EXTRAM_WORDS);
        $finish;
    end

    $display("[MATMUL_TB] required files:");
    resolve_input_files;
    $display("[MATMUL_TB] groups=%0d timeout_cycles=%0d progress_cycles=%0d",
             group_num, timeout_cycles, progress_cycles);
    $display("[MATMUL_TB] switch groups: default=%0d; full evaluation uses +GROUPS=%0d with software built as MATMUL_GROUP_NUM=%0d",
             DEFAULT_GROUPS, FULL_EVAL_GROUPS, FULL_EVAL_GROUPS);
    $display("[MATMUL_TB] example: make MATMUL_GROUP_NUM=%0d, then run xsim with +GROUPS=%0d +TIMEOUT_CYCLES=100000000 +PROGRESS_CYCLES=1000000",
             FULL_EVAL_GROUPS, FULL_EVAL_GROUPS);
    $display("[MATMUL_TB] layout: input words [0:%0d], result words [%0d:%0d]",
             source_words - 1, result_base_word, result_end_word - 1);

    load_boot_program;
    clear_ext_and_expected;
    $display("[MATMUL_TB] loading ExtRAM A/B input into ext_sram_sp.BRAM");
    $readmemh(input_hex, ext_sram_sp.BRAM, 0, source_words - 1);
    clear_result_region_after_input_load;
    build_expected_from_input;
    calc_expected_crc32;
    check_preload_samples;

    #2000;
    $display("[MATMUL_TB] release reset and start timing");
    reset = 1'b0;
end

function has_unknown32;
    input [31:0] value;
    begin
        has_unknown32 = (^value === 1'bx);
    end
endfunction

task check_required_file;
    input [8*32-1:0] label;
    input [8*256-1:0] path;
    begin
        file_fd = $fopen(path, "r");
        if (file_fd == 0) begin
            $display("[MATMUL_TB] FILE ERROR: missing %0s: %0s", label, path);
            $finish;
        end else begin
            $display("[MATMUL_TB] FILE OK: %0s: %0s", label, path);
            $fclose(file_fd);
        end
    end
endtask

task try_file;
    input [8*256-1:0] path;
    output ok;
    begin
        file_fd = $fopen(path, "r");
        ok = (file_fd != 0);
        if (ok) begin
            $fclose(file_fd);
        end
    end
endtask

task try_boot_candidate;
    input [8*256-1:0] candidate;
    inout found;
    reg ok;
    begin
        if (!found) begin
            try_file(candidate, ok);
            if (ok) begin
                boot_bin = candidate;
                found = 1'b1;
            end
        end
    end
endtask

task try_input_candidate;
    input [8*256-1:0] candidate;
    inout found;
    reg ok;
    begin
        if (!found) begin
            try_file(candidate, ok);
            if (ok) begin
                input_hex = candidate;
                found = 1'b1;
            end
        end
    end
endtask

task resolve_boot_bin;
    reg found;
    reg ok;
    begin
        found = 1'b0;

        if (boot_bin_from_plusarg) begin
            try_file(boot_bin, ok);
            if (!ok) begin
                $display("[MATMUL_TB] FILE ERROR: +BOOT_BIN path not found: %0s", boot_bin);
                $finish;
            end
            found = 1'b1;
        end else begin
            /*
             * SIM_FIX: keep paths relative and portable. xsim may run from the
             * repository root, sim/, fpga/project/, or Vivado's behav/xsim dir.
             */
            try_boot_candidate("sdk/user-sample.bin", found);
            try_boot_candidate("../sdk/user-sample.bin", found);
            try_boot_candidate("../../sdk/user-sample.bin", found);
            try_boot_candidate("../../../sdk/user-sample.bin", found);
            try_boot_candidate("../../../../sdk/user-sample.bin", found);
            try_boot_candidate("../../../../../sdk/user-sample.bin", found);
            try_boot_candidate("../../../../../../sdk/user-sample.bin", found);
            try_boot_candidate("ciciec2026_loongson_regional/sdk/user-sample.bin", found);
        end

        if (!found) begin
            $display("[MATMUL_TB] FILE ERROR: missing BaseRAM program. Tried relative sdk/user-sample.bin paths.");
            $finish;
        end

        $display("[MATMUL_TB] FILE OK: BaseRAM program: %0s", boot_bin);
    end
endtask

task resolve_input_hex;
    reg found;
    reg ok;
    begin
        found = 1'b0;

        if (input_hex_from_plusarg) begin
            try_file(input_hex, ok);
            if (!ok) begin
                $display("[MATMUL_TB] FILE ERROR: +INPUT_HEX path not found: %0s", input_hex);
                $finish;
            end
            found = 1'b1;
        end else begin
            /*
             * SIM_FIX: keep paths relative and portable. xsim may run from the
             * repository root, sim/, fpga/project/, or Vivado's behav/xsim dir.
             */
            try_input_candidate("tools/matmul_testdata/matmul_source_ab.hex", found);
            try_input_candidate("../tools/matmul_testdata/matmul_source_ab.hex", found);
            try_input_candidate("../../tools/matmul_testdata/matmul_source_ab.hex", found);
            try_input_candidate("../../../tools/matmul_testdata/matmul_source_ab.hex", found);
            try_input_candidate("../../../../tools/matmul_testdata/matmul_source_ab.hex", found);
            try_input_candidate("../../../../../tools/matmul_testdata/matmul_source_ab.hex", found);
            try_input_candidate("../../../../../../tools/matmul_testdata/matmul_source_ab.hex", found);
            try_input_candidate("ciciec2026_loongson_regional/tools/matmul_testdata/matmul_source_ab.hex", found);
        end

        if (!found) begin
            $display("[MATMUL_TB] FILE ERROR: missing ExtRAM A/B input. Tried relative tools/matmul_testdata paths.");
            $finish;
        end

        $display("[MATMUL_TB] FILE OK: ExtRAM A/B input: %0s", input_hex);
    end
endtask

task resolve_input_files;
    begin
        resolve_boot_bin;
        resolve_input_hex;
    end
endtask

task load_boot_program;
    begin
        for (i = 0; i < EXTRAM_WORDS; i = i + 1) begin
            base_sram_sp.BRAM[i] = 32'b0;
        end

        boot_word_count = 0;
        boot_byte_count = 0;
        file_fd = $fopen(boot_bin, "rb");
        if (file_fd == 0) begin
            $display("[MATMUL_TB] FILE ERROR: cannot reopen BaseRAM program: %0s", boot_bin);
            $finish;
        end

        boot_c0 = $fgetc(file_fd);
        while (boot_c0 != -1) begin
            boot_c1 = $fgetc(file_fd);
            boot_c2 = $fgetc(file_fd);
            boot_c3 = $fgetc(file_fd);
            if (boot_c1 == -1) begin
                boot_c1 = 0;
            end
            if (boot_c2 == -1) begin
                boot_c2 = 0;
            end
            if (boot_c3 == -1) begin
                boot_c3 = 0;
            end

            if (boot_word_count >= EXTRAM_WORDS) begin
                $display("[MATMUL_TB] PRELOAD ERROR: BaseRAM program is larger than BaseRAM");
                $finish;
            end
            base_sram_sp.BRAM[boot_word_count] =
                {boot_c3[7:0], boot_c2[7:0], boot_c1[7:0], boot_c0[7:0]};
            boot_word_count = boot_word_count + 1;
            boot_byte_count = boot_byte_count + 4;
            boot_c0 = $fgetc(file_fd);
        end
        $fclose(file_fd);

        $display("[MATMUL_TB] BaseRAM program loaded from %0s", boot_bin);
        $display("[MATMUL_TB] BaseRAM words=%0d padded_bytes=%0d sample base[0]=%08x base[1]=%08x base[2]=%08x base[3]=%08x",
                 boot_word_count, boot_word_count * 4,
                 base_sram_sp.BRAM[0], base_sram_sp.BRAM[1],
                 base_sram_sp.BRAM[2], base_sram_sp.BRAM[3]);
        if ((boot_word_count == 0) || has_unknown32(base_sram_sp.BRAM[0])) begin
            $display("[MATMUL_TB] PRELOAD ERROR: BaseRAM program did not load a valid first word");
            $finish;
        end
    end
endtask

task clear_ext_and_expected;
    begin
        for (i = 0; i < EXTRAM_WORDS; i = i + 1) begin
            ext_sram_sp.BRAM[i] = 32'b0;
            expected_mem[i] = 32'b0;
        end
    end
endtask

task clear_result_region_after_input_load;
    begin
        /*
         * SIM_FIX: Vivado xsim can still leave later lines from a short A/B hex
         * file in the hierarchical BRAM after $readmemh(..., start, finish).
         * The matrix task requires the result region to start as zero-filled.
         */
        for (i = result_base_word; i < result_end_word; i = i + 1) begin
            ext_sram_sp.BRAM[i] = 32'b0;
        end
    end
endtask

task build_expected_from_input;
    begin
        for (i = 0; i < source_words; i = i + 1) begin
            expected_mem[i] = ext_sram_sp.BRAM[i];
        end

        for (group_index = 0; group_index < group_num; group_index = group_index + 1) begin
            for (row_index = 0; row_index < 4; row_index = row_index + 1) begin
                for (col_index = 0; col_index < 4; col_index = col_index + 1) begin
                    c_acc = 66'b0;
                    for (k_index = 0; k_index < 4; k_index = k_index + 1) begin
                        c_product =
                            {32'b0, ext_sram_sp.BRAM[group_index * WORDS_PER_SOURCE_GROUP + row_index * 4 + k_index]} *
                            {32'b0, ext_sram_sp.BRAM[group_index * WORDS_PER_SOURCE_GROUP + 16 + k_index * 4 + col_index]};
                        c_acc = c_acc + {2'b0, c_product};
                    end

                    c_index = result_base_word +
                              group_index * WORDS_PER_RESULT_GROUP +
                              (row_index * 4 + col_index) * 3;
                    expected_mem[c_index + 0] = c_acc[31:0];
                    expected_mem[c_index + 1] = c_acc[63:32];
                    expected_mem[c_index + 2] = {30'b0, c_acc[65:64]};
                end
            end
        end

        $display("[MATMUL_TB] expected result image built from fixed A/B input");
    end
endtask

function [31:0] crc32_update_byte;
    input [31:0] crc;
    input [7:0] data;
    integer bit_index;
    reg [31:0] next_crc;
    begin
        next_crc = crc ^ {24'b0, data};
        for (bit_index = 0; bit_index < 8; bit_index = bit_index + 1) begin
            if (next_crc[0]) begin
                next_crc = (next_crc >> 1) ^ 32'hedb88320;
            end else begin
                next_crc = next_crc >> 1;
            end
        end
        crc32_update_byte = next_crc;
    end
endfunction

function [31:0] crc32_update_word_le;
    input [31:0] crc;
    input [31:0] data;
    reg [31:0] next_crc;
    begin
        next_crc = crc32_update_byte(crc, data[7:0]);
        next_crc = crc32_update_byte(next_crc, data[15:8]);
        next_crc = crc32_update_byte(next_crc, data[23:16]);
        next_crc = crc32_update_byte(next_crc, data[31:24]);
        crc32_update_word_le = next_crc;
    end
endfunction

task calc_expected_crc32;
    reg [31:0] crc;
    reg [31:0] word;
    begin
        crc = 32'hffffffff;
        for (i = 0; i < result_words; i = i + 1) begin
            word = expected_mem[result_base_word + i];
            if ((i % 3) == 2) begin
                word = word & 32'h00000003;
            end
            crc = crc32_update_word_le(crc, word);
        end
        expected_crc32 = ~crc;
        $display("[MATMUL_TB] expected CRC32=%08x over %0d result bytes",
                 expected_crc32, result_words * 4);
    end
endtask

task check_preload_samples;
    begin
        preload_unknown_count = 0;
        for (i = 0; i < source_words; i = i + 1) begin
            if (has_unknown32(ext_sram_sp.BRAM[i]) || has_unknown32(expected_mem[i])) begin
                preload_unknown_count = preload_unknown_count + 1;
            end
        end
        for (i = result_base_word; i < result_end_word; i = i + 1) begin
            if (has_unknown32(expected_mem[i])) begin
                preload_unknown_count = preload_unknown_count + 1;
            end
        end

        $display("[MATMUL_TB] preload sample ext[0]=%08x ext[1]=%08x ext[%0d]=%08x ext[%0d]=%08x",
                 ext_sram_sp.BRAM[0], ext_sram_sp.BRAM[1],
                 source_words - 1, ext_sram_sp.BRAM[source_words - 1],
                 result_base_word, ext_sram_sp.BRAM[result_base_word]);
        $display("[MATMUL_TB] expected sample exp[0]=%08x exp[1]=%08x exp[%0d]=%08x exp[%0d]=%08x",
                 expected_mem[0], expected_mem[1],
                 result_base_word, expected_mem[result_base_word],
                 result_end_word - 1, expected_mem[result_end_word - 1]);
        if (preload_unknown_count != 0) begin
            $display("[MATMUL_TB] PRELOAD ERROR: %0d words contain X/Z in the checked source/expected result window",
                     preload_unknown_count);
            $finish;
        end
        $display("[MATMUL_TB] PRELOAD OK: checked %0d source words and %0d expected result words with no X/Z",
                 source_words, result_words);
    end
endtask

always @(posedge clk) begin
    if (!reset && !done_seen) begin
        timeout_count <= timeout_count + 1;

        if (u_soc_top.debug_wb_pc == last_debug_pc) begin
            same_pc_cycles <= same_pc_cycles + 1;
        end else begin
            last_debug_pc <= u_soc_top.debug_wb_pc;
            same_pc_cycles <= 32'b0;
        end

        if (u_soc_top.cpu_arvalid && u_soc_top.cpu_arready) begin
            cpu_read_req_count <= cpu_read_req_count + 1;
        end
        if (u_soc_top.cpu_bvalid && u_soc_top.cpu_bready) begin
            cpu_write_rsp_count <= cpu_write_rsp_count + 1;
        end
        if (u_soc_top.ram_rvalid && u_soc_top.ram_rready) begin
            ram_read_rsp_count <= ram_read_rsp_count + 1;
        end
        if (u_soc_top.axiOut_7_bvalid && u_soc_top.axiOut_7_bready) begin
            matmul_write_rsp_count <= matmul_write_rsp_count + 1;
            matmul_access_seen <= 1'b1;
        end
        if (u_soc_top.axiOut_7_rvalid && u_soc_top.axiOut_7_rready) begin
            matmul_read_rsp_count <= matmul_read_rsp_count + 1;
            matmul_access_seen <= 1'b1;
        end

        if (!main_seen && (u_soc_top.debug_wb_pc >= PC_MAIN_ENTRY)) begin
            main_seen <= 1'b1;
            $display("[MATMUL_TB] stage: entered main at cycles=%0d pc=%08x inst=%08x",
                     timeout_count, u_soc_top.debug_wb_pc, u_soc_top.debug_wb_inst);
        end
        if (!done_printf_seen && (u_soc_top.debug_wb_pc >= PC_PRINT_CRC32) &&
            (u_soc_top.debug_wb_pc < PC_MAIN_RETURN)) begin
            done_printf_seen <= 1'b1;
            $display("[MATMUL_TB] stage: software reached CRC/DONE print path at cycles=%0d pc=%08x",
                     timeout_count, u_soc_top.debug_wb_pc);
        end

        if ((progress_cycles != 0) && (timeout_count != 0) && (uart_line_len == 0) &&
            ((timeout_count % progress_cycles) == 0)) begin
            print_progress;
        end
        if (timeout_count >= timeout_cycles) begin
            $display("");
            $display("[MATMUL_TB] TIMEOUT: MATMUL_DONE was not printed");
            $display("[MATMUL_TB] debug_wb_pc = %08x", u_soc_top.debug_wb_pc);
            print_progress;
            $display("[MATMUL_TB] matmul busy=%0d done=%0d error=%0d",
                     u_soc_top.u_matmul_axi_slave.busy,
                     u_soc_top.u_matmul_axi_slave.done,
                     u_soc_top.u_matmul_axi_slave.error);
            $finish;
        end
    end
end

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
    .AW(20),
    .Init_File("none")
) base_sram_sp (
    .ram_addr (base_ram_addr),
    .ram_be_n (base_ram_be_n),
    .ram_ce_n (base_ram_ce_n),
    .ram_oe_n (base_ram_oe_n),
    .ram_we_n (base_ram_we_n),
    .ram_data (base_ram_data)
);

sram_sp #(
    .AW(20),
    .Init_File("none")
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

function line_is_matmul_start;
    input unused;
    begin
        line_is_matmul_start =
            (uart_line_len == 12) &&
            (uart_line[0] == "M") &&
            (uart_line[1] == "A") &&
            (uart_line[2] == "T") &&
            (uart_line[3] == "M") &&
            (uart_line[4] == "U") &&
            (uart_line[5] == "L") &&
            (uart_line[6] == "_") &&
            (uart_line[7] == "S") &&
            (uart_line[8] == "T") &&
            (uart_line[9] == "A") &&
            (uart_line[10] == "R") &&
            (uart_line[11] == "T");
    end
endfunction

function uart_tail_is_matmul_start;
    input [7:0] current_data;
    begin
        /*
         * SIM_FIX: Detect MATMUL_START by sliding UART bytes as well as by
         * newline-delimited lines. Some UART/newlib combinations emit CR/LF or
         * extra control bytes that can make strict line parsing miss the marker.
         */
        uart_tail_is_matmul_start =
            (uart_shift[1][7:0] == "M") &&
            (uart_shift[2][7:0] == "A") &&
            (uart_shift[3][7:0] == "T") &&
            (uart_shift[4][7:0] == "M") &&
            (uart_shift[5][7:0] == "U") &&
            (uart_shift[6][7:0] == "L") &&
            (uart_shift[7][7:0] == "_") &&
            (uart_shift[8][7:0] == "S") &&
            (uart_shift[9][7:0] == "T") &&
            (uart_shift[10][7:0] == "A") &&
            (uart_shift[11][7:0] == "R") &&
            (current_data == "T");
    end
endfunction

function line_is_matmul_done;
    input unused;
    begin
        line_is_matmul_done =
            (uart_line_len == 11) &&
            (uart_line[0] == "M") &&
            (uart_line[1] == "A") &&
            (uart_line[2] == "T") &&
            (uart_line[3] == "M") &&
            (uart_line[4] == "U") &&
            (uart_line[5] == "L") &&
            (uart_line[6] == "_") &&
            (uart_line[7] == "D") &&
            (uart_line[8] == "O") &&
            (uart_line[9] == "N") &&
            (uart_line[10] == "E");
    end
endfunction

function line_has_crc_prefix;
    input unused;
    begin
        line_has_crc_prefix =
            (uart_line_len == 21) &&
            (uart_line[0] == "M") &&
            (uart_line[1] == "A") &&
            (uart_line[2] == "T") &&
            (uart_line[3] == "M") &&
            (uart_line[4] == "U") &&
            (uart_line[5] == "L") &&
            (uart_line[6] == "_") &&
            (uart_line[7] == "C") &&
            (uart_line[8] == "R") &&
            (uart_line[9] == "C") &&
            (uart_line[10] == "3") &&
            (uart_line[11] == "2") &&
            (uart_line[12] == "=");
    end
endfunction

function is_hex_char;
    input [7:0] ch;
    begin
        is_hex_char = ((ch >= "0") && (ch <= "9")) ||
                      ((ch >= "a") && (ch <= "f")) ||
                      ((ch >= "A") && (ch <= "F"));
    end
endfunction

function [3:0] hex_value;
    input [7:0] ch;
    begin
        if ((ch >= "0") && (ch <= "9")) begin
            hex_value = ch - "0";
        end else if ((ch >= "a") && (ch <= "f")) begin
            hex_value = ch - "a" + 4'd10;
        end else if ((ch >= "A") && (ch <= "F")) begin
            hex_value = ch - "A" + 4'd10;
        end else begin
            hex_value = 4'h0;
        end
    end
endfunction

task process_uart_line;
    integer hex_index;
    reg [31:0] parsed_crc;
    reg valid_crc;
    begin
        if (line_is_matmul_start(1'b0)) begin
            if (!start_seen) begin
                start_seen = 1'b1;
                $display("[MATMUL_TB] UART: MATMUL_START captured at cycles=%0d", timeout_count);
            end
        end else if (line_has_crc_prefix(1'b0)) begin
            parsed_crc = 32'b0;
            valid_crc = 1'b1;
            for (hex_index = 0; hex_index < 8; hex_index = hex_index + 1) begin
                if (!is_hex_char(uart_line[13 + hex_index])) begin
                    valid_crc = 1'b0;
                end
                parsed_crc = (parsed_crc << 4) | hex_value(uart_line[13 + hex_index]);
            end

            if (!start_seen) begin
                $display("[MATMUL_TB] UART ERROR: MATMUL_CRC32 appeared before MATMUL_START");
            end
            if (crc_seen) begin
                $display("[MATMUL_TB] UART ERROR: duplicate MATMUL_CRC32 line");
            end
            if (!valid_crc) begin
                $display("[MATMUL_TB] UART ERROR: invalid MATMUL_CRC32 hex digits");
            end

            crc_seen = 1'b1;
            reported_crc32 = parsed_crc;
            crc_match = valid_crc && (parsed_crc == expected_crc32);
            if (crc_match) begin
                $display("[MATMUL_TB] UART CRC OK: reported=%08x expected=%08x",
                         parsed_crc, expected_crc32);
            end else begin
                $display("[MATMUL_TB] UART CRC FAIL: reported=%08x expected=%08x",
                         parsed_crc, expected_crc32);
            end
        end else if (line_is_matmul_done(1'b0)) begin
            if (!start_seen) begin
                $display("[MATMUL_TB] UART ERROR: MATMUL_DONE appeared before MATMUL_START");
            end
            if (!crc_seen) begin
                $display("[MATMUL_TB] UART ERROR: MATMUL_DONE appeared before MATMUL_CRC32");
            end
            done_seen = 1'b1;
            $display("[MATMUL_TB] UART: MATMUL_DONE captured; checking result and finishing simulation");
            check_result;
        end
    end
endtask

always @(posedge clk) begin
    if (uart_display) begin
        uart_count <= uart_count + 1;
        $write("%c", uart_data);
        for (i = 0; i < DONE_LEN-1; i = i + 1) begin
            uart_shift[i] <= uart_shift[i+1];
        end
        uart_shift[DONE_LEN-1] <= {24'b0, uart_data};

        if (!start_seen && uart_tail_is_matmul_start(uart_data)) begin
            start_seen <= 1'b1;
            $display("[MATMUL_TB] UART: MATMUL_START captured by byte stream at cycles=%0d", timeout_count);
        end

        if (uart_data == 8'h0a) begin
            process_uart_line;
            uart_line_len <= 0;
        end else if (uart_data != 8'h0d) begin
            if (uart_line_len < UART_LINE_MAX) begin
                uart_line[uart_line_len] <= uart_data;
                uart_line_len <= uart_line_len + 1;
            end else begin
                $display("[MATMUL_TB] UART ERROR: line longer than %0d characters", UART_LINE_MAX);
                uart_line_len <= 0;
            end
        end
    end
end

task update_phase_text;
    begin
        if (u_soc_top.debug_wb_pc == PC_CALL_MAIN) begin
            if (same_pc_cycles >= progress_cycles) begin
                phase_text = "STUCK_AT_CALL_MAIN";
            end else begin
                phase_text = "BOOT_CALL_MAIN";
            end
        end else if (u_soc_top.debug_wb_pc < PC_MAIN_ENTRY) begin
            phase_text = "BOOT";
        end else if (u_soc_top.debug_wb_pc < PC_MATMUL_INIT) begin
            phase_text = "MAIN_PROLOGUE";
        end else if (u_soc_top.debug_wb_pc < PC_START_PRINTF) begin
            phase_text = "MATMUL_REG_INIT";
        end else if (u_soc_top.debug_wb_pc < PC_MATMUL_LOAD_LOOP) begin
            phase_text = "PRINT_START";
        end else if (u_soc_top.debug_wb_pc < PC_MATMUL_WAIT) begin
            phase_text = "LOAD_A_B_START_HW";
        end else if (u_soc_top.debug_wb_pc < PC_MATMUL_STORE) begin
            phase_text = "POLL_MATMUL_DONE";
        end else if (u_soc_top.debug_wb_pc < PC_CRC32_RESULTS) begin
            phase_text = "STORE_RESULTS";
        end else if (u_soc_top.debug_wb_pc < PC_PRINT_CRC32) begin
            phase_text = "CRC32_RESULTS";
        end else if (u_soc_top.debug_wb_pc < PC_PRINT_DONE) begin
            phase_text = "PRINT_CRC32";
        end else if (u_soc_top.debug_wb_pc < PC_MAIN_RETURN) begin
            phase_text = "PRINT_DONE";
        end else begin
            phase_text = "RETURN_OR_LIB";
        end
    end
endtask

task print_progress;
    begin
        update_phase_text;
        $display("[MATMUL_TB] progress cycles=%0d phase=%0s pc=%08x inst=%08x same_pc_cycles=%0d uart_bytes=%0d start=%0d crc=%0d matmul_busy/done/err=%0d/%0d/%0d",
                 timeout_count, phase_text, u_soc_top.debug_wb_pc,
                 u_soc_top.debug_wb_inst, same_pc_cycles, uart_count,
                 start_seen, crc_seen,
                 u_soc_top.u_matmul_axi_slave.busy,
                 u_soc_top.u_matmul_axi_slave.done,
                 u_soc_top.u_matmul_axi_slave.error);

        if (verbose_progress) begin
            $display("[MATMUL_TB] bus cpu_ar=%0d/%0d addr=%08x cpu_aw=%0d/%0d addr=%08x cpu_w=%0d/%0d cpu_b=%0d/%0d cpu_reads=%0d cpu_write_rsps=%0d ram_r_rsps=%0d",
                     u_soc_top.cpu_arvalid, u_soc_top.cpu_arready, u_soc_top.cpu_araddr,
                     u_soc_top.cpu_awvalid, u_soc_top.cpu_awready, u_soc_top.cpu_awaddr,
                     u_soc_top.cpu_wvalid, u_soc_top.cpu_wready,
                     u_soc_top.cpu_bvalid, u_soc_top.cpu_bready,
                     cpu_read_req_count, cpu_write_rsp_count, ram_read_rsp_count);
            $display("[MATMUL_TB] ram_axi ar=%0d/%0d addr=%08x len=%0d size=%0d r=%0d/%0d data=%08x last=%0d aw=%0d/%0d addr=%08x w=%0d/%0d b=%0d/%0d",
                     u_soc_top.ram_arvalid, u_soc_top.ram_arready, u_soc_top.ram_araddr,
                     u_soc_top.ram_arlen, u_soc_top.ram_arsize,
                     u_soc_top.ram_rvalid, u_soc_top.ram_rready, u_soc_top.ram_rdata,
                     u_soc_top.ram_rlast,
                     u_soc_top.ram_awvalid, u_soc_top.ram_awready, u_soc_top.ram_awaddr,
                     u_soc_top.ram_wvalid, u_soc_top.ram_wready,
                     u_soc_top.ram_bvalid, u_soc_top.ram_bready);
            $display("[MATMUL_TB] sram_ext sel=%0d req=%0d we=%0d addr=%08x rdata=%08x ext ce/oe/we=%0d/%0d/%0d addr=%05x data=%08x base ce/oe/we=%0d/%0d/%0d addr=%05x data=%08x",
                     u_soc_top.u_axi_ram.choose_sram,
                     u_soc_top.u_axi_ram.soc_sram_cs,
                     u_soc_top.u_axi_ram.soc_sram_we,
                     u_soc_top.u_axi_ram.soc_sram_addr,
                     u_soc_top.u_axi_ram.soc_sram_rdata,
                     ext_ram_ce_n, ext_ram_oe_n, ext_ram_we_n, ext_ram_addr, ext_ram_data,
                     base_ram_ce_n, base_ram_oe_n, base_ram_we_n, base_ram_addr, base_ram_data);
            $display("[MATMUL_TB] cpu_bridge ws_valid=%0d inst_req=%0d/%0d inst_addr=%08x inst_ret=%0d data_wr=%0d/%0d data_wr_addr=%08x write_state=%0d write_wait=%0d read_state=%0d b=%0d/%0d",
                     u_soc_top.u_cpu.ws_valid,
                     u_soc_top.u_cpu.inst_rd_req,
                     u_soc_top.u_cpu.inst_rd_rdy,
                     u_soc_top.u_cpu.inst_rd_addr,
                     u_soc_top.u_cpu.inst_ret_valid,
                     u_soc_top.u_cpu.data_wr_req,
                     u_soc_top.u_cpu.data_wr_rdy,
                     u_soc_top.u_cpu.data_wr_addr,
                     u_soc_top.u_cpu.axi_bridge.write_requst_state,
                     u_soc_top.u_cpu.axi_bridge.write_wait_enable,
                     u_soc_top.u_cpu.axi_bridge.read_requst_state,
                     u_soc_top.u_cpu.bvalid,
                     u_soc_top.u_cpu.bready);
            $display("[MATMUL_TB] uart_axi aw=%0d/%0d addr=%08x w=%0d/%0d strb=%x data=%08x b=%0d/%0d sel_wr=%0d apb_psel=%0d penable=%0d pwrite=%0d paddr=%02x",
                     u_soc_top.u_axi_uart_controller.axi_s_awvalid,
                     u_soc_top.u_axi_uart_controller.axi_s_awready,
                     u_soc_top.u_axi_uart_controller.axi_s_awaddr,
                     u_soc_top.u_axi_uart_controller.axi_s_wvalid,
                     u_soc_top.u_axi_uart_controller.axi_s_wready,
                     u_soc_top.u_axi_uart_controller.axi_s_wstrb,
                     u_soc_top.u_axi_uart_controller.axi_s_wdata,
                     u_soc_top.u_axi_uart_controller.axi_s_bvalid,
                     u_soc_top.u_axi_uart_controller.axi_s_bready,
                     u_soc_top.u_axi_uart_controller.AA_axi2apb_bridge_cpu.axi_s_sel_wr,
                     u_soc_top.u_axi_uart_controller.uart0.PSEL,
                     u_soc_top.u_axi_uart_controller.uart0.PENABLE,
                     u_soc_top.u_axi_uart_controller.uart0.PWRITE,
                     u_soc_top.u_axi_uart_controller.uart0.PADDR);
            $display("[MATMUL_TB] matmul access_seen=%0d write_rsps=%0d read_rsps=%0d axi7_aw=%0d/%0d addr=%08x axi7_w=%0d/%0d axi7_b=%0d/%0d axi7_ar=%0d/%0d addr=%08x axi7_r=%0d/%0d",
                     matmul_access_seen,
                     matmul_write_rsp_count,
                     matmul_read_rsp_count,
                     u_soc_top.axiOut_7_awvalid,
                     u_soc_top.axiOut_7_awready,
                     u_soc_top.axiOut_7_awaddr,
                     u_soc_top.axiOut_7_wvalid,
                     u_soc_top.axiOut_7_wready,
                     u_soc_top.axiOut_7_bvalid,
                     u_soc_top.axiOut_7_bready,
                     u_soc_top.axiOut_7_arvalid,
                     u_soc_top.axiOut_7_arready,
                     u_soc_top.axiOut_7_araddr,
                     u_soc_top.axiOut_7_rvalid,
                     u_soc_top.axiOut_7_rready);
        end
    end
endtask

task check_result;
    integer input_err_count;
    integer result_err_count;
    begin
        $display("");
        $display("[MATMUL_TB] MATMUL_DONE captured after %0d clk cycles", timeout_count);

        input_err_count = 0;
        result_err_count = 0;

        for (i = 0; i < source_words; i = i + 1) begin
            if (ext_sram_sp.BRAM[i] !== expected_mem[i]) begin
                if (input_err_count < 8) begin
                    $display("[MATMUL_TB] source mismatch word[%0d]: got=%08x expected=%08x",
                             i, ext_sram_sp.BRAM[i], expected_mem[i]);
                end
                input_err_count = input_err_count + 1;
            end
        end

        for (i = result_base_word; i < result_end_word; i = i + 1) begin
            if (ext_sram_sp.BRAM[i] !== expected_mem[i]) begin
                if (result_err_count < 16) begin
                    $display("[MATMUL_TB] result mismatch word[%0d]: got=%08x expected=%08x",
                             i, ext_sram_sp.BRAM[i], expected_mem[i]);
                end
                result_err_count = result_err_count + 1;
            end
        end

        err_count = input_err_count + result_err_count;

        if (!start_seen) begin
            $display("[MATMUL_TB] FAIL: missing MATMUL_START");
        end
        if (!crc_seen) begin
            $display("[MATMUL_TB] FAIL: missing MATMUL_CRC32=XXXXXXXX");
        end
        if (crc_seen && !crc_match) begin
            $display("[MATMUL_TB] FAIL: UART CRC32 mismatch reported=%08x expected=%08x",
                     reported_crc32, expected_crc32);
        end

        if ((err_count == 0) && start_seen && crc_seen && crc_match) begin
            $display("[MATMUL_TB] PASS: source preserved, result region matches, UART CRC32 matches");
        end else begin
            $display("[MATMUL_TB] FAIL: source mismatches=%0d result mismatches=%0d",
                     input_err_count, result_err_count);
        end
        $finish;
    end
endtask

endmodule
