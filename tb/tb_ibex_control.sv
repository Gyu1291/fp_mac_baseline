`timescale 1ns/1ps
// End-to-end testbench verifying Ibex RISC-V software control of fp_mac_kernel
// for both FP64 (F=64) and FP128 (F=128):
//   1. Boot default resident RV32IM firmware and query capabilities/heartbeat
//   2. Direct software-driven MMIO FP64/FP128 FMA dot product (zero HBM DMA)
//   3. Runtime firmware upload over s_axi_control (CPU halt, SRAM load/readback, reboot)
//   4. Custom uploaded RV32IM firmware computing K=3 dot product (7.0 * x) via MMIO
module tb_ibex_control #(parameter integer F=64, R=2, C=3);
  localparam int CUSTOM_MAX_WORDS = 1024;

  logic         ap_clk;
  logic         ap_rst_n;
  wire [63:0]   m_axi_gmem_araddr, m_axi_gmem_b_araddr, m_axi_out_awaddr;
  wire [7:0]    m_axi_gmem_arlen,  m_axi_gmem_b_arlen,  m_axi_out_awlen;
  wire [2:0]    m_axi_gmem_arsize, m_axi_gmem_b_arsize, m_axi_out_awsize;
  wire [1:0]    m_axi_gmem_arburst,m_axi_gmem_b_arburst,m_axi_out_awburst;
  wire          m_axi_gmem_arvalid,m_axi_gmem_b_arvalid,m_axi_out_awvalid;
  wire          m_axi_gmem_rready, m_axi_gmem_b_rready, m_axi_out_wvalid, m_axi_out_wlast, m_axi_out_bready;
  wire [511:0]  m_axi_out_wdata;
  wire [63:0]   m_axi_out_wstrb;

  logic [7:0]   s_axi_control_awaddr, s_axi_control_araddr;
  logic         s_axi_control_awvalid;
  wire          s_axi_control_awready;
  logic [31:0]  s_axi_control_wdata;
  wire [31:0]   s_axi_control_rdata;
  logic [3:0]   s_axi_control_wstrb;
  logic         s_axi_control_wvalid;
  wire          s_axi_control_wready;
  wire [1:0]    s_axi_control_bresp, s_axi_control_rresp;
  wire          s_axi_control_bvalid, s_axi_control_arready, s_axi_control_rvalid;
  logic         s_axi_control_bready, s_axi_control_arvalid, s_axi_control_rready;

  fp_mac_kernel #(.F(F), .ROWS(R), .COLS(C)) dut (
    .ap_clk, .ap_rst_n,
    .m_axi_gmem_araddr, .m_axi_gmem_arlen, .m_axi_gmem_arsize, .m_axi_gmem_arburst,
    .m_axi_gmem_arvalid, .m_axi_gmem_arready(1'b0),
    .m_axi_gmem_rdata(512'd0), .m_axi_gmem_rresp(2'd0), .m_axi_gmem_rlast(1'b0),
    .m_axi_gmem_rvalid(1'b0), .m_axi_gmem_rready,
    .m_axi_gmem_b_araddr, .m_axi_gmem_b_arlen, .m_axi_gmem_b_arsize, .m_axi_gmem_b_arburst,
    .m_axi_gmem_b_arvalid, .m_axi_gmem_b_arready(1'b0),
    .m_axi_gmem_b_rdata(512'd0), .m_axi_gmem_b_rresp(2'd0), .m_axi_gmem_b_rlast(1'b0),
    .m_axi_gmem_b_rvalid(1'b0), .m_axi_gmem_b_rready,
    .m_axi_out_awaddr, .m_axi_out_awlen, .m_axi_out_awsize, .m_axi_out_awburst,
    .m_axi_out_awvalid, .m_axi_out_awready(1'b0),
    .m_axi_out_wdata, .m_axi_out_wstrb, .m_axi_out_wlast, .m_axi_out_wvalid, .m_axi_out_wready(1'b0),
    .m_axi_out_bresp(2'd0), .m_axi_out_bvalid(1'b0), .m_axi_out_bready,
    .s_axi_control_awaddr, .s_axi_control_awvalid, .s_axi_control_awready,
    .s_axi_control_wdata, .s_axi_control_wstrb, .s_axi_control_wvalid, .s_axi_control_wready,
    .s_axi_control_bresp, .s_axi_control_bvalid, .s_axi_control_bready,
    .s_axi_control_araddr, .s_axi_control_arvalid, .s_axi_control_arready,
    .s_axi_control_rdata, .s_axi_control_rresp, .s_axi_control_rvalid, .s_axi_control_rready
  );

  initial ap_clk = 1'b0;
  always #2 ap_clk = ~ap_clk;

  initial begin
    #20000000;
    $fatal(1, "tb_ibex_control (FP%0d) watchdog timeout", F);
  end

  task automatic axil_write(input [7:0] addr, input [31:0] data);
    fork
      begin
        @(negedge ap_clk);
        s_axi_control_awaddr  = addr;
        s_axi_control_awvalid = 1'b1;
        do @(posedge ap_clk); while (!s_axi_control_awready);
        @(negedge ap_clk);
        s_axi_control_awvalid = 1'b0;
      end
      begin
        @(negedge ap_clk);
        s_axi_control_wdata  = data;
        s_axi_control_wstrb  = 4'hF;
        s_axi_control_wvalid = 1'b1;
        do @(posedge ap_clk); while (!s_axi_control_wready);
        @(negedge ap_clk);
        s_axi_control_wvalid = 1'b0;
      end
    join
    do @(posedge ap_clk); while (!s_axi_control_bvalid);
    @(negedge ap_clk);
  endtask

  task automatic axil_read(input [7:0] addr, output [31:0] data);
    @(negedge ap_clk);
    s_axi_control_araddr  = addr;
    s_axi_control_arvalid = 1'b1;
    do @(posedge ap_clk); while (!s_axi_control_arready);
    @(negedge ap_clk);
    s_axi_control_arvalid = 1'b0;
    do @(posedge ap_clk); while (!s_axi_control_rvalid);
    data = s_axi_control_rdata;
    @(negedge ap_clk);
  endtask

  task automatic await_done;
    logic [31:0] st;
    st = 32'd0;
    while (!st[1]) begin
      repeat (20) @(negedge ap_clk);
      axil_read(8'h00, st);
    end
  endtask

  task automatic await_fw_ready(input [15:0] expected_ver);
    logic [31:0] st;
    int guard;
    st    = 32'd0;
    guard = 0;
    while (!(st[1] && st[31:16] == expected_ver)) begin
      repeat (10) @(negedge ap_clk);
      axil_read(8'h80, st);
      guard++;
      if (guard > 2000) $fatal(1, "Timeout waiting for Ibex firmware v%h (CPU_CTRL=%h)", expected_ver, st);
    end
  endtask

  logic [31:0] custom_fw [0:CUSTOM_MAX_WORDS-1];
  integer custom_words;
  string custom_hex_path;

  initial begin
    logic [31:0] r0, r1, r2, r3, st, cyc, rd_back;
    logic [63:0] fp64_got;
    logic [127:0] fp128_got;
    int fd, scan_rc;
    logic [31:0] tmp_word;

    ap_rst_n              = 1'b0;
    s_axi_control_awvalid = 1'b0;
    s_axi_control_wvalid  = 1'b0;
    s_axi_control_bready  = 1'b1;
    s_axi_control_arvalid = 1'b0;
    s_axi_control_rready  = 1'b1;
    repeat (20) @(negedge ap_clk);
    ap_rst_n = 1'b1;

    // 1. Default firmware boot check
    await_fw_ready(16'h0100);
    axil_read(8'h80, st);
    if (!st[4]) $fatal(1, "Expected ibex_present bit set in CPU_CTRL (%h)", st);
    $display("PASS FP%0d Ibex boot: default firmware v%04x ready (CPU_CTRL=%h)", F, st[31:16], st);

    // 2. FW_CMD=2 ping / capabilities
    axil_write(8'h90, 32'd2);
    axil_write(8'h00, 32'd1);
    await_done();
    axil_read(8'ha4, st);
    axil_read(8'ha8, r0);
    axil_read(8'hb0, r2);
    if (st !== 32'd0 || r0 !== {8'd1, 8'(F), 8'(R), 8'(C)} || r2 !== 32'h46504D42)
      $fatal(1, "Ping failed: status=%h cap=%h magic=%h", st, r0, r2);
    $display("PASS FP%0d Ibex FW_CMD=2 ping: cap=%h magic=%h", F, r0, r2);

    // 3. Direct software-driven MMIO FMA dot product (FW_CMD=1)
    axil_write(8'h90, 32'd1);
    if (F == 64) begin
      // a0 = 3.5 (0x400c_0000_0000_0000), b0 = 4.0 (0x4010_0000_0000_0000)
      // a1 = 2.0, b1 = 3.0 -> 3.5*4.0 + 2.0*3.0 = 20.0 (0x4034_0000_0000_0000)
      axil_write(8'h94, 32'h0000_0000);
      axil_write(8'h98, 32'h400c_0000);
      axil_write(8'h9c, 32'h0000_0000);
      axil_write(8'ha0, 32'h4010_0000);
    end else begin
      // a0 = 10.5 (0x4002_5000_0000_0000_0000_0000_0000_0000), b0 = 2.0
      // a1 = 1.0, b1 = 3.0 -> 2.0*10.5 + 3.0 = 24.0 (0x4003_8000_0000_0000_0000_0000_0000_0000)
      axil_write(8'h94, 32'h0000_0000);
      axil_write(8'h98, 32'h0000_0000);
      axil_write(8'h9c, 32'h0000_0000);
      axil_write(8'ha0, 32'h4002_5000);
    end
    axil_write(8'h00, 32'd1);
    await_done();
    axil_read(8'h48, st); if (st !== 32'd0) $fatal(1, "MMIO FMA2 status=%h", st);
    axil_read(8'ha8, r0); axil_read(8'hac, r1); axil_read(8'hb0, r2); axil_read(8'hb4, r3);
    axil_read(8'hb8, cyc);
    if (F == 64) begin
      fp64_got = {r1, r0};
      if (fp64_got !== 64'h4034_0000_0000_0000)
        $fatal(1, "MMIO FP64 mismatch: got=%016h wanted=4034000000000000", fp64_got);
      $display("PASS FP64 Ibex direct MMIO FMA (3.5*4.0 + 2.0*3.0 = 20.0): %016h in %0d cycles", fp64_got, cyc);
    end else begin
      fp128_got = {r3, r2, r1, r0};
      if (fp128_got !== 128'h4003_8000_0000_0000_0000_0000_0000_0000)
        $fatal(1, "MMIO FP128 mismatch: got=%032h wanted=40038000000000000000000000000000", fp128_got);
      $display("PASS FP128 Ibex direct MMIO FMA (2.0*10.5 + 3.0 = 24.0): %032h in %0d cycles", fp128_got, cyc);
    end

    // 4. Runtime firmware upload over s_axi_control -> custom_demo_fw (K=3: 7.0 * x)
    if (!$value$plusargs("CUSTOM_FW=%s", custom_hex_path)) begin
      custom_hex_path = "../../build/fw/custom_demo_fw.hex";
    end
    fd = $fopen(custom_hex_path, "r");
    if (fd == 0) $fatal(1, "Failed to open custom firmware hex: %s", custom_hex_path);
    custom_words = 0;
    while (!$feof(fd)) begin
      scan_rc = $fscanf(fd, "%h\n", tmp_word);
      if (scan_rc == 1) begin
        custom_fw[custom_words] = tmp_word;
        custom_words++;
      end
    end
    $fclose(fd);

    axil_write(8'h80, 32'd0); // halt CPU
    axil_write(8'h88, 32'd0);
    for (int i = 0; i < custom_words; i++) axil_write(8'h8c, custom_fw[i]);

    // Verify SRAM readback
    axil_write(8'h88, 32'd0);
    for (int i = 0; i < 4; i++) begin
      axil_read(8'h8c, rd_back);
      if (rd_back !== custom_fw[i])
        $fatal(1, "SRAM readback mismatch word %0d: got=%08h wanted=%08h", i, rd_back, custom_fw[i]);
    end

    axil_write(8'h80, 32'd1); // reboot CPU with custom firmware
    await_fw_ready(16'h0201);
    $display("PASS FP%0d runtime firmware upload (%0d words) -> custom_demo_fw v0201", F, custom_words);

    if (F == 64) begin
      // x = 3.25 (0x400a_0000_0000_0000) -> 7.0 * 3.25 = 22.75 (0x4036_c000_0000_0000)
      axil_write(8'h94, 32'h0000_0000);
      axil_write(8'h98, 32'h400a_0000);
    end else begin
      // x = 3.25 (0x4000_a000_...) -> 7.0 * 3.25 = 22.75 (0x4003_6c00_...)
      axil_write(8'h94, 32'h0000_0000);
      axil_write(8'h98, 32'h0000_0000);
      axil_write(8'h9c, 32'h0000_0000);
      axil_write(8'ha0, 32'h4000_a000);
    end
    axil_write(8'h00, 32'd1);
    await_done();
    axil_read(8'ha4, st); if (st !== 32'h0201) $fatal(1, "Custom FW status=%h", st);
    axil_read(8'ha8, r0); axil_read(8'hac, r1); axil_read(8'hb0, r2); axil_read(8'hb4, r3);
    axil_read(8'hb8, cyc);
    if (F == 64) begin
      fp64_got = {r1, r0};
      if (fp64_got !== 64'h4036_c000_0000_0000)
        $fatal(1, "Custom FW FP64 mismatch: got=%016h wanted=4036c00000000000", fp64_got);
      $display("PASS FP64 custom uploaded Ibex firmware (7.0 * 3.25 = 22.75): %016h in %0d cycles", fp64_got, cyc);
    end else begin
      fp128_got = {r3, r2, r1, r0};
      if (fp128_got !== 128'h4003_6c00_0000_0000_0000_0000_0000_0000)
        $fatal(1, "Custom FW FP128 mismatch: got=%032h wanted=40036c00000000000000000000000000", fp128_got);
      $display("PASS FP128 custom uploaded Ibex firmware (7.0 * 3.25 = 22.75): %032h in %0d cycles", fp128_got, cyc);
    end
    $display("PASS tb_ibex_control binary%0d: all software-controlled Ibex + FP MAC tests passed.", F);
    $finish;
  end
endmodule
