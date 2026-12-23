`timescale 1ns/1ps
// Embedded lowRISC Ibex RISC-V CPU subsystem for fp_mac_baseline.
// Uses RV32MNone (RV32I, 0 DSP48E2 slices) + RegFileFPGA + 1-cycle registered
// instruction/data OBI request stages to close 200 MHz cleanly while keeping the
// baseline's exact FP64 (2,176) and FP128 (2,205) DSP budgets untouched.
module fp_ibex_subsystem #(
  parameter int SRAM_WORDS = 4096,
  localparam int SRAM_AW   = $clog2(SRAM_WORDS)
)(
  input  logic               clk,
  input  logic               rst,
  input  logic               cpu_run_i,
  input  logic [31:0]        boot_addr_i,
  input  logic [31:0]        hart_id_i,

  // Interrupts from Host Bridge & FP MAC Accelerator
  input  logic               irq_sw_i,
  input  logic               irq_host_job_i,
  input  logic               irq_accel_i,
  output logic               core_sleep_o,

  // Host SRAM loader port (Port B0 of local SRAM)
  input  logic               host_sram_req_i,
  input  logic               host_sram_we_i,
  input  logic [3:0]         host_sram_be_i,
  input  logic [SRAM_AW-1:0] host_sram_addr_i,
  input  logic [31:0]        host_sram_wdata_i,
  output logic [31:0]        host_sram_rdata_o,

  // OBI master port -> Host Bridge (0x1000_0000 .. 0x1000_0FFF)
  output logic               bridge_req_o,
  output logic               bridge_we_o,
  output logic [3:0]         bridge_be_o,
  output logic [11:0]        bridge_addr_o,
  output logic [31:0]        bridge_wdata_o,
  input  logic               bridge_gnt_i,
  input  logic               bridge_rvalid_i,
  input  logic [31:0]        bridge_rdata_i,

  // OBI master port -> FP MAC Accelerator MMIO (0x2000_0000 .. 0x2000_0FFF)
  output logic               accel_req_o,
  output logic               accel_we_o,
  output logic [3:0]         accel_be_o,
  output logic [11:0]        accel_addr_o,
  output logic [31:0]        accel_wdata_o,
  input  logic               accel_gnt_i,
  input  logic               accel_rvalid_i,
  input  logic [31:0]        accel_rdata_i
);
  import ibex_pkg::*;

  wire cpu_rst   = rst || !cpu_run_i;
  wire cpu_rst_n = !cpu_rst;

  // Ibex instruction bus (1-cycle registered request stage to break
  // IF/branch -> BRAM ADDR critical path; Port A never stalls so throughput
  // remains 1 instruction/cycle with prefetch_buffer NUM_REQS=2).
  logic               instr_req, instr_gnt, instr_rvalid, instr_err_q;
  logic [31:0]        instr_addr, instr_rdata;
  wire                instr_oob = (instr_addr[31:2] >= 30'(SRAM_WORDS));
  logic               instr_req_q, instr_oob_q;
  logic [SRAM_AW-1:0] instr_addr_q;

  assign instr_gnt = 1'b1;

  always_ff @(posedge clk) begin
    if (cpu_rst) begin
      instr_req_q  <= 1'b0;
      instr_oob_q  <= 1'b0;
      instr_addr_q <= '0;
      instr_err_q  <= 1'b0;
    end else begin
      instr_req_q <= instr_req;
      if (instr_req) begin
        instr_oob_q  <= instr_oob;
        instr_addr_q <= instr_addr[SRAM_AW+1:2];
      end
      instr_err_q <= instr_req_q && instr_oob_q;
    end
  end

  // Ibex data bus
  logic        data_req, data_gnt, data_rvalid, data_we, data_err;
  logic [3:0]  data_be;
  logic [31:0] data_addr, data_wdata, data_rdata;

  // Local SRAM Port B1 (Ibex data bus)
  logic               sram_cpu_req, sram_cpu_we, sram_cpu_gnt, sram_cpu_rvalid;
  logic [3:0]         sram_cpu_be;
  logic [SRAM_AW-1:0] sram_cpu_addr;
  logic [31:0]        sram_cpu_wdata, sram_cpu_rdata;

  fp_ibex_sram #(.WORDS(SRAM_WORDS)) u_sram (
    .clk           (clk),
    .rst           (rst),
    .cpu_rst       (cpu_rst),
    .instr_req_i   (instr_req_q),
    .instr_addr_i  (instr_addr_q),
    .instr_gnt_o   (),
    .instr_rvalid_o(instr_rvalid),
    .instr_rdata_o (instr_rdata),
    .host_req_i    (host_sram_req_i),
    .host_we_i     (host_sram_we_i),
    .host_be_i     (host_sram_be_i),
    .host_addr_i   (host_sram_addr_i),
    .host_wdata_i  (host_sram_wdata_i),
    .host_rdata_o  (host_sram_rdata_o),
    .cpu_req_i     (sram_cpu_req),
    .cpu_we_i      (sram_cpu_we),
    .cpu_be_i      (sram_cpu_be),
    .cpu_addr_i    (sram_cpu_addr),
    .cpu_wdata_i   (sram_cpu_wdata),
    .cpu_gnt_o     (sram_cpu_gnt),
    .cpu_rvalid_o  (sram_cpu_rvalid),
    .cpu_rdata_o   (sram_cpu_rdata)
  );

  fp_ibex_bus #(.SRAM_WORDS(SRAM_WORDS)) u_bus (
    .clk           (clk),
    .rst           (cpu_rst),
    .cpu_req_i     (data_req),
    .cpu_we_i      (data_we),
    .cpu_be_i      (data_be),
    .cpu_addr_i    (data_addr),
    .cpu_wdata_i   (data_wdata),
    .cpu_gnt_o     (data_gnt),
    .cpu_rvalid_o  (data_rvalid),
    .cpu_rdata_o   (data_rdata),
    .cpu_err_o     (data_err),
    .sram_req_o    (sram_cpu_req),
    .sram_we_o     (sram_cpu_we),
    .sram_be_o     (sram_cpu_be),
    .sram_addr_o   (sram_cpu_addr),
    .sram_wdata_o  (sram_cpu_wdata),
    .sram_gnt_i    (sram_cpu_gnt),
    .sram_rvalid_i (sram_cpu_rvalid),
    .sram_rdata_i  (sram_cpu_rdata),
    .bridge_req_o  (bridge_req_o),
    .bridge_we_o   (bridge_we_o),
    .bridge_be_o   (bridge_be_o),
    .bridge_addr_o (bridge_addr_o),
    .bridge_wdata_o(bridge_wdata_o),
    .bridge_gnt_i  (bridge_gnt_i),
    .bridge_rvalid_i(bridge_rvalid_i),
    .bridge_rdata_i(bridge_rdata_i),
    .accel_req_o   (accel_req_o),
    .accel_we_o    (accel_we_o),
    .accel_be_o    (accel_be_o),
    .accel_addr_o  (accel_addr_o),
    .accel_wdata_o (accel_wdata_o),
    .accel_gnt_i   (accel_gnt_i),
    .accel_rvalid_i(accel_rvalid_i),
    .accel_rdata_i (accel_rdata_i)
  );

  // lowRISC Ibex RV32I core (RV32MNone uses 0 DSP48E2 slices and closes 200 MHz cleanly)
  ibex_top #(
    .PMPEnable       (1'b0),
    .MHPMCounterNum  (0),
    .RV32E           (1'b0),
    .RV32M           (RV32MNone),
    .RV32B           (RV32BNone),
    .RegFile         (RegFileFPGA),
    .BranchTargetALU (1'b1),
    .WritebackStage  (1'b0),
    .ICache          (1'b0),
    .ICacheECC       (1'b0),
    .BranchPredictor (1'b0),
    .DbgTriggerEn    (1'b0),
    .SecureIbex      (1'b0),
    .ICacheScramble  (1'b0)
  ) u_ibex_core (
    .clk_i                  (clk),
    .rst_ni                 (cpu_rst_n),
    .test_en_i              (1'b1),
    .ram_cfg_i              ('0),
    .hart_id_i              (hart_id_i),
    .boot_addr_i            (boot_addr_i),

    .instr_req_o            (instr_req),
    .instr_gnt_i            (instr_gnt),
    .instr_rvalid_i         (instr_rvalid),
    .instr_addr_o           (instr_addr),
    .instr_rdata_i          (instr_rdata),
    .instr_rdata_intg_i     (7'd0),
    .instr_err_i            (instr_err_q),

    .data_req_o             (data_req),
    .data_gnt_i             (data_gnt),
    .data_rvalid_i          (data_rvalid),
    .data_we_o              (data_we),
    .data_be_o              (data_be),
    .data_addr_o            (data_addr),
    .data_wdata_o           (data_wdata),
    .data_wdata_intg_o      (),
    .data_rdata_i           (data_rdata),
    .data_rdata_intg_i      (7'd0),
    .data_err_i             (data_err),

    .irq_software_i         (irq_sw_i),
    .irq_timer_i            (1'b0),
    .irq_external_i         (irq_host_job_i || irq_accel_i),
    .irq_fast_i             ({13'd0, irq_accel_i, irq_host_job_i}),
    .irq_nm_i               (1'b0),

    .scramble_key_valid_i   (1'b0),
    .scramble_key_i         ('0),
    .scramble_nonce_i       ('0),
    .scramble_req_o         (),

    .debug_req_i            (1'b0),
    .crash_dump_o           (),
    .double_fault_seen_o    (),

    .fetch_enable_i         (cpu_run_i ? IbexMuBiOn : IbexMuBiOff),
    .alert_minor_o          (),
    .alert_major_internal_o (),
    .alert_major_bus_o      (),
    .core_sleep_o           (core_sleep_o),
    .scan_rst_ni            (1'b1)
  );
endmodule
