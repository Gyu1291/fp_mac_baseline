`timescale 1ns/1ps
module tb_array #(parameter integer F=64,R=2,C=3,K=13,NR=2,NC=2);
 localparam NA=(4*R*F+511)/512*K, NB=(4*C*F+511)/512*K, NW=(C*F+511)/512*16*R;
 reg [511:0] a[0:NA*NR-1],b[0:NB*NC-1],gold[0:NW*NR*NC-1];
 reg clk=0,rst=1;
 always #2 clk=~clk;
 integer i=0,j=0,w=0,t=0;
 reg av=0,bv=0,cr=0;
 wire ar,br,cv,cl;
 wire [511:0] cd;
 wire [511:0] ad=a[(i/(NC*NA))*NA+i%NA],bd=b[j%(NB*NC)];
 fp_mac_array #(F,R,C) dut(clk,rst,16'(K),ad,bd,av,bv,ar,br,cd,cv,cl,cr);
 reg stalled=0,can_a=1,can_b=1;
 reg [512:0] held;
 always @(posedge clk) if(!rst) begin
   t=t+1;
   if(t>NR*NC*(K*256+NW*10+500)) $fatal(1,"timeout %d %d %d",i,j,w);
   can_a<=!av || ar;can_b<=!bv || br;
   if(av && ar)i<=i+1;
   if(bv && br)j<=j+1;
   if(stalled && (!cv || {cd,cl}!==held)) $fatal(1,"unstable C");
   stalled<=cv && !cr;held<={cd,cl};
   if(cv && cr) begin
     if(cd!==gold[w] || cl!==(w%NW==NW-1)) $fatal(1,"word %0d expected=%h got=%h last=%b",w,gold[w],cd,cl);
     w<=w+1;
     if(w==NW*NR*NC-1) begin
       if(i!=NA*NR*NC || j!=NB*NR*NC) $fatal(1,"wrong input count");
       $display("PASS array binary%0d %0dx%0d K=%0d %0d outputs %0d cycles",F,R,C,K,16*R*C*NR*NC,t);
       $finish;
     end
   end
 end
 initial begin
   $readmemh("a.hex",a);$readmemh("b.hex",b);$readmemh("c.hex",gold);
   repeat(5) @(negedge clk);
   rst=0;
   forever begin
     if(can_a) av=(i<NA*NR*NC) && $urandom_range(4)>0;
     if(can_b) bv=(j<NB*NR*NC) && $urandom_range(4)>0 && (t%93>32);
     cr=$urandom_range(3)>0;
     @(negedge clk);
   end
 end
endmodule
