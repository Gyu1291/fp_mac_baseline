`timescale 1ns/1ps
module read_model #(parameter integer N=1, parameter FILE="a.hex",parameter [63:0] BASE=0)(
 input wire clk,reset,input wire [63:0] addr,input wire [7:0] len,
 input wire [2:0] size,input wire [1:0] burst,input wire av,output reg ar,
 output wire [511:0] data,output wire [1:0] resp,output wire last,output reg valid,input wire ready);
 reg [511:0] mem[0:N-1];
 initial $readmemh(FILE,mem);
 integer index_q[0:7],length_q[0:7];
 integer count,head,tail,pos;
 wire push=av && ar, pop=valid && ready && last;
 assign data=mem[index_q[head]+pos];
 assign resp=0;
 assign last=pos==length_q[head];
 always @(posedge clk) begin
   if(reset) begin count<=0;head<=0;tail<=0;pos<=0;ar<=0;valid<=0;end
   else begin
     ar<=(count<7) && $urandom_range(2)!=0;
     if(push) begin
       if(addr<BASE || addr+64*(len+1)>BASE+N*64 || |addr[5:0] ||
          addr[11:0]+64*(len+1)>4096 || size!=6 || burst!=1 || len>=32)
         $fatal(1,"invalid AXI read addr=%h len=%0d",addr,len);
       index_q[tail]<=(addr-BASE)/64;
       length_q[tail]<=len;
       tail<=(tail+1)%8;
     end
     count<=count+push-pop;
     if(!valid || ready) valid<=count>0 && !pop && $urandom_range(5)>0;
     if(valid && ready) pos<=last?0:pos+1;
     if(pop) head<=(head+1)%8;
   end
 end
endmodule

module tb_kernel #(parameter integer F=64,R=2,C=3,K=17,NR=2,NC=2);
 localparam NA=(4*R*F+511)/512*K*NR, NB=(4*C*F+511)/512*K*NC;
 localparam NW=(C*F+511)/512*16*R*NR*NC;
 localparam [63:0] A=64'h100000fc0,B=64'h200000d40,D=64'h300000000;
 reg [511:0] gold[0:NW-1];
 initial $readmemh("c.hex",gold);
 logic  ap_clk;
 logic  ap_rst_n;
 wire [63:0] m_axi_gmem_araddr;
 wire [7:0] m_axi_gmem_arlen;
 wire [2:0] m_axi_gmem_arsize;
 wire [1:0] m_axi_gmem_arburst;
 wire  m_axi_gmem_arvalid;
 logic  m_axi_gmem_arready;
 logic [511:0] m_axi_gmem_rdata;
 logic [1:0] m_axi_gmem_rresp;
 logic  m_axi_gmem_rlast;
 logic  m_axi_gmem_rvalid;
 wire  m_axi_gmem_rready;
 wire [63:0] m_axi_gmem_b_araddr;
 wire [7:0] m_axi_gmem_b_arlen;
 wire [2:0] m_axi_gmem_b_arsize;
 wire [1:0] m_axi_gmem_b_arburst;
 wire  m_axi_gmem_b_arvalid;
 logic  m_axi_gmem_b_arready;
 logic [511:0] m_axi_gmem_b_rdata;
 logic [1:0] m_axi_gmem_b_rresp;
 logic  m_axi_gmem_b_rlast;
 logic  m_axi_gmem_b_rvalid;
 wire  m_axi_gmem_b_rready;
 wire [63:0] m_axi_out_awaddr;
 wire [7:0] m_axi_out_awlen;
 wire [2:0] m_axi_out_awsize;
 wire [1:0] m_axi_out_awburst;
 wire  m_axi_out_awvalid;
 logic  m_axi_out_awready;
 wire [511:0] m_axi_out_wdata;
 wire [63:0] m_axi_out_wstrb;
 wire  m_axi_out_wlast;
 wire  m_axi_out_wvalid;
 logic  m_axi_out_wready;
 logic [1:0] m_axi_out_bresp;
 logic  m_axi_out_bvalid;
 wire  m_axi_out_bready;
 logic [7:0] s_axi_control_awaddr;
 logic  s_axi_control_awvalid;
 wire  s_axi_control_awready;
 logic [31:0] s_axi_control_wdata;
 logic [3:0] s_axi_control_wstrb;
 logic  s_axi_control_wvalid;
 wire  s_axi_control_wready;
 wire [1:0] s_axi_control_bresp;
 wire  s_axi_control_bvalid;
 logic  s_axi_control_bready;
 logic [7:0] s_axi_control_araddr;
 logic  s_axi_control_arvalid;
 wire  s_axi_control_arready;
 wire [31:0] s_axi_control_rdata;
 wire [1:0] s_axi_control_rresp;
 wire  s_axi_control_rvalid;
 logic  s_axi_control_rready;
 fp_mac_kernel #(F,R,C) dut(.*);
 initial ap_clk=0;
 always #2 ap_clk=~ap_clk;
 read_model #(NA,"a.hex",A) ram_a(
   ap_clk,!ap_rst_n,m_axi_gmem_araddr,m_axi_gmem_arlen,m_axi_gmem_arsize,m_axi_gmem_arburst,
   m_axi_gmem_arvalid,m_axi_gmem_arready,m_axi_gmem_rdata,m_axi_gmem_rresp,
   m_axi_gmem_rlast,m_axi_gmem_rvalid,m_axi_gmem_rready);
 read_model #(NB,"b.hex",B) ram_b(
   ap_clk,!ap_rst_n,m_axi_gmem_b_araddr,m_axi_gmem_b_arlen,m_axi_gmem_b_arsize,m_axi_gmem_b_arburst,
   m_axi_gmem_b_arvalid,m_axi_gmem_b_arready,m_axi_gmem_b_rdata,m_axi_gmem_b_rresp,
   m_axi_gmem_b_rlast,m_axi_gmem_b_rvalid,m_axi_gmem_b_rready);
 integer w=0,addr_count=0,t=0;
 reg addressed=0,written=0;
 always @(posedge ap_clk) begin
   t<=t+1;
   if(t>2*NR*NC*(K*160+NW*12+1000)) $fatal(1,"kernel timeout w=%0d",w);
   m_axi_out_awready<=!addressed && $urandom_range(3)==0;
   m_axi_out_wready<=!written && $urandom_range(3)!=0;
   m_axi_out_bresp<=0;
   if(m_axi_out_awvalid && m_axi_out_awready) begin
     if(m_axi_out_awaddr!==D+(addr_count%(NW/16))*1024 || m_axi_out_awlen!=15 ||
        m_axi_out_awsize!=6 || m_axi_out_awburst!=1) $fatal(1,"bad AW");
     addressed<=1;addr_count<=addr_count+1;
   end
   if(m_axi_out_wvalid && m_axi_out_wready) begin
     if(m_axi_out_wlast!==(w%16==15) || !(&m_axi_out_wstrb) || m_axi_out_wdata!==gold[w%NW])
       $fatal(1,"word %0d expected=%h got=%h",w,gold[w%NW],m_axi_out_wdata);
     w<=w+1;
     if(m_axi_out_wlast) written<=1;
   end
   if(!ap_rst_n) m_axi_out_bvalid<=0;
   else if(m_axi_out_bvalid && m_axi_out_bready) begin
     m_axi_out_bvalid<=0;written<=0;addressed<=0;
   end else if(written && addressed && $urandom_range(2)!=0) m_axi_out_bvalid<=1;
 end
 task automatic write_reg(input [7:0] addr,input [31:0] data);
   begin
     @(negedge ap_clk);
     s_axi_control_awaddr=addr;s_axi_control_wdata=data;
     s_axi_control_wvalid=1;
     do @(posedge ap_clk);while(!s_axi_control_wready);
     @(negedge ap_clk);s_axi_control_wvalid=0;s_axi_control_awvalid=1;
     do @(posedge ap_clk);while(!s_axi_control_awready);
     @(negedge ap_clk);s_axi_control_awvalid=0;
     do @(posedge ap_clk);while(!s_axi_control_bvalid);
   end
 endtask
 task automatic read_reg(input [7:0] addr,output [31:0] data);
   begin
     @(negedge ap_clk);s_axi_control_araddr=addr;s_axi_control_arvalid=1;
     do @(posedge ap_clk);while(!s_axi_control_arready);
     @(negedge ap_clk);s_axi_control_arvalid=0;
     do @(posedge ap_clk);while(!s_axi_control_rvalid);
     data=s_axi_control_rdata;
   end
 endtask
 reg [31:0] data;
 initial begin
   ap_rst_n=0;s_axi_control_awvalid=0;s_axi_control_wvalid=0;s_axi_control_wstrb=15;
   s_axi_control_arvalid=0;s_axi_control_bready=1;s_axi_control_rready=1;
   repeat(6) @(negedge ap_clk);
   ap_rst_n=1;
   repeat(4) @(negedge ap_clk);
   write_reg('h10,A[31:0]);write_reg('h14,A[63:32]);
   write_reg('h1c,B[31:0]);write_reg('h20,B[63:32]);
   write_reg('h28,D[31:0]);write_reg('h2c,D[63:32]);
   write_reg('h34,NR);write_reg('h3c,NC);
   write_reg('h00,1);
   do read_reg(0,data);while(!data[1]);
   read_reg('h48,data);
   if(data!==8) $fatal(1,"bad config accepted");
   write_reg('h44,K);
   for(integer run=1;run<=2;run=run+1) begin
     write_reg(0,1);
     do read_reg(0,data);while(!data[1]);
     read_reg('h48,data);
     if(data!==0 || w!=run*NW || addr_count!=run*NW/16) $fatal(1,"wrong status or word count");
   end
   $display("PASS kernel binary%0d %0dx%0d K=%0d %0d tiles x 2 runs, %0d cycles",F,R,C,K,NR*NC,t);
   $finish;
 end
endmodule
