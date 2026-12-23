`timescale 1ns/1ps

// Collect the four groups of one K step, low lane first. Last-word
// padding is ignored. The producer may stall between any two beats.
module fp_panel #(parameter integer BITS=2048)(
 input wire clk,rst,input wire [511:0] data,input wire valid,output wire ready,
 output wire [BITS-1:0] panel,output reg full,input wire take);
 localparam integer BEATS=(BITS+511)/512;
 reg [BEATS*512-1:0] buffer_q;
 reg [$clog2(BEATS+1)-1:0] pos;
 assign ready=!full;
 assign panel=buffer_q[BITS-1:0];
 always @(posedge clk) begin
   if(rst) begin full<=0;pos<=0;end
   else if(take) full<=0;
   else if(ready && valid) begin
     buffer_q[pos*512+:512]<=data;
     if(pos==BEATS-1) begin full<=1;pos<=0;end
     else pos<=pos+1'b1;
   end
 end
endmodule

// One PE has exactly 16 clocks of feedback, independent of precision.
// A first product replaces the accumulator of the corresponding slot.
module fp_mac_pe #(parameter integer F=64)(
 input wire clk,input wire [F-1:0] a,b,input wire first,
 input wire capture,rotate,output wire [F-1:0] value);
 localparam E=F==64?11:15,P=F-E, MLAT=(P+16)/17+5;
 wire [2*P-1:0] m;
 wire [E+1:0] e;
 wire ps,pnan,pinf,clear;
 wire [F-1:0] y;
 fp_mul_stage #(F) mult(clk,a,b,m,e,ps,pnan,pinf);
 fp_delay #(1,MLAT) init_sum(clk,first,clear);
 fp_acc_stage #(F) acc(clk,m,e,ps,pnan,pinf,clear ? {F{1'b0}} : y,y);
 // Only the final K round writes the output shift register. Shift out
 // one slot after all rows and column groups have been consumed.
 reg [F-1:0] result[0:15];
 always @(posedge clk) if(capture || rotate) begin
   result[0]<=y;
   for(integer i=1;i<16;i=i+1) result[i]<=result[i-1];
 end
 assign value=result[15];
endmodule

// A transaction computes (4*ROWS x K) * (K x 4*COLS) with +0 initial C.
// The next transaction can be queued while the previous tile drains.
// Output order is [slot][row][column word][lane], slot=4*row_group+col_group.
module fp_mac_array #(parameter integer F=64, ROWS=(F==64?8:5), COLS=(F==64?17:9))(
 input wire clk,rst,input wire [15:0] k_count,
 input wire [511:0] a_data,b_data,input wire a_valid,b_valid,
 output wire a_ready,b_ready, output reg [511:0] c_data,
 output reg c_valid,c_last,input wire c_ready);
 localparam integer P=F==64?53:113, LAT=(P+16)/17+5+16;
 localparam integer AW=ROWS*F,BW=COLS*F,WORDS=(BW+511)/512;
 wire [4*AW-1:0] ap;
 wire [4*BW-1:0] bp;
 wire af,bf;
 reg [3:0] slot;
 reg [15:0] k;
 reg draining,issue,first,last;
 reg [4*AW-1:0] aa;
 reg [4*BW-1:0] bb;
 wire tick=!draining && slot==0 && k_count!=0;
 wire take=tick && af && bf;
 fp_panel #(4*AW) a_buffer(clk,rst,a_data,a_valid,a_ready,ap,af,take);
 fp_panel #(4*BW) b_buffer(clk,rst,b_data,b_valid,b_ready,bp,bf,take);
 // If either operand is late, spend one complete round adding -0.
 // In round-to-nearest, x + (-0) preserves x, including either signed zero.
 // The 16 feedback streams never change phase under backpressure.
 always @(posedge clk) begin
   if(rst) begin
     slot<=0;k<=0;draining<=0;issue<=0;first<=0;last<=0;
   end else begin
     if(!draining && (take || k!=0 || slot!=0)) slot<=slot+1'b1;
     if(tick) begin
       issue<=take;first<=take && k==0;last<=take && k==k_count-1;
       aa<=ap;bb<=bp;
       if(take) k<=k==k_count-1 ? 0:k+1'b1;
     end
     if(slot==15 && last) draining<=1;
     if(draining) begin last<=0;issue<=0;first<=0;end
     if(c_valid && c_ready && c_last) draining<=0;
   end
 end
 reg [3:0] group_index;
 always @(posedge clk) if(rst) group_index<=0;else group_index<=slot;
 // During slot s the *previous* tick has loaded aa,bb. group_index is
 // the slot before the last edge, so the final flag must survive slot 15.
 reg [AW-1:0] a_bus;
 reg [BW-1:0] b_bus;
 reg init_q;
 reg [LAT:0] valid_pipe;
 always @(posedge clk) begin
   a_bus<=issue ? aa[group_index[3:2]*AW+:AW]:{ROWS{1'b1,{(F-1){1'b0}}}};
   b_bus<=issue ? bb[group_index[1:0]*BW+:BW]:0;
   init_q<=first;
   if(rst) valid_pipe<=0;
   else valid_pipe<={valid_pipe[LAT-1:0],last};
 end
 wire capture=valid_pipe[LAT];
 reg [3:0] saved,os;
 reg [$clog2(ROWS+1)-1:0] row;
 reg [$clog2(WORDS+1)-1:0] word_idx;
 reg sending;
 wire advance=!c_valid || c_ready;
 wire end_row=word_idx==WORDS-1;
 wire end_slot=end_row && row==ROWS-1;
 wire rotate=sending && advance && end_slot;
 wire [BW-1:0] result[0:ROWS-1];
 for(genvar i=0;i<ROWS;i=i+1) begin: r
   for(genvar j=0;j<COLS;j=j+1) begin: c
     fp_mac_pe #(F) pe(clk,a_bus[i*F+:F],b_bus[j*F+:F],init_q,
                      capture,rotate,result[i][j*F+:F]);
   end
 end
 reg [WORDS*512-1:0] row_data;
 reg [$clog2(WORDS+1)-1:0] word_q;
 reg row_valid,row_last;
 always @(posedge clk) begin
   if(rst) begin
     saved<=0;sending<=0;os<=0;row<=0;word_idx<=0;
     row_valid<=0;c_valid<=0;c_last<=0;
   end else begin
     if(capture) begin
       saved<=saved+1'b1;
       if(saved==15) sending<=1;
     end
     if(advance) begin
       row_data<=result[row];
       word_q<=word_idx;
       row_valid<=sending;
       row_last<=os==15 && end_slot;
       c_data<=row_data[word_q*512+:512];
       c_valid<=row_valid;
       c_last<=row_valid && row_last;
       if(sending) begin
         word_idx<=end_row ? 0:word_idx+1'b1;
         if(end_row) row<=end_slot ? 0:row+1'b1;
         if(end_slot) begin
           os<=os+1'b1;
           if(os==15) sending<=0;
         end
       end
     end
   end
 end
endmodule
