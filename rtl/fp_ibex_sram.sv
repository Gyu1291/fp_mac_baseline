`timescale 1ns/1ps
// Dual-port local SRAM (IMEM + DMEM) for the embedded Ibex RISC-V controller.
// Port A: dedicated Ibex instruction fetch (read-only, 1-cycle latency).
// Port B: arbitrated between Host AXI-Lite firmware loader (priority) and Ibex data bus.
module fp_ibex_sram #(
  parameter int WORDS = 4096, // 16 KiB default (4 RAMB36 tiles)
  localparam int AW   = $clog2(WORDS)
)(
  input  logic          clk,
  input  logic          rst,
  input  logic          cpu_rst,

  // Port A: Ibex instruction fetch (read-only)
  input  logic          instr_req_i,
  input  logic [AW-1:0] instr_addr_i,
  output logic          instr_gnt_o,
  output logic          instr_rvalid_o,
  output logic [31:0]   instr_rdata_o,

  // Port B0: Host AXI-Lite loader (priority)
  input  logic          host_req_i,
  input  logic          host_we_i,
  input  logic [3:0]    host_be_i,
  input  logic [AW-1:0] host_addr_i,
  input  logic [31:0]   host_wdata_i,
  output logic [31:0]   host_rdata_o,

  // Port B1: Ibex data bus
  input  logic          cpu_req_i,
  input  logic          cpu_we_i,
  input  logic [3:0]    cpu_be_i,
  input  logic [AW-1:0] cpu_addr_i,
  input  logic [31:0]   cpu_wdata_i,
  output logic          cpu_gnt_o,
  output logic          cpu_rvalid_o,
  output logic [31:0]   cpu_rdata_o
);
  (* ram_style = "block" *) logic [31:0] mem [0:WORDS-1];

  initial begin
    for (int i = 0; i < WORDS; i++) mem[i] = 32'h0000_0013; // RV32 NOP
    `include "fp_ibex_fw_init.svh"
`ifndef SYNTHESIS
    begin
      string fw_hex;
      if ($value$plusargs("FW_HEX=%s", fw_hex)) begin
        $readmemh(fw_hex, mem);
      end
    end
`endif
  end

  assign instr_gnt_o = 1'b1;

  always_ff @(posedge clk) begin
    if (instr_req_i) instr_rdata_o <= mem[instr_addr_i];
  end

  always_ff @(posedge clk) begin
    if (cpu_rst) instr_rvalid_o <= 1'b0;
    else         instr_rvalid_o <= instr_req_i;
  end

  wire          b_req   = host_req_i || cpu_req_i;
  wire          b_we    = host_req_i ? host_we_i    : cpu_we_i;
  wire [3:0]    b_be    = host_req_i ? host_be_i    : cpu_be_i;
  wire [AW-1:0] b_addr  = host_req_i ? host_addr_i  : cpu_addr_i;
  wire [31:0]   b_wdata = host_req_i ? host_wdata_i : cpu_wdata_i;
  logic [31:0]  b_rdata;

  assign cpu_gnt_o    = !host_req_i;
  assign host_rdata_o = b_rdata;
  assign cpu_rdata_o  = b_rdata;

  always_ff @(posedge clk) begin
    if (b_req) begin
      if (b_we) begin
        if (b_be[0]) mem[b_addr][ 7: 0] <= b_wdata[ 7: 0];
        if (b_be[1]) mem[b_addr][15: 8] <= b_wdata[15: 8];
        if (b_be[2]) mem[b_addr][23:16] <= b_wdata[23:16];
        if (b_be[3]) mem[b_addr][31:24] <= b_wdata[31:24];
      end
      b_rdata <= mem[b_addr];
    end
  end

  always_ff @(posedge clk) begin
    if (cpu_rst) cpu_rvalid_o <= 1'b0;
    else         cpu_rvalid_o <= cpu_req_i && cpu_gnt_o;
  end

  logic unused_rst;
  assign unused_rst = rst;
endmodule
