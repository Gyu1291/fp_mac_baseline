`timescale 1ns/1ps
// Row-major tile traversal with repeated panel addresses. A advances
// only after the last tile of a row. B is rewound at that point.
module fp_reader #(parameter integer REPLAY_A=1, BEATS_PER_K=4)(
 input wire clk,reset,input wire [63:0] base,
 input wire [15:0] rows,cols,depth,
 output wire [511:0] data,output wire valid,input wire ready,
 output wire error,
 output wire [63:0] araddr,output wire [7:0] arlen,
 output wire [2:0] arsize,output wire [1:0] arburst,
 output wire arvalid,input wire arready,
 input wire [511:0] rdata,input wire [1:0] rresp,input wire rlast,rvalid,output wire rready);
 wire [31:0] panel_words=BEATS_PER_K*depth;
 reg [63:0] ptr,panel_base;
 reg [31:0] left;
 reg [15:0] i,j;
 reg finished;
 // No IDs, up to eight in-order bursts. 32 beats or the next 4 KiB
 // boundary, whichever occurs first. No combinational ready -> valid path.
 wire [6:0] limit=7'd64-{1'b0,ptr[11:6]};
 wire [5:0] cap=limit<32 ? limit[5:0]:6'd32;
 wire [5:0] burst=left<cap ? left[5:0]:cap;
 wire [63:0] next_ptr=ptr+{52'd0,burst,6'd0};
 reg [5:0] lengths[0:7];
 reg [2:0] head,tail;
 reg [3:0] count;
 reg [5:0] beat;
 assign araddr=ptr;
 assign arlen={2'd0,burst}-1'b1;
 assign arsize=6;
 assign arburst=1;
 assign arvalid=!reset && !finished && count<8;
 wire push=arvalid && arready;
 wire pop=rready && rvalid;
 wire last=beat==lengths[head];
 wire retire=pop && last;
 assign error=pop && (rresp!=0 || rlast!=last);
 // Local queue decouples burst returns from the fixed 16-slot schedule.
 (* ram_style="distributed" *) reg [511:0] fifo[0:31];
 reg [4:0] wr,rd;
 reg [5:0] fill;
 assign data=fifo[rd];
 assign valid=fill!=0;
 assign rready=!reset && count!=0 && fill<32;
 wire consume=ready && valid;
 always @(posedge clk) begin
   if(reset) begin
     i<=0;j<=0;ptr<=base;panel_base<=base;left<=panel_words;finished<=0;
     head<=0;tail<=0;count<=0;beat<=1;wr<=0;rd<=0;fill<=0;
   end else begin
     if(push) begin
       lengths[tail]<=burst;
       tail<=tail+1'b1;
       if(left>burst) begin ptr<=next_ptr;left<=left-burst;end
       else begin
         left<=panel_words;
         if(j==cols-1) begin
           j<=0;i<=i+1'b1;
           if(i==rows-1) finished<=1;
           panel_base<=next_ptr;
           ptr<=REPLAY_A ? next_ptr:base;
         end else begin
           j<=j+1'b1;
           ptr<=REPLAY_A ? panel_base:next_ptr;
         end
       end
     end
     if(pop) begin
       fifo[wr]<=rdata;wr<=wr+1'b1;
       beat<=last ? 1:beat+1'b1;
       if(last) head<=head+1'b1;
     end
     if(consume) rd<=rd+1'b1;
     count<=count+push-retire;
     fill<=fill+pop-consume;
   end
 end
endmodule
