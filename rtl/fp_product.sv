`timescale 1ns/1ps
// Exact unsigned significand multiplier. Latency = LIMBS + 5 clocks.
// Pair products of equal weight share a DSP48E2 PC cascade. After
// deskew, every third diagonal occupies disjoint bits of a single vector.
module fp_delay #(parameter integer WIDTH=1, N=1)(
 input wire clk,input wire [WIDTH-1:0] d,output wire [WIDTH-1:0] q);
 if(N==0) assign q=d;
 else begin: pipe
   reg [WIDTH-1:0] p[0:N-1];
   always @(posedge clk) begin
     p[0]<=d;
     for(integer i=1;i<N;i=i+1) p[i]<=p[i-1];
   end
   assign q=p[N-1];
 end
endmodule

// Two-stage carry-split adder. Keeps wide carry chains off the clock path.
(* use_dsp="no" *)
module fp_add2 #(parameter integer W=110)(
 input wire clk,input wire [W-1:0] a,b,input wire cin,output wire [W-1:0] sum);
 localparam L=W/2;
 reg [L:0] lo;
 reg [W-L-1:0] ah,bh,hi;
 reg [L-1:0] low;
 always @(posedge clk) begin
   lo<={1'b0,a[L-1:0]}+{1'b0,b[L-1:0]}+cin;
   ah<=a[W-1:L];bh<=b[W-1:L];
   hi<=ah+bh+lo[L];low<=lo[L-1:0];
 end
 assign sum={hi,low};
endmodule

module fp_digit #(parameter integer FIRST=0)(
 input wire clk,input wire [16:0] a,b,input wire [47:0] prev,
 output wire [47:0] pc,product);
`ifdef FP_BEHAVIORAL_DSP
 reg [16:0] aq,bq;
 reg [33:0] m;
 reg [47:0] p;
 always @(posedge clk) begin
   aq<=a;bq<=b;m<=aq*bq;p<=m+(FIRST ? 48'd0:prev);
 end
 assign pc=p;
 assign product=p;
`else
 DSP48E2 #(.AREG(1),.BREG(1),.ACASCREG(1),.BCASCREG(1),.MREG(1),.PREG(1),
  .ADREG(0),.DREG(0),.CREG(0),.INMODEREG(0),.OPMODEREG(0),.CARRYINREG(0),
  .CARRYINSELREG(0),.ALUMODEREG(0),.USE_MULT("MULTIPLY"),.USE_SIMD("ONE48")) mul (
  .CLK(clk),.A({13'd0,a}),.B({1'b0,b}),.C(48'd0),.D(27'd0),
  .PCIN(prev),.ACIN(30'd0),.BCIN(18'd0),.PCOUT(pc),.P(product),
  .OPMODE(FIRST ? 9'b000000101:9'b000010101),.ALUMODE(4'd0),.INMODE(5'd0),
  .CARRYINSEL(3'd0),.CARRYIN(1'b0),.CARRYCASCIN(1'b0),.MULTSIGNIN(1'b0),
  .CEA1(1'b1),.CEA2(1'b1),.CEB1(1'b1),.CEB2(1'b1),.CEM(1'b1),.CEP(1'b1),
  .CEAD(1'b0),.CED(1'b0),.CEC(1'b0),.CEINMODE(1'b0),.CECTRL(1'b0),
  .CEALUMODE(1'b0),.CECARRYIN(1'b0),.RSTA(1'b0),.RSTB(1'b0),.RSTM(1'b0),
  .RSTP(1'b0),.RSTC(1'b0),.RSTD(1'b0),.RSTCTRL(1'b0),.RSTINMODE(1'b0),
  .RSTALUMODE(1'b0),.RSTALLCARRYIN(1'b0),.ACOUT(),.BCOUT(),.CARRYOUT(),
  .CARRYCASCOUT(),.MULTSIGNOUT(),.OVERFLOW(),.UNDERFLOW(),.PATTERNDETECT(),
  .PATTERNBDETECT(),.XOROUT());
`endif
endmodule

module fp_product #(parameter integer P=53)(
 input wire clk,input wire [P-1:0] a,b,output wire [2*P-1:0] product);
 localparam integer L=(P+16)/17, D=(P+L-1)/L, DW=2*D+$clog2(L);
 wire [L*D-1:0] xa=a,xb=b;
 wire [DW-1:0] diag[0:2*L-2];
 for(genvar t=0;t<2*L-1;t=t+1) begin: column
   localparam integer I0=(t<L)?0:t-L+1, LEN=(t<L)?t+1:2*L-1-t;
   wire [47:0] pc[0:LEN],out[0:LEN-1];
   assign pc[0]=0;
   for(genvar k=0;k<LEN;k=k+1) begin: digit
     localparam integer I=I0+k,J=t-I;
     wire [D-1:0] u,v;
     fp_delay #(D,k) da(clk,xa[I*D+:D],u);
     fp_delay #(D,k) db(clk,xb[J*D+:D],v);
     fp_digit #(.FIRST(k==0)) dsp(clk,17'(u),17'(v),
                                  pc[k],pc[k+1],out[k]);
   end
   fp_delay #(DW,L-LEN) deskew(clk,out[LEN-1][DW-1:0],diag[t]);
 end
 reg [2*P-1:0] groups[0:2];
 reg [2*P-1:0] partial,carry;
 always @* begin
   for(integer i=0;i<3;i=i+1) groups[i]=0;
   for(integer n=0;n<2*L-1;n=n+1)
     groups[n%3]=groups[n%3] | ( (2*P)'(diag[n]) << (D*n) );
 end
 always @(posedge clk) begin
   partial<=groups[0]^groups[1]^groups[2];
   carry<=((groups[0]&groups[1])|(groups[1]&groups[2])|(groups[2]&groups[0]))<<1;
 end
 fp_add2 #(2*P) finish(clk,partial,carry,1'b0,product);
endmodule
