`timescale 1ns/1ps
module fp_mac_kernel #(parameter integer F=64, ROWS=(F==64?8:5), COLS=(F==64?17:9), SRAM_WORDS=4096)(
 input logic  ap_clk,
 input logic  ap_rst_n,
 output logic [63:0] m_axi_gmem_araddr,
 output logic [7:0] m_axi_gmem_arlen,
 output logic [2:0] m_axi_gmem_arsize,
 output logic [1:0] m_axi_gmem_arburst,
 output logic  m_axi_gmem_arvalid,
 input logic  m_axi_gmem_arready,
 input logic [511:0] m_axi_gmem_rdata,
 input logic [1:0] m_axi_gmem_rresp,
 input logic  m_axi_gmem_rlast,
 input logic  m_axi_gmem_rvalid,
 output logic  m_axi_gmem_rready,
 output logic [63:0] m_axi_gmem_b_araddr,
 output logic [7:0] m_axi_gmem_b_arlen,
 output logic [2:0] m_axi_gmem_b_arsize,
 output logic [1:0] m_axi_gmem_b_arburst,
 output logic  m_axi_gmem_b_arvalid,
 input logic  m_axi_gmem_b_arready,
 input logic [511:0] m_axi_gmem_b_rdata,
 input logic [1:0] m_axi_gmem_b_rresp,
 input logic  m_axi_gmem_b_rlast,
 input logic  m_axi_gmem_b_rvalid,
 output logic  m_axi_gmem_b_rready,
 output logic [63:0] m_axi_out_awaddr,
 output logic [7:0] m_axi_out_awlen,
 output logic [2:0] m_axi_out_awsize,
 output logic [1:0] m_axi_out_awburst,
 output logic  m_axi_out_awvalid,
 input logic  m_axi_out_awready,
 output logic [511:0] m_axi_out_wdata,
 output logic [63:0] m_axi_out_wstrb,
 output logic  m_axi_out_wlast,
 output logic  m_axi_out_wvalid,
 input logic  m_axi_out_wready,
 input logic [1:0] m_axi_out_bresp,
 input logic  m_axi_out_bvalid,
 output logic  m_axi_out_bready,
 input logic [7:0] s_axi_control_awaddr,
 input logic  s_axi_control_awvalid,
 output logic  s_axi_control_awready,
 input logic [31:0] s_axi_control_wdata,
 input logic [3:0] s_axi_control_wstrb,
 input logic  s_axi_control_wvalid,
 output logic  s_axi_control_wready,
 output logic [1:0] s_axi_control_bresp,
 output logic  s_axi_control_bvalid,
 input logic  s_axi_control_bready,
 input logic [7:0] s_axi_control_araddr,
 input logic  s_axi_control_arvalid,
 output logic  s_axi_control_arready,
 output logic [31:0] s_axi_control_rdata,
 output logic [1:0] s_axi_control_rresp,
 output logic  s_axi_control_rvalid,
 input logic  s_axi_control_rready
);
  localparam int SRAM_AW = $clog2(SRAM_WORDS);

  wire clk = ap_clk;
  logic reset;
  always_ff @(posedge clk) reset <= !ap_rst_n;

  logic running, array_rst;
  logic [15:0] depth;

  // Host Bridge <-> Ibex Subsystem signals
  logic               cpu_run, cpu_sleep, host_job_irq, host_sw_irq, accel_irq;
  logic [31:0]        cpu_boot_addr;
  logic               host_sram_req, host_sram_we;
  logic [3:0]         host_sram_be;
  logic [SRAM_AW-1:0] host_sram_addr;
  logic [31:0]        host_sram_wdata, host_sram_rdata;

  // Ibex OBI bus -> Host Bridge (0x1000_0000)
  logic        bridge_req, bridge_we, bridge_gnt, bridge_rvalid;
  logic [3:0]  bridge_be;
  logic [11:0] bridge_addr;
  logic [31:0] bridge_wdata, bridge_rdata;

  // Ibex OBI bus -> FP Accel DMA/MMIO (0x2000_0000)
  logic        accel_req, accel_we, accel_gnt, accel_rvalid;
  logic [3:0]  accel_be;
  logic [11:0] accel_addr;
  logic [31:0] accel_wdata, accel_rdata;

  // FP Accel DMA/MMIO <-> fp_mac_array streams
  logic [511:0] arr_a_data, arr_b_data, arr_c_data;
  logic         arr_a_valid, arr_a_ready;
  logic         arr_b_valid, arr_b_ready;
  logic         arr_c_valid, arr_c_last, arr_c_ready;

  // 1. Host AXI4-Lite Control Bridge & Firmware Loader
  fp_host_bridge #(
    .F          (F),
    .ROWS       (ROWS),
    .COLS       (COLS),
    .SRAM_WORDS (SRAM_WORDS)
  ) u_host_bridge (
    .clk              (clk),
    .rst              (reset),
    .s_axi_awaddr     (s_axi_control_awaddr),
    .s_axi_awvalid    (s_axi_control_awvalid),
    .s_axi_awready    (s_axi_control_awready),
    .s_axi_wdata      (s_axi_control_wdata),
    .s_axi_wstrb      (s_axi_control_wstrb),
    .s_axi_wvalid     (s_axi_control_wvalid),
    .s_axi_wready     (s_axi_control_wready),
    .s_axi_bresp      (s_axi_control_bresp),
    .s_axi_bvalid     (s_axi_control_bvalid),
    .s_axi_bready     (s_axi_control_bready),
    .s_axi_araddr     (s_axi_control_araddr),
    .s_axi_arvalid    (s_axi_control_arvalid),
    .s_axi_arready    (s_axi_control_arready),
    .s_axi_rdata      (s_axi_control_rdata),
    .s_axi_rresp      (s_axi_control_rresp),
    .s_axi_rvalid     (s_axi_control_rvalid),
    .s_axi_rready     (s_axi_control_rready),
    .cpu_req_i        (bridge_req),
    .cpu_we_i         (bridge_we),
    .cpu_be_i         (bridge_be),
    .cpu_addr_i       (bridge_addr),
    .cpu_wdata_i      (bridge_wdata),
    .cpu_gnt_o        (bridge_gnt),
    .cpu_rvalid_o     (bridge_rvalid),
    .cpu_rdata_o      (bridge_rdata),
    .host_sram_req_o  (host_sram_req),
    .host_sram_we_o   (host_sram_we),
    .host_sram_be_o   (host_sram_be),
    .host_sram_addr_o (host_sram_addr),
    .host_sram_wdata_o(host_sram_wdata),
    .host_sram_rdata_i(host_sram_rdata),
    .cpu_run_o        (cpu_run),
    .cpu_boot_addr_o  (cpu_boot_addr),
    .cpu_sleep_i      (cpu_sleep),
    .host_job_irq_o   (host_job_irq),
    .host_sw_irq_o    (host_sw_irq)
  );

  // 2. Embedded lowRISC Ibex RISC-V CPU Subsystem (0 DSP48E2s)
  fp_ibex_subsystem #(
    .SRAM_WORDS (SRAM_WORDS)
  ) u_ibex_subsys (
    .clk              (clk),
    .rst              (reset),
    .cpu_run_i        (cpu_run),
    .boot_addr_i      (cpu_boot_addr),
    .hart_id_i        (32'd0),
    .irq_sw_i         (host_sw_irq),
    .irq_host_job_i   (host_job_irq),
    .irq_accel_i      (accel_irq),
    .core_sleep_o     (cpu_sleep),
    .host_sram_req_i  (host_sram_req),
    .host_sram_we_i   (host_sram_we),
    .host_sram_be_i   (host_sram_be),
    .host_sram_addr_i (host_sram_addr),
    .host_sram_wdata_i(host_sram_wdata),
    .host_sram_rdata_o(host_sram_rdata),
    .bridge_req_o     (bridge_req),
    .bridge_we_o      (bridge_we),
    .bridge_be_o      (bridge_be),
    .bridge_addr_o    (bridge_addr),
    .bridge_wdata_o   (bridge_wdata),
    .bridge_gnt_i     (bridge_gnt),
    .bridge_rvalid_i  (bridge_rvalid),
    .bridge_rdata_i   (bridge_rdata),
    .accel_req_o      (accel_req),
    .accel_we_o       (accel_we),
    .accel_be_o       (accel_be),
    .accel_addr_o     (accel_addr),
    .accel_wdata_o    (accel_wdata),
    .accel_gnt_i      (accel_gnt),
    .accel_rvalid_i   (accel_rvalid),
    .accel_rdata_i    (accel_rdata)
  );

  // 3. Ibex-Controlled FP64/FP128 512-bit AXI4 DMA & Direct MMIO Controller
  fp_accel_dma #(
    .F    (F),
    .ROWS (ROWS),
    .COLS (COLS)
  ) u_accel_dma (
    .clk               (clk),
    .rst               (reset),
    .cpu_req_i         (accel_req),
    .cpu_we_i          (accel_we),
    .cpu_be_i          (accel_be),
    .cpu_addr_i        (accel_addr),
    .cpu_wdata_i       (accel_wdata),
    .cpu_gnt_o         (accel_gnt),
    .cpu_rvalid_o      (accel_rvalid),
    .cpu_rdata_o       (accel_rdata),
    .accel_irq_o       (accel_irq),
    .running_o         (running),
    .array_rst_o       (array_rst),
    .k_depth_o         (depth),
    .m_axi_gmem_araddr (m_axi_gmem_araddr),
    .m_axi_gmem_arlen  (m_axi_gmem_arlen),
    .m_axi_gmem_arsize (m_axi_gmem_arsize),
    .m_axi_gmem_arburst(m_axi_gmem_arburst),
    .m_axi_gmem_arvalid(m_axi_gmem_arvalid),
    .m_axi_gmem_arready(m_axi_gmem_arready),
    .m_axi_gmem_rdata  (m_axi_gmem_rdata),
    .m_axi_gmem_rresp  (m_axi_gmem_rresp),
    .m_axi_gmem_rlast  (m_axi_gmem_rlast),
    .m_axi_gmem_rvalid (m_axi_gmem_rvalid),
    .m_axi_gmem_rready (m_axi_gmem_rready),
    .m_axi_gmem_b_araddr (m_axi_gmem_b_araddr),
    .m_axi_gmem_b_arlen  (m_axi_gmem_b_arlen),
    .m_axi_gmem_b_arsize (m_axi_gmem_b_arsize),
    .m_axi_gmem_b_arburst(m_axi_gmem_b_arburst),
    .m_axi_gmem_b_arvalid(m_axi_gmem_b_arvalid),
    .m_axi_gmem_b_arready(m_axi_gmem_b_arready),
    .m_axi_gmem_b_rdata  (m_axi_gmem_b_rdata),
    .m_axi_gmem_b_rresp  (m_axi_gmem_b_rresp),
    .m_axi_gmem_b_rlast  (m_axi_gmem_b_rlast),
    .m_axi_gmem_b_rvalid (m_axi_gmem_b_rvalid),
    .m_axi_gmem_b_rready (m_axi_gmem_b_rready),
    .m_axi_out_awaddr  (m_axi_out_awaddr),
    .m_axi_out_awlen   (m_axi_out_awlen),
    .m_axi_out_awsize  (m_axi_out_awsize),
    .m_axi_out_awburst (m_axi_out_awburst),
    .m_axi_out_awvalid (m_axi_out_awvalid),
    .m_axi_out_awready (m_axi_out_awready),
    .m_axi_out_wdata   (m_axi_out_wdata),
    .m_axi_out_wstrb   (m_axi_out_wstrb),
    .m_axi_out_wlast   (m_axi_out_wlast),
    .m_axi_out_wvalid  (m_axi_out_wvalid),
    .m_axi_out_wready  (m_axi_out_wready),
    .m_axi_out_bresp   (m_axi_out_bresp),
    .m_axi_out_bvalid  (m_axi_out_bvalid),
    .m_axi_out_bready  (m_axi_out_bready),
    .arr_a_data_o      (arr_a_data),
    .arr_a_valid_o     (arr_a_valid),
    .arr_a_ready_i     (arr_a_ready),
    .arr_b_data_o      (arr_b_data),
    .arr_b_valid_o     (arr_b_valid),
    .arr_b_ready_i     (arr_b_ready),
    .arr_c_data_i      (arr_c_data),
    .arr_c_valid_i     (arr_c_valid),
    .arr_c_last_i      (arr_c_last),
    .arr_c_ready_o     (arr_c_ready)
  );

  // 4. Native FP64/FP128 MAC Array (unchanged datapath)
  fp_mac_array #(F, ROWS, COLS) array (
    clk, array_rst, depth,
    arr_a_data, arr_b_data, arr_a_valid, arr_b_valid,
    arr_a_ready, arr_b_ready,
    arr_c_data, arr_c_valid, arr_c_last, arr_c_ready
  );
endmodule
