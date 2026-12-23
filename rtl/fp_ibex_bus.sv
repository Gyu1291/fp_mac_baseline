`timescale 1ns/1ps
// Single-cycle 1-to-3 OBI data bus interconnect for the Ibex CPU.
// Memory map (mirrors ozaki_fpga for direct architectural comparison):
//   0x0000_0000 .. SRAM_BYTES-1 : Local SRAM (IMEM/DMEM)
//   0x1000_0000 .. 0x1000_0FFF  : Host AXI-Lite Control Bridge & Mailbox
//   0x2000_0000 .. 0x2000_0FFF  : FP MAC Accelerator DMA & Direct MMIO
module fp_ibex_bus #(
  parameter int SRAM_WORDS = 4096,
  localparam int SRAM_AW   = $clog2(SRAM_WORDS)
)(
  input  logic               clk,
  input  logic               rst,

  // Master: Ibex data bus
  input  logic               cpu_req_i,
  input  logic               cpu_we_i,
  input  logic [3:0]         cpu_be_i,
  input  logic [31:0]        cpu_addr_i,
  input  logic [31:0]        cpu_wdata_i,
  output logic               cpu_gnt_o,
  output logic               cpu_rvalid_o,
  output logic [31:0]        cpu_rdata_o,
  output logic               cpu_err_o,

  // Slave 0: Local SRAM
  output logic               sram_req_o,
  output logic               sram_we_o,
  output logic [3:0]         sram_be_o,
  output logic [SRAM_AW-1:0] sram_addr_o,
  output logic [31:0]        sram_wdata_o,
  input  logic               sram_gnt_i,
  input  logic               sram_rvalid_i,
  input  logic [31:0]        sram_rdata_i,

  // Slave 1: Host Bridge (0x1000_0000 .. 0x1000_0FFF)
  output logic               bridge_req_o,
  output logic               bridge_we_o,
  output logic [3:0]         bridge_be_o,
  output logic [11:0]        bridge_addr_o,
  output logic [31:0]        bridge_wdata_o,
  input  logic               bridge_gnt_i,
  input  logic               bridge_rvalid_i,
  input  logic [31:0]        bridge_rdata_i,

  // Slave 2: FP MAC Accelerator MMIO (0x2000_0000 .. 0x2000_0FFF)
  output logic               accel_req_o,
  output logic               accel_we_o,
  output logic [3:0]         accel_be_o,
  output logic [11:0]        accel_addr_o,
  output logic [31:0]        accel_wdata_o,
  input  logic               accel_gnt_i,
  input  logic               accel_rvalid_i,
  input  logic [31:0]        accel_rdata_i
);
  typedef enum logic [1:0] {
    SEL_SRAM   = 2'd0,
    SEL_BRIDGE = 2'd1,
    SEL_ACCEL  = 2'd2,
    SEL_ERR    = 2'd3
  } target_e;

  wire sel_sram   = (cpu_addr_i[31:2] < 30'(SRAM_WORDS));
  wire sel_bridge = (cpu_addr_i[31:12] == 20'h10000);
  wire sel_accel  = (cpu_addr_i[31:12] == 20'h20000);
  wire target_e dec_sel = sel_sram   ? SEL_SRAM   :
                          sel_bridge ? SEL_BRIDGE :
                          sel_accel  ? SEL_ACCEL  : SEL_ERR;

  // 1-cycle registered OBI request stage: breaks the Ibex LSU/ALU -> BRAM/MMIO
  // combinational path and decouples slave grant from the CPU address path.
  logic        req_valid_q;
  logic        req_we_q;
  logic [3:0]  req_be_q;
  logic [31:0] req_addr_q;
  logic [31:0] req_wdata_q;
  target_e     req_sel_q;

  assign cpu_gnt_o      = !req_valid_q;

  assign sram_req_o     = req_valid_q && (req_sel_q == SEL_SRAM);
  assign sram_we_o      = req_we_q;
  assign sram_be_o      = req_be_q;
  assign sram_addr_o    = req_addr_q[SRAM_AW+1:2];
  assign sram_wdata_o   = req_wdata_q;

  assign bridge_req_o   = req_valid_q && (req_sel_q == SEL_BRIDGE);
  assign bridge_we_o    = req_we_q;
  assign bridge_be_o    = req_be_q;
  assign bridge_addr_o  = req_addr_q[11:0];
  assign bridge_wdata_o = req_wdata_q;

  assign accel_req_o    = req_valid_q && (req_sel_q == SEL_ACCEL);
  assign accel_we_o     = req_we_q;
  assign accel_be_o     = req_be_q;
  assign accel_addr_o   = req_addr_q[11:0];
  assign accel_wdata_o  = req_wdata_q;

  wire slave_gnt = (req_sel_q == SEL_SRAM)   ? sram_gnt_i   :
                   (req_sel_q == SEL_BRIDGE) ? bridge_gnt_i :
                   (req_sel_q == SEL_ACCEL)  ? accel_gnt_i  : 1'b1;
  wire slave_fire = req_valid_q && slave_gnt;

  target_e resp_sel_q;
  logic    err_rvalid_q;

  always_ff @(posedge clk) begin
    if (rst) begin
      req_valid_q  <= 1'b0;
      req_we_q     <= 1'b0;
      req_be_q     <= 4'd0;
      req_addr_q   <= 32'd0;
      req_wdata_q  <= 32'd0;
      req_sel_q    <= SEL_SRAM;
      resp_sel_q   <= SEL_SRAM;
      err_rvalid_q <= 1'b0;
    end else begin
      err_rvalid_q <= slave_fire && (req_sel_q == SEL_ERR);
      if (slave_fire) begin
        req_valid_q <= 1'b0;
        resp_sel_q  <= req_sel_q;
      end else if (cpu_req_i && cpu_gnt_o) begin
        req_valid_q <= 1'b1;
        req_we_q    <= cpu_we_i;
        req_be_q    <= cpu_be_i;
        req_addr_q  <= cpu_addr_i;
        req_wdata_q <= cpu_wdata_i;
        req_sel_q   <= dec_sel;
      end
    end
  end

  always_comb begin
    cpu_rvalid_o = 1'b0;
    cpu_rdata_o  = 32'd0;
    cpu_err_o    = 1'b0;
    case (resp_sel_q)
      SEL_SRAM: begin
        cpu_rvalid_o = sram_rvalid_i;
        cpu_rdata_o  = sram_rdata_i;
      end
      SEL_BRIDGE: begin
        cpu_rvalid_o = bridge_rvalid_i;
        cpu_rdata_o  = bridge_rdata_i;
      end
      SEL_ACCEL: begin
        cpu_rvalid_o = accel_rvalid_i;
        cpu_rdata_o  = accel_rdata_i;
      end
      default: begin
        cpu_rvalid_o = err_rvalid_q;
        cpu_rdata_o  = 32'd0;
        cpu_err_o    = err_rvalid_q;
      end
    endcase
  end
endmodule
