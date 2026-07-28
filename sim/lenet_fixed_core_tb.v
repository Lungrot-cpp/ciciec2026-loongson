`timescale 1ns / 1ps

module tb_lenet_fixed_core;

reg clk;
reg resetn;
reg start;
wire busy;
wire done;
wire [3:0] predicted_digit;
wire [3:0] stage;
reg cfg_we;
reg [3:0] cfg_bank;
reg [12:0] cfg_addr;
reg [31:0] cfg_wdata;
reg [3:0] dbg_bank;
reg [12:0] dbg_addr;
wire [31:0] dbg_rdata;

localparam [3:0] BANK_IMAGE  = 4'd0;
localparam [3:0] BANK_C1_W   = 4'd1;
localparam [3:0] BANK_C1_B   = 4'd2;
localparam [3:0] BANK_C2_W   = 4'd3;
localparam [3:0] BANK_C2_B   = 4'd4;
localparam [3:0] BANK_FC_W   = 4'd5;
localparam [3:0] BANK_FC_B   = 4'd6;
localparam [3:0] BANK_FC_OUT = 4'd11;

reg signed [7:0]  image_mem [0:783];
reg signed [7:0]  conv1_w   [0:53];
reg signed [31:0] conv1_b   [0:5];
reg signed [7:0]  conv2_w   [0:863];
reg signed [31:0] conv2_b   [0:15];
reg signed [7:0]  fc_w      [0:5759];
reg signed [31:0] fc_b      [0:9];
reg [31:0] target_mem [0:0];

reg signed [31:0] conv1_out [0:4703];
reg signed [31:0] pool1_out [0:1175];
reg signed [31:0] conv2_out [0:2303];
reg signed [31:0] pool2_out [0:575];
reg signed [31:0] fc_out    [0:9];

integer i;
integer oc;
integer oh;
integer ow;
integer ic;
integer ky;
integer kx;
integer ih;
integer iw;
integer idx;
integer best_idx;
integer mismatch_count;
integer cycle_count;
integer score_index;
integer use_real_lenet;
integer dump_image;
integer expected_target;
reg [8*512-1:0] lenet_mem_dir;
reg [8*512-1:0] mem_path;
reg signed [31:0] acc32;
reg signed [63:0] acc64;
reg signed [31:0] best_value;
reg signed [31:0] sum_value;

lenet_fixed_core dut (
    .clk(clk),
    .resetn(resetn),
    .start(start),
    .busy(busy),
    .done(done),
    .predicted_digit(predicted_digit),
    .stage(stage),
    .cfg_we(cfg_we),
    .cfg_bank(cfg_bank),
    .cfg_addr(cfg_addr),
    .cfg_wdata(cfg_wdata),
    .dbg_bank(dbg_bank),
    .dbg_addr(dbg_addr),
    .dbg_rdata(dbg_rdata)
);

initial begin
    clk = 1'b0;
    forever #5 clk = ~clk;
end

task cfg_write;
    input [3:0] bank;
    input [12:0] addr;
    input [31:0] data;
    begin
        @(posedge clk);
        cfg_bank <= bank;
        cfg_addr <= addr;
        cfg_wdata <= data;
        cfg_we <= 1'b1;
        @(posedge clk);
        cfg_we <= 1'b0;
        cfg_bank <= 4'b0;
        cfg_addr <= 13'b0;
        cfg_wdata <= 32'b0;
    end
endtask

function signed [31:0] relu32;
    input signed [31:0] value;
    begin
        relu32 = value[31] ? 32'sd0 : value;
    end
endfunction

function signed [31:0] pool_relu_avg4;
    input signed [31:0] value;
    begin
        pool_relu_avg4 = value[31] ? 32'sd0 : (value >>> 2);
    end
endfunction

task build_vectors;
    begin
        for (i = 0; i < 784; i = i + 1) begin
            image_mem[i] = $signed(((i * 7 + 3) % 31) - 15);
        end
        for (i = 0; i < 54; i = i + 1) begin
            conv1_w[i] = $signed((i % 5) - 2);
        end
        for (i = 0; i < 6; i = i + 1) begin
            conv1_b[i] = (i * 3) - 4;
        end
        for (i = 0; i < 864; i = i + 1) begin
            conv2_w[i] = $signed((i % 7) - 3);
        end
        for (i = 0; i < 16; i = i + 1) begin
            conv2_b[i] = (i * 5) - 20;
        end
        for (i = 0; i < 5760; i = i + 1) begin
            fc_w[i] = $signed((i % 9) - 4);
        end
        for (i = 0; i < 10; i = i + 1) begin
            fc_b[i] = (i * 11) - 30;
        end
        expected_target = -1;
    end
endtask

task load_real_vectors;
    begin
        if (!$value$plusargs("LENET_MEM_DIR=%s", lenet_mem_dir)) begin
            lenet_mem_dir = "sdk/software/examples/lenet/obj/lenet_fixed_mem";
        end

        $display("[LENET_TB] loading real LeNet vectors from %0s", lenet_mem_dir);
        $sformat(mem_path, "%0s/image.mem", lenet_mem_dir);
        $readmemh(mem_path, image_mem);
        $sformat(mem_path, "%0s/conv1_w.mem", lenet_mem_dir);
        $readmemh(mem_path, conv1_w);
        $sformat(mem_path, "%0s/conv1_b.mem", lenet_mem_dir);
        $readmemh(mem_path, conv1_b);
        $sformat(mem_path, "%0s/conv2_w.mem", lenet_mem_dir);
        $readmemh(mem_path, conv2_w);
        $sformat(mem_path, "%0s/conv2_b.mem", lenet_mem_dir);
        $readmemh(mem_path, conv2_b);
        $sformat(mem_path, "%0s/fc_w.mem", lenet_mem_dir);
        $readmemh(mem_path, fc_w);
        $sformat(mem_path, "%0s/fc_b.mem", lenet_mem_dir);
        $readmemh(mem_path, fc_b);
        $sformat(mem_path, "%0s/target.mem", lenet_mem_dir);
        $readmemh(mem_path, target_mem);
        expected_target = target_mem[0];
        $display("[LENET_TB] real image target=%0d", expected_target);
    end
endtask

task print_input_image;
    begin
        $display("[LENET_TB] INPUT_IMAGE_BEGIN 28x28 threshold(value>0)");
        for (oh = 0; oh < 28; oh = oh + 1) begin
            $write("[LENET_TB] IMG ");
            for (ow = 0; ow < 28; ow = ow + 1) begin
                if (image_mem[oh * 28 + ow] > 0) begin
                    $write("#");
                end else begin
                    $write(".");
                end
            end
            $write("\n");
        end
        $display("[LENET_TB] INPUT_IMAGE_END");
    end
endtask

task load_vectors_to_dut;
    begin
        for (i = 0; i < 784; i = i + 1) begin
            cfg_write(BANK_IMAGE, i[12:0], {{24{image_mem[i][7]}}, image_mem[i]});
        end
        for (i = 0; i < 54; i = i + 1) begin
            cfg_write(BANK_C1_W, i[12:0], {{24{conv1_w[i][7]}}, conv1_w[i]});
        end
        for (i = 0; i < 6; i = i + 1) begin
            cfg_write(BANK_C1_B, i[12:0], conv1_b[i]);
        end
        for (i = 0; i < 864; i = i + 1) begin
            cfg_write(BANK_C2_W, i[12:0], {{24{conv2_w[i][7]}}, conv2_w[i]});
        end
        for (i = 0; i < 16; i = i + 1) begin
            cfg_write(BANK_C2_B, i[12:0], conv2_b[i]);
        end
        for (i = 0; i < 5760; i = i + 1) begin
            cfg_write(BANK_FC_W, i[12:0], {{24{fc_w[i][7]}}, fc_w[i]});
        end
        for (i = 0; i < 10; i = i + 1) begin
            cfg_write(BANK_FC_B, i[12:0], fc_b[i]);
        end
    end
endtask

task build_golden;
    begin
        for (oc = 0; oc < 6; oc = oc + 1) begin
            for (oh = 0; oh < 28; oh = oh + 1) begin
                for (ow = 0; ow < 28; ow = ow + 1) begin
                    acc32 = conv1_b[oc];
                    for (ky = 0; ky < 3; ky = ky + 1) begin
                        for (kx = 0; kx < 3; kx = kx + 1) begin
                            ih = oh + ky - 1;
                            iw = ow + kx - 1;
                            if ((ih >= 0) && (ih < 28) && (iw >= 0) && (iw < 28)) begin
                                acc32 = acc32 + image_mem[ih * 28 + iw] * conv1_w[oc * 9 + ky * 3 + kx];
                            end
                        end
                    end
                    conv1_out[oc * 784 + oh * 28 + ow] = relu32(acc32);
                end
            end
        end

        for (oc = 0; oc < 6; oc = oc + 1) begin
            for (oh = 0; oh < 14; oh = oh + 1) begin
                for (ow = 0; ow < 14; ow = ow + 1) begin
                    sum_value = 32'sd0;
                    for (ky = 0; ky < 2; ky = ky + 1) begin
                        for (kx = 0; kx < 2; kx = kx + 1) begin
                            idx = oc * 784 + (oh * 2 + ky) * 28 + (ow * 2 + kx);
                            sum_value = sum_value + conv1_out[idx];
                        end
                    end
                    pool1_out[oc * 196 + oh * 14 + ow] = pool_relu_avg4(sum_value);
                end
            end
        end

        for (oc = 0; oc < 16; oc = oc + 1) begin
            for (oh = 0; oh < 12; oh = oh + 1) begin
                for (ow = 0; ow < 12; ow = ow + 1) begin
                    acc32 = conv2_b[oc];
                    for (ic = 0; ic < 6; ic = ic + 1) begin
                        for (ky = 0; ky < 3; ky = ky + 1) begin
                            for (kx = 0; kx < 3; kx = kx + 1) begin
                                acc32 = acc32 + pool1_out[ic * 196 + (oh + ky) * 14 + (ow + kx)] *
                                                conv2_w[(oc * 6 + ic) * 9 + ky * 3 + kx];
                            end
                        end
                    end
                    conv2_out[oc * 144 + oh * 12 + ow] = relu32(acc32);
                end
            end
        end

        for (oc = 0; oc < 16; oc = oc + 1) begin
            for (oh = 0; oh < 6; oh = oh + 1) begin
                for (ow = 0; ow < 6; ow = ow + 1) begin
                    sum_value = 32'sd0;
                    for (ky = 0; ky < 2; ky = ky + 1) begin
                        for (kx = 0; kx < 2; kx = kx + 1) begin
                            idx = oc * 144 + (oh * 2 + ky) * 12 + (ow * 2 + kx);
                            sum_value = sum_value + conv2_out[idx];
                        end
                    end
                    pool2_out[oc * 36 + oh * 6 + ow] = pool_relu_avg4(sum_value);
                end
            end
        end

        for (oc = 0; oc < 10; oc = oc + 1) begin
            acc64 = fc_b[oc];
            for (i = 0; i < 576; i = i + 1) begin
                acc64 = acc64 + pool2_out[i] * fc_w[oc * 576 + i];
            end
            fc_out[oc] = acc64[31:0];
        end

        best_idx = 0;
        best_value = fc_out[0];
        for (i = 1; i < 10; i = i + 1) begin
            if (fc_out[i] > best_value) begin
                best_value = fc_out[i];
                best_idx = i;
            end
        end
    end
endtask

task check_outputs;
    begin
        mismatch_count = 0;
        for (i = 0; i < 10; i = i + 1) begin
            dbg_bank = BANK_FC_OUT;
            dbg_addr = i[12:0];
            #1;
            if ($signed(dbg_rdata) !== fc_out[i]) begin
                $display("[LENET_TB] FC mismatch idx=%0d got=%0d expected=%0d",
                         i, $signed(dbg_rdata), fc_out[i]);
                mismatch_count = mismatch_count + 1;
            end
        end

        if (predicted_digit !== best_idx[3:0]) begin
            $display("[LENET_TB] prediction mismatch got=%0d expected=%0d",
                     predicted_digit, best_idx);
            mismatch_count = mismatch_count + 1;
        end

        if ((use_real_lenet != 0) && (expected_target >= 0) && (best_idx != expected_target)) begin
            $display("[LENET_TB] target mismatch golden_pred=%0d target=%0d", best_idx, expected_target);
            mismatch_count = mismatch_count + 1;
        end

        if ((use_real_lenet != 0) && (expected_target >= 0) && (predicted_digit != expected_target)) begin
            $display("[LENET_TB] target mismatch dut_pred=%0d target=%0d", predicted_digit, expected_target);
            mismatch_count = mismatch_count + 1;
        end

        $write("[LENET_TB] DUT_FC_OUT:");
        for (i = 0; i < 10; i = i + 1) begin
            score_index = i;
            dbg_bank = BANK_FC_OUT;
            dbg_addr = score_index[12:0];
            #1;
            $write(" %0d:%0d", score_index, $signed(dbg_rdata));
        end
        $write("\n");
        $display("[LENET_TB] RESULT: predicted_digit=%0d target=%0d best_score=%0d cycles=%0d", predicted_digit, expected_target, best_value, cycle_count);

        if (mismatch_count == 0) begin
            if (use_real_lenet != 0) begin
                $display("[LENET_TB] PASS: real LeNet vectors matched golden FC outputs; predicted_digit=%0d target=%0d", predicted_digit, expected_target);
            end else begin
                $display("[LENET_TB] PASS: fixed LeNet core matched golden FC outputs; predicted_digit=%0d", predicted_digit);
            end
        end else begin
            $display("[LENET_TB] FAIL: mismatches=%0d", mismatch_count);
            $finish;
        end
    end
endtask

initial begin
    resetn = 1'b0;
    start = 1'b0;
    cfg_we = 1'b0;
    cfg_bank = 4'b0;
    cfg_addr = 13'b0;
    cfg_wdata = 32'b0;
    dbg_bank = 4'b0;
    dbg_addr = 13'b0;
    use_real_lenet = 0;
    dump_image = 0;
    expected_target = -1;

    if (!$value$plusargs("USE_REAL_LENET=%d", use_real_lenet)) begin
        use_real_lenet = 0;
    end
    if (!$value$plusargs("DUMP_IMAGE=%d", dump_image)) begin
        dump_image = 0;
    end

    if (use_real_lenet != 0) begin
        load_real_vectors;
    end else begin
        build_vectors;
    end
    build_golden;
    if (dump_image != 0) begin
        print_input_image;
    end

    repeat (10) @(posedge clk);
    resetn = 1'b1;
    repeat (4) @(posedge clk);

    if (use_real_lenet != 0) begin
        $display("[LENET_TB] loading real image and weights into DUT");
    end else begin
        $display("[LENET_TB] loading deterministic image and weights");
    end
    load_vectors_to_dut;

    $display("[LENET_TB] starting fixed LeNet core");
    @(posedge clk);
    start <= 1'b1;
    @(posedge clk);
    start <= 1'b0;

    cycle_count = 0;
    while (!done && cycle_count < 20000) begin
        @(posedge clk);
        cycle_count = cycle_count + 1;
    end

    if (!done) begin
        $display("[LENET_TB] FAIL: timeout stage=%0d busy=%0d", stage, busy);
        $finish;
    end

    $display("[LENET_TB] done after %0d cycles", cycle_count);
    check_outputs;
    $finish;
end

endmodule



