module conv2d_int8_demo_wrapper (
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
    output [4:0]                s_bid,
    output [1:0]                s_bresp,
    output                      s_bvalid,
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
    output [4:0]                s_rid,
    output [1:0]                s_rresp,
    output [31:0]               s_rdata,
    output                      s_rlast,
    output                      s_rvalid,
    input                       s_rready,

    output [3:0]                m_awid,
    output [31:0]               m_awaddr,
    output [7:0]                m_awlen,
    output [2:0]                m_awsize,
    output [1:0]                m_awburst,
    output                      m_awlock,
    output [3:0]                m_awcache,
    output [2:0]                m_awprot,
    output                      m_awvalid,
    input                       m_awready,
    output [31:0]               m_wdata,
    output [3:0]                m_wstrb,
    output                      m_wlast,
    output                      m_wvalid,
    input                       m_wready,
    input  [3:0]                m_bid,
    input  [1:0]                m_bresp,
    input                       m_bvalid,
    output                      m_bready,
    output [3:0]                m_arid,
    output [31:0]               m_araddr,
    output [7:0]                m_arlen,
    output [2:0]                m_arsize,
    output [1:0]                m_arburst,
    output                      m_arlock,
    output [3:0]                m_arcache,
    output [2:0]                m_arprot,
    output                      m_arvalid,
    input                       m_arready,
    input  [3:0]                m_rid,
    input  [31:0]               m_rdata,
    input  [1:0]                m_rresp,
    input                       m_rlast,
    input                       m_rvalid,
    output                      m_rready,

    output                      dma_active
);

wire        start_pulse;
wire        clear_pulse;
wire [15:0] cfg_in_w;
wire [15:0] cfg_in_h;
wire [15:0] cfg_in_c;
wire [15:0] cfg_out_c;
wire [15:0] cfg_out_w;
wire [15:0] cfg_out_h;
wire [31:0] status_word;
wire [31:0] dma_status_word;
wire [7:0]  input_sample;
wire [7:0]  weight_sample;
wire [31:0] bias_sample;
wire [31:0] mac_result;
wire        mac_busy;
wire        mac_done;
wire        dma_busy;

(* keep_hierarchy = "yes" *) conv2d_int8_demo_axi_ctrl u_axi_ctrl (
    .aclk           (aclk),
    .aresetn        (aresetn),
    .s_awid         (s_awid),
    .s_awaddr       (s_awaddr),
    .s_awvalid      (s_awvalid),
    .s_awready      (s_awready),
    .s_wdata        (s_wdata),
    .s_wstrb        (s_wstrb),
    .s_wvalid       (s_wvalid),
    .s_wready       (s_wready),
    .s_bid          (s_bid),
    .s_bresp        (s_bresp),
    .s_bvalid       (s_bvalid),
    .s_bready       (s_bready),
    .s_arid         (s_arid),
    .s_araddr       (s_araddr),
    .s_arvalid      (s_arvalid),
    .s_arready      (s_arready),
    .s_rid          (s_rid),
    .s_rresp        (s_rresp),
    .s_rdata        (s_rdata),
    .s_rlast        (s_rlast),
    .s_rvalid       (s_rvalid),
    .s_rready       (s_rready),
    .start_pulse    (start_pulse),
    .clear_pulse    (clear_pulse),
    .cfg_in_w       (cfg_in_w),
    .cfg_in_h       (cfg_in_h),
    .cfg_in_c       (cfg_in_c),
    .cfg_out_c      (cfg_out_c),
    .cfg_out_w      (cfg_out_w),
    .cfg_out_h      (cfg_out_h),
    .status_word    (status_word),
    .dma_status_word(dma_status_word)
);

(* keep_hierarchy = "yes" *) conv2d_int8_demo_dma_ctrl u_dma_ctrl (
    .aclk       (aclk),
    .aresetn    (aresetn),
    .start      (start_pulse),
    .m_awid     (m_awid),
    .m_awaddr   (m_awaddr),
    .m_awlen    (m_awlen),
    .m_awsize   (m_awsize),
    .m_awburst  (m_awburst),
    .m_awlock   (m_awlock),
    .m_awcache  (m_awcache),
    .m_awprot   (m_awprot),
    .m_awvalid  (m_awvalid),
    .m_awready  (m_awready),
    .m_wdata    (m_wdata),
    .m_wstrb    (m_wstrb),
    .m_wlast    (m_wlast),
    .m_wvalid   (m_wvalid),
    .m_wready   (m_wready),
    .m_bid      (m_bid),
    .m_bresp    (m_bresp),
    .m_bvalid   (m_bvalid),
    .m_bready   (m_bready),
    .m_arid     (m_arid),
    .m_araddr   (m_araddr),
    .m_arlen    (m_arlen),
    .m_arsize   (m_arsize),
    .m_arburst  (m_arburst),
    .m_arlock   (m_arlock),
    .m_arcache  (m_arcache),
    .m_arprot   (m_arprot),
    .m_arvalid  (m_arvalid),
    .m_arready  (m_arready),
    .m_rid      (m_rid),
    .m_rdata    (m_rdata),
    .m_rresp    (m_rresp),
    .m_rlast    (m_rlast),
    .m_rvalid   (m_rvalid),
    .m_rready   (m_rready),
    .busy       (dma_busy)
);

(* keep_hierarchy = "yes" *) conv2d_int8_demo_buffer_stub #(.WIDTH(8),  .INIT_VALUE(32'h00000011)) u_input_buffer  (.clk(aclk), .sample(input_sample));
(* keep_hierarchy = "yes" *) conv2d_int8_demo_buffer_stub #(.WIDTH(8),  .INIT_VALUE(32'h00000003)) u_weight_buffer (.clk(aclk), .sample(weight_sample));
(* keep_hierarchy = "yes" *) conv2d_int8_demo_buffer_stub #(.WIDTH(32), .INIT_VALUE(32'h00000001)) u_bias_buffer   (.clk(aclk), .sample(bias_sample));

(* keep_hierarchy = "yes" *) conv2d_int8_demo_mac_fsm u_int8_mac_fsm (
    .aclk        (aclk),
    .aresetn     (aresetn),
    .start       (start_pulse),
    .clear       (clear_pulse),
    .input_sample(input_sample),
    .weight_sample(weight_sample),
    .bias_sample (bias_sample),
    .cfg_in_w    (cfg_in_w),
    .cfg_in_h    (cfg_in_h),
    .cfg_in_c    (cfg_in_c),
    .cfg_out_c   (cfg_out_c),
    .busy        (mac_busy),
    .done        (mac_done),
    .result      (mac_result)
);

(* keep_hierarchy = "yes" *) conv2d_int8_demo_output_buffer u_output_buffer (
    .clk    (aclk),
    .we     (mac_done),
    .din    (mac_result),
    .sample (status_word)
);

assign dma_status_word = {30'b0, mac_done, dma_busy};
assign dma_active = dma_busy | mac_busy;

endmodule

module conv2d_int8_demo_axi_ctrl (
    input             aclk,
    input             aresetn,
    input  [4:0]      s_awid,
    input  [31:0]     s_awaddr,
    input             s_awvalid,
    output            s_awready,
    input  [31:0]     s_wdata,
    input  [3:0]      s_wstrb,
    input             s_wvalid,
    output            s_wready,
    output reg [4:0]  s_bid,
    output [1:0]      s_bresp,
    output reg        s_bvalid,
    input             s_bready,
    input  [4:0]      s_arid,
    input  [31:0]     s_araddr,
    input             s_arvalid,
    output            s_arready,
    output reg [4:0]  s_rid,
    output [1:0]      s_rresp,
    output reg [31:0] s_rdata,
    output            s_rlast,
    output reg        s_rvalid,
    input             s_rready,
    output reg        start_pulse,
    output reg        clear_pulse,
    output reg [15:0] cfg_in_w,
    output reg [15:0] cfg_in_h,
    output reg [15:0] cfg_in_c,
    output reg [15:0] cfg_out_c,
    output reg [15:0] cfg_out_w,
    output reg [15:0] cfg_out_h,
    input  [31:0]     status_word,
    input  [31:0]     dma_status_word
);

localparam REG_CTRL    = 16'h0000;
localparam REG_STATUS  = 16'h0004;
localparam REG_IN_W    = 16'h0008;
localparam REG_IN_H    = 16'h000c;
localparam REG_IN_C    = 16'h0010;
localparam REG_OUT_C   = 16'h0014;
localparam REG_OUT_W   = 16'h0024;
localparam REG_OUT_H   = 16'h0028;
localparam REG_VERSION = 16'h0030;
localparam REG_DMA_STAT = 16'h0044;

assign s_awready = 1'b1;
assign s_wready  = 1'b1;
assign s_bresp   = 2'b00;
assign s_arready = 1'b1;
assign s_rresp   = 2'b00;
assign s_rlast   = 1'b1;

wire write_fire = s_awvalid & s_wvalid;
wire read_fire  = s_arvalid & ~s_rvalid;
wire [15:0] wr_off = s_awaddr[15:0];
wire [15:0] rd_off = s_araddr[15:0];

always @(posedge aclk or negedge aresetn) begin
    if (!aresetn) begin
        s_bid       <= 5'b0;
        s_bvalid    <= 1'b0;
        s_rid       <= 5'b0;
        s_rdata     <= 32'b0;
        s_rvalid    <= 1'b0;
        start_pulse <= 1'b0;
        clear_pulse <= 1'b0;
        cfg_in_w    <= 16'd3;
        cfg_in_h    <= 16'd3;
        cfg_in_c    <= 16'd1;
        cfg_out_c   <= 16'd1;
        cfg_out_w   <= 16'd1;
        cfg_out_h   <= 16'd1;
    end else begin
        start_pulse <= 1'b0;
        clear_pulse <= 1'b0;
        if (write_fire) begin
            s_bid    <= s_awid;
            s_bvalid <= 1'b1;
            case (wr_off)
                REG_CTRL: begin
                    start_pulse <= s_wdata[0];
                    clear_pulse <= s_wdata[1];
                end
                REG_IN_W:  cfg_in_w  <= s_wdata[15:0];
                REG_IN_H:  cfg_in_h  <= s_wdata[15:0];
                REG_IN_C:  cfg_in_c  <= s_wdata[15:0];
                REG_OUT_C: cfg_out_c <= s_wdata[15:0];
                REG_OUT_W: cfg_out_w <= s_wdata[15:0];
                REG_OUT_H: cfg_out_h <= s_wdata[15:0];
                default: begin end
            endcase
        end else if (s_bvalid && s_bready) begin
            s_bvalid <= 1'b0;
        end

        if (read_fire) begin
            s_rid    <= s_arid;
            s_rvalid <= 1'b1;
            case (rd_off)
                REG_STATUS:   s_rdata <= status_word;
                REG_IN_W:     s_rdata <= {16'b0, cfg_in_w};
                REG_IN_H:     s_rdata <= {16'b0, cfg_in_h};
                REG_IN_C:     s_rdata <= {16'b0, cfg_in_c};
                REG_OUT_C:    s_rdata <= {16'b0, cfg_out_c};
                REG_OUT_W:    s_rdata <= {16'b0, cfg_out_w};
                REG_OUT_H:    s_rdata <= {16'b0, cfg_out_h};
                REG_VERSION:  s_rdata <= 32'h43324944; // C2ID demo
                REG_DMA_STAT: s_rdata <= dma_status_word;
                default:      s_rdata <= 32'h0;
            endcase
        end else if (s_rvalid && s_rready) begin
            s_rvalid <= 1'b0;
        end
    end
end

endmodule

module conv2d_int8_demo_dma_ctrl (
    input             aclk,
    input             aresetn,
    input             start,
    output [3:0]      m_awid,
    output [31:0]     m_awaddr,
    output [7:0]      m_awlen,
    output [2:0]      m_awsize,
    output [1:0]      m_awburst,
    output            m_awlock,
    output [3:0]      m_awcache,
    output [2:0]      m_awprot,
    output reg        m_awvalid,
    input             m_awready,
    output [31:0]     m_wdata,
    output [3:0]      m_wstrb,
    output            m_wlast,
    output reg        m_wvalid,
    input             m_wready,
    input  [3:0]      m_bid,
    input  [1:0]      m_bresp,
    input             m_bvalid,
    output            m_bready,
    output [3:0]      m_arid,
    output [31:0]     m_araddr,
    output [7:0]      m_arlen,
    output [2:0]      m_arsize,
    output [1:0]      m_arburst,
    output            m_arlock,
    output [3:0]      m_arcache,
    output [2:0]      m_arprot,
    output reg        m_arvalid,
    input             m_arready,
    input  [3:0]      m_rid,
    input  [31:0]     m_rdata,
    input  [1:0]      m_rresp,
    input             m_rlast,
    input             m_rvalid,
    output            m_rready,
    output reg        busy
);

reg [1:0] demo_phase;

assign m_awid    = 4'b0;
assign m_awaddr  = 32'h1f300000;
assign m_awlen   = 8'b0;
assign m_awsize  = 3'b010;
assign m_awburst = 2'b01;
assign m_awlock  = 1'b0;
assign m_awcache = 4'b0;
assign m_awprot  = 3'b0;
assign m_wdata   = 32'h0;
assign m_wstrb   = 4'hf;
assign m_wlast   = 1'b1;
assign m_bready  = 1'b1;
assign m_arid    = 4'b0;
assign m_araddr  = 32'h1f300000;
assign m_arlen   = 8'b0;
assign m_arsize  = 3'b010;
assign m_arburst = 2'b01;
assign m_arlock  = 1'b0;
assign m_arcache = 4'b0;
assign m_arprot  = 3'b0;
assign m_rready  = 1'b1;

always @(posedge aclk or negedge aresetn) begin
    if (!aresetn) begin
        demo_phase <= 2'd0;
        m_arvalid  <= 1'b0;
        m_awvalid  <= 1'b0;
        m_wvalid   <= 1'b0;
        busy       <= 1'b0;
    end else begin
        if (start && !busy) begin
            busy      <= 1'b1;
            demo_phase <= 2'd1;
            m_arvalid <= 1'b1;
        end else begin
            case (demo_phase)
                2'd1: if (m_arready) begin
                    m_arvalid <= 1'b0;
                    demo_phase <= 2'd2;
                end
                2'd2: if (m_rvalid) begin
                    m_awvalid <= 1'b1;
                    m_wvalid  <= 1'b1;
                    demo_phase <= 2'd3;
                end
                2'd3: if ((m_awready || !m_awvalid) && (m_wready || !m_wvalid)) begin
                    m_awvalid <= 1'b0;
                    m_wvalid  <= 1'b0;
                    if (m_bvalid) begin
                        busy <= 1'b0;
                        demo_phase <= 2'd0;
                    end
                end
                default: begin
                    busy <= 1'b0;
                    demo_phase <= 2'd0;
                end
            endcase
        end
    end
end

endmodule

module conv2d_int8_demo_buffer_stub #(
    parameter WIDTH = 8,
    parameter INIT_VALUE = 32'h0
) (
    input clk,
    output reg [WIDTH-1:0] sample
);

always @(posedge clk) begin
    sample <= INIT_VALUE;
end

endmodule

module conv2d_int8_demo_mac_fsm (
    input             aclk,
    input             aresetn,
    input             start,
    input             clear,
    input  [7:0]      input_sample,
    input  [7:0]      weight_sample,
    input  [31:0]     bias_sample,
    input  [15:0]     cfg_in_w,
    input  [15:0]     cfg_in_h,
    input  [15:0]     cfg_in_c,
    input  [15:0]     cfg_out_c,
    output reg        busy,
    output reg        done,
    output reg [31:0] result
);

reg [2:0] step;
wire signed [31:0] signed_input  = {{24{input_sample[7]}}, input_sample};
wire signed [31:0] signed_weight = {{24{weight_sample[7]}}, weight_sample};
wire signed [31:0] signed_mac    = signed_input * signed_weight + bias_sample;

always @(posedge aclk or negedge aresetn) begin
    if (!aresetn) begin
        busy   <= 1'b0;
        done   <= 1'b0;
        step   <= 3'd0;
        result <= 32'b0;
    end else begin
        if (clear) begin
            done <= 1'b0;
        end
        if (start && !busy) begin
            busy   <= 1'b1;
            done   <= 1'b0;
            step   <= 3'd0;
            result <= bias_sample;
        end else if (busy) begin
            step <= step + 1'b1;
            result <= signed_mac + {cfg_in_w, cfg_in_h} + {cfg_in_c, cfg_out_c};
            if (step == 3'd4) begin
                busy <= 1'b0;
                done <= 1'b1;
            end
        end
    end
end

endmodule

module conv2d_int8_demo_output_buffer (
    input             clk,
    input             we,
    input  [31:0]     din,
    output reg [31:0] sample
);

always @(posedge clk) begin
    if (we) begin
        sample <= din;
    end
end

endmodule
