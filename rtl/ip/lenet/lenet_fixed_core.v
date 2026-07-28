`timescale 1ns / 1ps

module lenet_fixed_core (
    input               clk,
    input               resetn,

    input               start,
    output reg          busy,
    output reg          done,
    output reg [3:0]    predicted_digit,
    output reg [3:0]    stage,

    input               cfg_we,
    input  [3:0]        cfg_bank,
    input  [12:0]       cfg_addr,
    input  [31:0]       cfg_wdata,

    input  [3:0]        dbg_bank,
    input  [12:0]       dbg_addr,
    output reg [31:0]   dbg_rdata
);

localparam [3:0] BANK_IMAGE   = 4'd0;
localparam [3:0] BANK_C1_W    = 4'd1;
localparam [3:0] BANK_C1_B    = 4'd2;
localparam [3:0] BANK_C2_W    = 4'd3;
localparam [3:0] BANK_C2_B    = 4'd4;
localparam [3:0] BANK_FC_W    = 4'd5;
localparam [3:0] BANK_FC_B    = 4'd6;
localparam [3:0] BANK_C1_OUT  = 4'd7;
localparam [3:0] BANK_P1_OUT  = 4'd8;
localparam [3:0] BANK_C2_OUT  = 4'd9;
localparam [3:0] BANK_P2_OUT  = 4'd10;
localparam [3:0] BANK_FC_OUT  = 4'd11;

localparam [3:0] ST_IDLE  = 4'd0;
localparam [3:0] ST_CONV1 = 4'd1;
localparam [3:0] ST_POOL1 = 4'd2;
localparam [3:0] ST_CONV2 = 4'd3;
localparam [3:0] ST_POOL2 = 4'd4;
localparam [3:0] ST_FC    = 4'd5;
localparam [3:0] ST_ARGMX = 4'd6;
localparam [3:0] ST_DONE  = 4'd7;

reg signed [7:0]  image_mem [0:783];
reg signed [7:0]  conv1_w   [0:53];
reg signed [31:0] conv1_b   [0:5];
reg signed [7:0]  conv2_w   [0:863];
reg signed [31:0] conv2_b   [0:15];
reg signed [7:0]  fc_w      [0:5759];
reg signed [31:0] fc_b      [0:9];

reg signed [31:0] conv1_out [0:4703];
reg signed [31:0] pool1_out [0:1175];
reg signed [31:0] conv2_out [0:2303];
reg signed [31:0] pool2_out [0:575];
reg signed [31:0] fc_out    [0:9];

reg [12:0] work_idx;
reg [3:0]  argmax_idx;
reg signed [31:0] argmax_val;

integer clear_i;

function signed [31:0] relu32;
    input signed [31:0] value;
    begin
        relu32 = value[31] ? 32'sd0 : value;
    end
endfunction

function signed [31:0] mul_s8_s8;
    input signed [7:0] lhs;
    input signed [7:0] rhs;
    reg [7:0] lhs_abs;
    reg [7:0] rhs_abs;
    reg [15:0] product_abs;
    integer bit_i;
    begin
        lhs_abs = lhs[7] ? (~lhs + 8'd1) : lhs;
        rhs_abs = rhs[7] ? (~rhs + 8'd1) : rhs;
        product_abs = 16'b0;
        for (bit_i = 0; bit_i < 8; bit_i = bit_i + 1) begin
            if (rhs_abs[bit_i]) begin
                product_abs = product_abs + ({8'b0, lhs_abs} << bit_i);
            end
        end
        mul_s8_s8 = (lhs[7] ^ rhs[7]) ? -$signed({16'b0, product_abs}) :
                                      $signed({16'b0, product_abs});
    end
endfunction

function signed [63:0] mul_s32_s8;
    input signed [31:0] lhs;
    input signed [7:0]  rhs;
    reg [31:0] lhs_abs;
    reg [7:0] rhs_abs;
    reg [39:0] product_abs;
    integer bit_i;
    begin
        lhs_abs = lhs[31] ? (~lhs + 32'd1) : lhs;
        rhs_abs = rhs[7] ? (~rhs + 8'd1) : rhs;
        product_abs = 40'b0;
        for (bit_i = 0; bit_i < 8; bit_i = bit_i + 1) begin
            if (rhs_abs[bit_i]) begin
                product_abs = product_abs + ({8'b0, lhs_abs} << bit_i);
            end
        end
        mul_s32_s8 = (lhs[31] ^ rhs[7]) ? -$signed({24'b0, product_abs}) :
                                       $signed({24'b0, product_abs});
    end
endfunction

function signed [31:0] conv1_value;
    input [12:0] idx;
    integer oc;
    integer oh;
    integer ow;
    integer ky;
    integer kx;
    integer ih;
    integer iw;
    reg signed [31:0] acc;
    begin
        oc = idx / 13'd784;
        oh = (idx % 13'd784) / 13'd28;
        ow = idx % 13'd28;
        acc = conv1_b[oc];
        for (ky = 0; ky < 3; ky = ky + 1) begin
            for (kx = 0; kx < 3; kx = kx + 1) begin
                ih = oh + ky - 1;
                iw = ow + kx - 1;
                if ((ih >= 0) && (ih < 28) && (iw >= 0) && (iw < 28)) begin
                    acc = acc + mul_s8_s8(image_mem[ih * 28 + iw],
                                          conv1_w[oc * 9 + ky * 3 + kx]);
                end
            end
        end
        conv1_value = relu32(acc);
    end
endfunction

function signed [31:0] pool1_value;
    input [12:0] idx;
    integer oc;
    integer oh;
    integer ow;
    integer ky;
    integer kx;
    integer src_index;
    reg signed [31:0] sum_value;
    begin
        oc = idx / 13'd196;
        oh = (idx % 13'd196) / 13'd14;
        ow = idx % 13'd14;
        sum_value = 32'sd0;
        for (ky = 0; ky < 2; ky = ky + 1) begin
            for (kx = 0; kx < 2; kx = kx + 1) begin
                src_index = oc * 784 + (oh * 2 + ky) * 28 + (ow * 2 + kx);
                sum_value = sum_value + conv1_out[src_index];
            end
        end
        pool1_value = sum_value[31] ? 32'sd0 : (sum_value >>> 2);
    end
endfunction

function signed [31:0] conv2_value;
    input [12:0] idx;
    integer oc;
    integer oh;
    integer ow;
    integer ic;
    integer ky;
    integer kx;
    reg signed [31:0] acc;
    reg signed [63:0] product;
    begin
        oc = idx / 13'd144;
        oh = (idx % 13'd144) / 13'd12;
        ow = idx % 13'd12;
        acc = conv2_b[oc];
        for (ic = 0; ic < 6; ic = ic + 1) begin
            for (ky = 0; ky < 3; ky = ky + 1) begin
                for (kx = 0; kx < 3; kx = kx + 1) begin
                    product = mul_s32_s8(pool1_out[ic * 196 + (oh + ky) * 14 + (ow + kx)],
                                         conv2_w[(oc * 6 + ic) * 9 + ky * 3 + kx]);
                    acc = acc + product[31:0];
                end
            end
        end
        conv2_value = relu32(acc);
    end
endfunction

function signed [31:0] pool2_value;
    input [12:0] idx;
    integer oc;
    integer oh;
    integer ow;
    integer ky;
    integer kx;
    integer src_index;
    reg signed [31:0] sum_value;
    begin
        oc = idx / 13'd36;
        oh = (idx % 13'd36) / 13'd6;
        ow = idx % 13'd6;
        sum_value = 32'sd0;
        for (ky = 0; ky < 2; ky = ky + 1) begin
            for (kx = 0; kx < 2; kx = kx + 1) begin
                src_index = oc * 144 + (oh * 2 + ky) * 12 + (ow * 2 + kx);
                sum_value = sum_value + conv2_out[src_index];
            end
        end
        pool2_value = sum_value[31] ? 32'sd0 : (sum_value >>> 2);
    end
endfunction

function signed [31:0] fc_value;
    input [12:0] idx;
    integer j;
    reg signed [63:0] acc;
    begin
        acc = {{32{fc_b[idx][31]}}, fc_b[idx]};
        for (j = 0; j < 576; j = j + 1) begin
            acc = acc + mul_s32_s8(pool2_out[j], fc_w[idx * 576 + j]);
        end
        fc_value = acc[31:0];
    end
endfunction

always @(*) begin
    dbg_rdata = 32'b0;
    case (dbg_bank)
        BANK_IMAGE:  if (dbg_addr < 13'd784)  dbg_rdata = {{24{image_mem[dbg_addr][7]}}, image_mem[dbg_addr]};
        BANK_C1_OUT: if (dbg_addr < 13'd4704) dbg_rdata = conv1_out[dbg_addr];
        BANK_P1_OUT: if (dbg_addr < 13'd1176) dbg_rdata = pool1_out[dbg_addr];
        BANK_C2_OUT: if (dbg_addr < 13'd2304) dbg_rdata = conv2_out[dbg_addr];
        BANK_P2_OUT: if (dbg_addr < 13'd576)  dbg_rdata = pool2_out[dbg_addr];
        BANK_FC_OUT: if (dbg_addr < 13'd10)   dbg_rdata = fc_out[dbg_addr];
        default: dbg_rdata = 32'b0;
    endcase
end

always @(posedge clk or negedge resetn) begin
    if (!resetn) begin
        busy <= 1'b0;
        done <= 1'b0;
        predicted_digit <= 4'b0;
        stage <= ST_IDLE;
        work_idx <= 13'b0;
        argmax_idx <= 4'b0;
        argmax_val <= 32'sh80000000;
        for (clear_i = 0; clear_i < 4704; clear_i = clear_i + 1) begin
            conv1_out[clear_i] <= 32'sd0;
        end
        for (clear_i = 0; clear_i < 1176; clear_i = clear_i + 1) begin
            pool1_out[clear_i] <= 32'sd0;
        end
        for (clear_i = 0; clear_i < 2304; clear_i = clear_i + 1) begin
            conv2_out[clear_i] <= 32'sd0;
        end
        for (clear_i = 0; clear_i < 576; clear_i = clear_i + 1) begin
            pool2_out[clear_i] <= 32'sd0;
        end
        for (clear_i = 0; clear_i < 10; clear_i = clear_i + 1) begin
            fc_out[clear_i] <= 32'sd0;
        end
    end else begin
        if (cfg_we && !busy) begin
            case (cfg_bank)
                BANK_IMAGE: if (cfg_addr < 13'd784) image_mem[cfg_addr] <= cfg_wdata[7:0];
                BANK_C1_W:  if (cfg_addr < 13'd54)  conv1_w[cfg_addr]  <= cfg_wdata[7:0];
                BANK_C1_B:  if (cfg_addr < 13'd6)   conv1_b[cfg_addr]  <= cfg_wdata;
                BANK_C2_W:  if (cfg_addr < 13'd864) conv2_w[cfg_addr]  <= cfg_wdata[7:0];
                BANK_C2_B:  if (cfg_addr < 13'd16)  conv2_b[cfg_addr]  <= cfg_wdata;
                BANK_FC_W:  if (cfg_addr < 13'd5760) fc_w[cfg_addr]    <= cfg_wdata[7:0];
                BANK_FC_B:  if (cfg_addr < 13'd10)  fc_b[cfg_addr]     <= cfg_wdata;
                default: begin
                end
            endcase
        end

        case (stage)
            ST_IDLE: begin
                done <= 1'b0;
                if (start) begin
                    busy <= 1'b1;
                    work_idx <= 13'b0;
                    stage <= ST_CONV1;
                end
            end
            ST_CONV1: begin
                conv1_out[work_idx] <= conv1_value(work_idx);
                if (work_idx == 13'd4703) begin
                    work_idx <= 13'b0;
                    stage <= ST_POOL1;
                end else begin
                    work_idx <= work_idx + 13'd1;
                end
            end
            ST_POOL1: begin
                pool1_out[work_idx] <= pool1_value(work_idx);
                if (work_idx == 13'd1175) begin
                    work_idx <= 13'b0;
                    stage <= ST_CONV2;
                end else begin
                    work_idx <= work_idx + 13'd1;
                end
            end
            ST_CONV2: begin
                conv2_out[work_idx] <= conv2_value(work_idx);
                if (work_idx == 13'd2303) begin
                    work_idx <= 13'b0;
                    stage <= ST_POOL2;
                end else begin
                    work_idx <= work_idx + 13'd1;
                end
            end
            ST_POOL2: begin
                pool2_out[work_idx] <= pool2_value(work_idx);
                if (work_idx == 13'd575) begin
                    work_idx <= 13'b0;
                    stage <= ST_FC;
                end else begin
                    work_idx <= work_idx + 13'd1;
                end
            end
            ST_FC: begin
                fc_out[work_idx] <= fc_value(work_idx);
                if (work_idx == 13'd9) begin
                    work_idx <= 13'b0;
                    argmax_idx <= 4'b0;
                    argmax_val <= 32'sh80000000;
                    stage <= ST_ARGMX;
                end else begin
                    work_idx <= work_idx + 13'd1;
                end
            end
            ST_ARGMX: begin
                if (fc_out[work_idx] > argmax_val) begin
                    argmax_val <= fc_out[work_idx];
                    argmax_idx <= work_idx[3:0];
                end
                if (work_idx == 13'd9) begin
                    predicted_digit <= (fc_out[work_idx] > argmax_val) ? work_idx[3:0] : argmax_idx;
                    busy <= 1'b0;
                    done <= 1'b1;
                    stage <= ST_DONE;
                end else begin
                    work_idx <= work_idx + 13'd1;
                end
            end
            ST_DONE: begin
                if (!start) begin
                    stage <= ST_IDLE;
                end
            end
            default: begin
                stage <= ST_IDLE;
                busy <= 1'b0;
            end
        endcase
    end
end

endmodule

