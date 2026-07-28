module int_ctrl(
    input         clk,
    input         rst_n,

    input  [31:0] int_in,
    input  [31:0] int_en,
    input  [31:0] int_edge,
    input  [31:0] int_pol,
    input  [31:0] int_clr,
    input  [31:0] int_set,

    output [31:0] int_state,
    output        int_out
);

reg [31:0] int_sync;
reg [31:0] int_delay;
reg [31:0] int_state_r;

always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        int_sync  <= 32'd0;
        int_delay <= 32'd0;
    end else begin
        int_sync  <= int_in;
        int_delay <= int_sync;
    end
end

wire [31:0] int_trigger;
wire [31:0] edge_rise;
wire [31:0] edge_fall;
wire [31:0] edge_sel;
wire [31:0] level_sel;

assign edge_rise = (~int_delay) & int_sync;
assign edge_fall = int_delay & (~int_sync);
// int_pol=1 selects rising/high-active, int_pol=0 selects falling/low-active.
assign edge_sel  = (int_pol & edge_rise) | ((~int_pol) & edge_fall);
assign level_sel = (int_pol & int_sync)  | ((~int_pol) & (~int_sync));
assign int_trigger = (int_edge & edge_sel) | ((~int_edge) & level_sel);

assign int_state = int_state_r;
assign int_out   = |(int_en & int_state);

integer i;
always @(posedge clk or negedge rst_n) begin
    if(!rst_n) begin
        int_state_r <= 32'd0;
    end else begin
        for(i=0; i<32; i=i+1) begin
            if(int_edge[i]) begin
                if(int_clr[i])
                    int_state_r[i] <= 1'b0;
                else if(int_set[i])
                    int_state_r[i] <= 1'b1;
                else if(int_en[i] && edge_sel[i])
                    int_state_r[i] <= 1'b1;
            end else begin
                if(int_clr[i])
                    int_state_r[i] <= 1'b0;
                else if(int_set[i])
                    int_state_r[i] <= 1'b1;
                else
                    int_state_r[i] <= int_en[i] && level_sel[i];
            end
        end
    end
end

endmodule
