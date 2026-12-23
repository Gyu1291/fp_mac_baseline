`timescale 1ns/1ps
// FPGA-friendly primitive implementations for lowRISC Ibex on Xilinx UltraScale+.
// Avoids gated clock latches and keeps a single global clock domain (ap_clk).

module prim_buf #(
  parameter int Width = 1
) (
  input  logic [Width-1:0] in_i,
  output logic [Width-1:0] out_o
);
  assign out_o = in_i;
endmodule

module prim_and2 #(
  parameter int Width = 1
) (
  input  logic [Width-1:0] in0_i,
  input  logic [Width-1:0] in1_i,
  output logic [Width-1:0] out_o
);
  assign out_o = in0_i & in1_i;
endmodule

module prim_flop #(
  parameter int               Width      = 1,
  parameter logic [Width-1:0] ResetValue = 0
) (
  input  logic             clk_i,
  input  logic             rst_ni,
  input  logic [Width-1:0] d_i,
  output logic [Width-1:0] q_o
);
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) q_o <= ResetValue;
    else         q_o <= d_i;
  end
endmodule

module prim_clock_gating #(
  parameter bit NoFpgaGate    = 1'b1,
  parameter bit FpgaBufGlobal = 1'b1
) (
  input  logic clk_i,
  input  logic en_i,
  input  logic test_en_i,
  output logic clk_o
);
  // Single global clock tree on FPGA: avoid inferred latch clock gates.
  logic unused_en;
  assign unused_en = en_i | test_en_i;
  assign clk_o     = clk_i;
endmodule

module prim_clock_mux2 #(
  parameter bit NoFpgaBufG = 1'b0
) (
  input  logic clk0_i,
  input  logic clk1_i,
  input  logic sel_i,
  output logic clk_o
);
  assign clk_o = sel_i ? clk1_i : clk0_i;
endmodule

module prim_ram_1p import prim_ram_1p_pkg::*; #(
  parameter  int Width           = 32,
  parameter  int Depth           = 128,
  parameter  int DataBitsPerMask = 1,
  parameter      MemInitFile     = "",
  localparam int Aw              = $clog2(Depth)
) (
  input  logic             clk_i,
  input  logic             req_i,
  input  logic             write_i,
  input  logic [Aw-1:0]    addr_i,
  input  logic [Width-1:0] wdata_i,
  input  logic [Width-1:0] wmask_i,
  output logic [Width-1:0] rdata_o,
  input  ram_1p_cfg_t      cfg_i
);
  logic [Width-1:0] mem [Depth];
  logic unused_cfg;
  assign unused_cfg = ^cfg_i;
  always_ff @(posedge clk_i) begin
    if (req_i) begin
      if (write_i) begin
        for (int b = 0; b < Width; b++) begin
          if (wmask_i[b]) mem[addr_i][b] <= wdata_i[b];
        end
      end else begin
        rdata_o <= mem[addr_i];
      end
    end
  end
endmodule

module prim_ram_1p_scr import prim_ram_1p_pkg::*; #(
  parameter  int Depth               = 128,
  parameter  int Width               = 32,
  parameter  int DataBitsPerMask     = 8,
  parameter  bit EnableParity        = 0,
  parameter  int NumPrinceRoundsHalf = 2,
  parameter  int NumDiffRounds       = 0,
  parameter  int DiffWidth           = DataBitsPerMask,
  parameter  int NumAddrScrRounds    = 0,
  parameter  bit ReplicateKeyStream  = 1'b0,
  localparam int AddrWidth           = prim_util_pkg::vbits(Depth),
  localparam int NumParScr           = (ReplicateKeyStream) ? 1 : (Width + 63) / 64,
  localparam int DataKeyWidth        = 128,
  localparam int NonceWidth          = 64 * NumParScr
) (
  input  logic                    clk_i,
  input  logic                    rst_ni,
  input  logic                    key_valid_i,
  input  logic [DataKeyWidth-1:0] key_i,
  input  logic [NonceWidth-1:0]   nonce_i,
  input  logic                    req_i,
  output logic                    gnt_o,
  input  logic                    write_i,
  input  logic [AddrWidth-1:0]    addr_i,
  input  logic [Width-1:0]        wdata_i,
  input  logic [Width-1:0]        wmask_i,
  input  logic                    intg_error_i,
  output logic [Width-1:0]        rdata_o,
  output logic                    rvalid_o,
  output logic [1:0]              rerror_o,
  output logic [31:0]             raddr_o,
  input  ram_1p_cfg_t             cfg_i,
  output logic                    wr_collision_o,
  output logic                    write_pending_o,
  output logic                    alert_o
);
  // Plain unscrambled synchronous RAM for FPGA (ICache=0 leaves this unused).
  logic [Width-1:0] mem [Depth];
  logic unused;
  assign unused = key_valid_i ^ (^key_i) ^ (^nonce_i) ^ intg_error_i ^ (^cfg_i);
  assign gnt_o           = req_i;
  assign rerror_o        = 2'b00;
  assign wr_collision_o  = 1'b0;
  assign write_pending_o = 1'b0;
  assign alert_o         = 1'b0;
  always_ff @(posedge clk_i or negedge rst_ni) begin
    if (!rst_ni) begin
      rvalid_o <= 1'b0;
      raddr_o  <= 32'd0;
    end else begin
      rvalid_o <= req_i && !write_i;
      raddr_o  <= {{(32-AddrWidth){1'b0}}, addr_i};
    end
  end
  always_ff @(posedge clk_i) begin
    if (req_i && write_i) begin
      for (int b = 0; b < Width; b++) begin
        if (wmask_i[b]) mem[addr_i][b] <= wdata_i[b];
      end
    end else if (req_i) begin
      rdata_o <= mem[addr_i];
    end
  end
endmodule
