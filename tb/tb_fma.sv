`timescale 1ns/1ps
module tb_fma #(parameter integer F=64);
 localparam P=F==64?53:113, LAT=(P+16)/17+5+16;
 reg clk=0;
 always #2 clk=~clk;
 reg [F-1:0] a,b,c,expect_y;
 wire [F-1:0] y;
 fp_fma #(F) dut(clk,a,b,c,y);
 reg [4*F-1:0] ring[0:LAT-1];
 integer fd,n=0,total=0,err=0,rc;
 reg [4*F-1:0] row,check;
 initial begin
    fd=$fopen("vectors.hex","r"); if(!fd) $fatal(1,"missing vectors");
    while(!$feof(fd) || n<total+LAT) begin
       rc=$fscanf(fd,"%h\n",row);
       if(rc==1) begin {a,b,c,expect_y}=row;ring[n%LAT]=row;total=total+1;end
       @(negedge clk);
       if(n+1>=LAT && n+1-LAT<total) begin
          check=ring[(n+1)%LAT];
          if(y!==check[F-1:0]) begin
            if(err<12) $display("mismatch i=%0d abc_ref=%h got=%h",n+1-LAT,check,y);
            err=err+1;
          end
       end
       n=n+1;
    end
    if(err!=0 || total<4913) $fatal(1,"errors %d/%d",err,total);
    $display("PASS FMA binary%0d %0d vectors",F,total);$finish;
 end
endmodule
