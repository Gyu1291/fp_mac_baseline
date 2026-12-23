`timescale 1ns/1ps
// Pipeline for binary64/binary128. RNE with gradual underflow. No early
// rounding of the product. NaNs are quiet and canonical, no exception flags.
module fp_mul_stage #(parameter integer F=64, E=(F==64?11:15), P=F-E)(
 input wire clk,input wire [F-1:0] a,b,
 output wire [2*P-1:0] prod,output wire [E+1:0] exponent,
 output wire sign_o,nan_o,inf_o);
 localparam integer LAT=(P+16)/17+5;
 localparam [E+1:0] BIAS=(1<<(E-1))-1;
 wire [E-1:0] ea=a[F-2-:E],eb=b[F-2-:E];
 wire [P-1:0] ma={|ea,a[P-2:0]},mb={|eb,b[P-2:0]};
 wire na=(&ea) && |a[P-2:0], nb=(&eb) && |b[P-2:0];
 wire invalid=na || nb || ((&ea) && !mb) || ((&eb) && !ma);
 // Zeros have no leading bit. For zero products force a low exponent,
 // otherwise a large finite counterpart could shift C out of range.
 wire [E+1:0] ax=ea==0 ? 1 : ea, bx=eb==0 ? 1 : eb;
 wire [E+1:0] ex=(!ma || !mb) ? 0 : ax+bx-BIAS+1'b1;
 fp_product #(P) multiply(clk,ma,mb,prod);
 fp_delay #(E+5,LAT) meta(clk,{ex,a[F-1]^b[F-1],invalid,(&ea)||(&eb)},
                           {exponent,sign_o,nan_o,inf_o});
endmodule

// One registered radix-4 leading-zero step. Limit the left shift so that
// the exponent never falls below emin. The top bit can remain zero there.
module fp_norm_step #(parameter integer W=111, X=13, S=1)(
 input wire clk,input wire [W-1:0] v,input wire [X-1:0] room,
 output reg [W-1:0] q,output reg [X-1:0] left);
 wire [255:0] test_bits={v,{(256-W){1'b0}}};
 wire s3=!(|test_bits[255-:3*S]) && (room>=3*S);
 wire s2=!(|test_bits[255-:2*S]) && (room>=2*S);
 wire s1=!(|test_bits[255-:S]) && (room>=S);
 always @(posedge clk) begin
   q<=s3 ? v<<(3*S) : s2 ? v<<(2*S) : s1 ? v<<S : v;
   left<=room-(s3 ? 3*S : s2 ? 2*S : s1 ? S : 0);
 end
endmodule

// Shift in bounded steps. A jammed low bit records the OR of the tail.
module fp_align_step #(parameter integer W=110, STEP=1, BITS=3)(
 input wire clk,input wire [W-1:0] v,input wire [BITS-1:0] n,output reg [W-1:0] q);
 reg [W-1:0] t;
 always @* begin
   t=v;
   for(integer i=0;i<BITS;i=i+1) begin
     if(n[i]) t=(t>>(STEP<<i)) | (| (t << ((STEP<<i)>=W ? 0 : W-(STEP<<i))));
   end
 end
 always @(posedge clk) q<=t;
endmodule

(* use_dsp="no" *)
module fp_acc_stage #(parameter integer F=64, E=(F==64?11:15), P=F-E)(
 input wire clk,input wire [2*P-1:0] prod,input wire [E+1:0] ep,
 input wire ps,pnan,pinf,input wire [F-1:0] c,output reg [F-1:0] y);
 localparam integer W=2*P+4, X=E+2;
 localparam [X-1:0] EXP_MAX=(1<<E)-1;
 wire [E-1:0] ce=c[F-2-:E];
 wire [X-1:0] ec=ce==0 ? 1 : ce;
 wire [P-1:0] cm={|ce,c[P-2:0]};
 wire cs=c[F-1], ci=&ce, sub=ps^cs;
 wire nan=pnan || (ci && |c[P-2:0]) || (pinf && ci && sub);
 wire inf=pinf || ci;
 // 1. Signed exponent comparison. ep includes the product carry position.
 wire take_c=$signed(ec)>$signed(ep);
 reg swap;
 reg [X-1:0] diff,room1;
 reg [W-1:0] px,cx;
 reg [4:0] flags1;
 always @(posedge clk) begin
   swap<=take_c;
   diff<=take_c ? ec-ep : ep-ec;
   room1<=take_c ? ec:ep;
   px<={prod,4'b0};cx<={cm,{(P+4){1'b0}}};
   flags1<={nan,inf,pinf ? ps:cs,sub,take_c ? cs:ps};
 end
 // 2..5. Select and align. Unnormalized subnormal factors are allowed:
 // at most one factor can be subnormal when ep >= emin. C has P+4
 // trailing zeros, covering cancellation even in that case.
 reg [7:0] shift;
 reg [W-1:0] hi,lo;
 always @(posedge clk) begin
   shift<=(|diff[X-1:8]) ? 8'hff : diff[7:0];
   hi<=swap ? cx:px;
   lo<=swap ? px:cx;
 end
 wire [W-1:0] s1,s2,small_aligned,big_aligned;
 wire [4:0] n1;
 wire [1:0] n2;
 fp_delay #(5,1) d1(clk,shift[7:3],n1);
 fp_delay #(2,1) d2(clk,n1[4:3],n2);
 fp_align_step #(W,1,3) r1(clk,lo,shift[2:0],s1);
 fp_align_step #(W,8,3) r2(clk,s1,n1[2:0],s2);
 fp_align_step #(W,64,2) r3(clk,s2,n2,small_aligned);
 fp_delay #(W,3) dh(clk,hi,big_aligned);
 wire sub5,sub7;
 fp_delay #(1,4) ds(clk,flags1[1],sub5);
 // 6..9. The extra bit is either an addition carry or a borrow.
 wire [W:0] raw,mag;
 fp_add2 #(W+1) combine(clk,{1'b0,big_aligned},
              {1'b0,small_aligned}^{(W+1){sub5}},sub5,raw);
 fp_delay #(1,2) ds2(clk,sub5,sub7);
 wire neg7=sub7 && raw[W];
 fp_add2 #(W+1) absolute(clk,raw^{(W+1){neg7}},{(W+1){1'b0}},neg7,mag);
 // 10..13. Normalize at most 255 places, stopping at the subnormal floor.
 wire [W:0] sig[0:4];
 wire [X-1:0] room[0:4];
 assign sig[0]=mag;
 fp_delay #(X,8) de(clk,room1,room[0]);
 for(genvar i=0;i<4;i=i+1) begin: norm
   fp_norm_step #(W+1,X,64>>(2*i)) n(clk,sig[i],room[i],sig[i+1],room[i+1]);
 end
 // 14. Classify and collect guard/sticky. Preserve signed zero for
 // same-sign zero terms. Exact opposite-sign cancellation gives +0.
 wire [4:0] f13;
 wire neg13;
 fp_delay #(5,12) df(clk,flags1,f13);
 fp_delay #(1,6) dn(clk,neg7,neg13);
 reg [P-1:0] main;
 reg inc,sgn,isnan,isinf,infsgn;
 reg [X-1:0] rem_exp;
 always @(posedge clk) begin
   main<=sig[4][W-:P];
   inc<=sig[4][W-P] && (sig[4][W-P+1] || |sig[4][W-P-1:0]);
   sgn<=f13[1] && !sig[4] ? 1'b0 : f13[0]^neg13;
   rem_exp<=room[4];
   {isnan,isinf,infsgn}<=f13[4:2];
 end
 // 15..16. Rounding may promote a subnormal or carry to a new binade.
 reg [P:0] rounded;
 reg [X-1:0] er;
 reg sign15,nan15,inf15,si15;
 always @(posedge clk) begin
   rounded<={1'b0,main}+inc;er<=rem_exp;
   {sign15,nan15,inf15,si15}<={sgn,isnan,isinf,infsgn};
 end
 wire [X-1:0] final_exp=er+1'b1+rounded[P];
 always @(posedge clk) begin
   if(nan15) y<={1'b0,{E{1'b1}},1'b1,{(P-2){1'b0}}};
   else if(inf15) y<={si15,{E{1'b1}},{(P-1){1'b0}}};
   else if(!rounded[P] && !rounded[P-1]) y<={sign15,{E{1'b0}},rounded[P-2:0]};
   else if(final_exp>=EXP_MAX) y<={sign15,{E{1'b1}},{(P-1){1'b0}}};
   else y<={sign15,final_exp[E-1:0],rounded[P-2:0]};
 end
endmodule

// Standalone FMA. One independent A*B+C operation per cycle.
module fp_fma #(parameter integer F=64)(
 input wire clk,input wire [F-1:0] a,b,c,output wire [F-1:0] y);
 localparam E=F==64?11:15, P=F-E, MLAT=(P+16)/17+5;
 wire [2*P-1:0] m;
 wire [E+1:0] e;
 wire sign_p,nan_p,inf_p;
 wire [F-1:0] cd;
 fp_mul_stage #(F) mult(clk,a,b,m,e,sign_p,nan_p,inf_p);
 fp_delay #(F,MLAT) dc(clk,c,cd);
 fp_acc_stage #(F) acc(clk,m,e,sign_p,nan_p,inf_p,cd,y);
endmodule
