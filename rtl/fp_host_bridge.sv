`timescale 1ns/1ps
// Host AXI4-Lite Control Bridge <-> Ibex RISC-V CPU Mailbox & SRAM Loader.
// Preserves full ABI-1 s_axi_control compatibility (0x00..0x4C) for both
// FP64 and FP128 native MAC kernels, and mirrors ozaki_fpga's Ibex control,
// runtime SRAM loader, and custom SW mailbox registers (0x80..0xB8).
module fp_host_bridge #(
  parameter int F          = 64,
  parameter int ROWS       = (F == 64 ? 8 : 5),
  parameter int COLS       = (F == 64 ? 17 : 9),
  parameter int SRAM_WORDS = 4096,
  localparam int SRAM_AW   = $clog2(SRAM_WORDS)
)(
  input  logic               clk,
  input  logic               rst,

  // Host AXI4-Lite slave (s_axi_control)
  input  logic [7:0]         s_axi_awaddr,
  input  logic               s_axi_awvalid,
  output logic               s_axi_awready,
  input  logic [31:0]        s_axi_wdata,
  input  logic [3:0]         s_axi_wstrb,
  input  logic               s_axi_wvalid,
  output logic               s_axi_wready,
  output logic [1:0]         s_axi_bresp,
  output logic               s_axi_bvalid,
  input  logic               s_axi_bready,
  input  logic [7:0]         s_axi_araddr,
  input  logic               s_axi_arvalid,
  output logic               s_axi_arready,
  output logic [31:0]        s_axi_rdata,
  output logic [1:0]         s_axi_rresp,
  output logic               s_axi_rvalid,
  input  logic               s_axi_rready,

  // Ibex OBI slave (0x1000_0000 .. 0x1000_0FFF)
  input  logic               cpu_req_i,
  input  logic               cpu_we_i,
  input  logic [3:0]         cpu_be_i,
  input  logic [11:0]        cpu_addr_i,
  input  logic [31:0]        cpu_wdata_i,
  output logic               cpu_gnt_o,
  output logic               cpu_rvalid_o,
  output logic [31:0]        cpu_rdata_o,

  // Host SRAM loader master (Port B0 of fp_ibex_sram)
  output logic               host_sram_req_o,
  output logic               host_sram_we_o,
  output logic [3:0]         host_sram_be_o,
  output logic [SRAM_AW-1:0] host_sram_addr_o,
  output logic [31:0]        host_sram_wdata_o,
  input  logic [31:0]        host_sram_rdata_i,

  // Ibex CPU control & interrupts
  output logic               cpu_run_o,
  output logic [31:0]        cpu_boot_addr_o,
  input  logic               cpu_sleep_i,
  output logic               host_job_irq_o,
  output logic               host_sw_irq_o
);
  // ABI-1 job arguments (host R/W when !host_busy, Ibex RO)
  logic [63:0] base_a, base_b, base_c;
  logic [31:0] tile_rows, tile_cols, k_count;
  logic [31:0] status_reg;

  // Custom software command/result mailbox (identical offsets to ozaki_fpga)
  logic [31:0] fw_cmd, fw_arg0, fw_arg1, fw_arg2, fw_arg3;
  logic [31:0] fw_status, fw_result0, fw_result1, fw_result2, fw_result3, fw_cycles;
  logic [15:0] fw_version;

  // Host <-> Ibex handshake state
  logic        host_busy, host_done, job_pending;
  logic        cpu_run, fw_ready, sw_irq;
  logic [31:0] cpu_boot_addr;
  logic [31:0] sram_addr;

  // AXI-Lite write & read staging
  logic        aw_held, w_held, sram_rd_pending;
  logic [7:0]  ctrl_aw;
  logic [31:0] ctrl_w;
  logic [3:0]  ctrl_strb;

  wire [31:0] capabilities = {8'd1, 8'(F), 8'(ROWS), 8'(COLS)};

  wire host_wr_fire      = aw_held && w_held && !s_axi_bvalid;
  wire host_sram_wr_fire = host_wr_fire && (ctrl_aw == 8'h8c);
  wire host_ar_fire      = s_axi_arvalid && s_axi_arready;
  wire host_sram_rd_fire = host_ar_fire && (s_axi_araddr == 8'h8c);

  assign s_axi_awready = !aw_held && !s_axi_bvalid;
  assign s_axi_wready  = !w_held  && !s_axi_bvalid;
  assign s_axi_bresp   = 2'b00;
  assign s_axi_arready = !s_axi_rvalid && !sram_rd_pending && !host_sram_wr_fire;
  assign s_axi_rresp   = 2'b00;

  assign host_sram_req_o   = host_sram_wr_fire || host_sram_rd_fire;
  assign host_sram_we_o    = host_sram_wr_fire;
  assign host_sram_be_o    = ctrl_strb;
  assign host_sram_addr_o  = sram_addr[SRAM_AW+1:2];
  assign host_sram_wdata_o = ctrl_w;

  assign cpu_run_o       = cpu_run;
  assign cpu_boot_addr_o = cpu_boot_addr;
  assign host_job_irq_o  = job_pending;
  assign host_sw_irq_o   = sw_irq;

  assign cpu_gnt_o = 1'b1;

  function automatic [31:0] merge_bytes(
    input [31:0] old_v,
    input [31:0] new_v,
    input [3:0]  strobe
  );
    for (int i = 0; i < 4; i++) begin
      merge_bytes[8*i +: 8] = strobe[i] ? new_v[8*i +: 8] : old_v[8*i +: 8];
    end
  endfunction

  always_ff @(posedge clk) begin
    if (rst) begin
      aw_held <= 1'b0; w_held <= 1'b0; sram_rd_pending <= 1'b0;
      ctrl_aw <= 8'd0; ctrl_w <= 32'd0; ctrl_strb <= 4'd0;
      s_axi_bvalid <= 1'b0; s_axi_rvalid <= 1'b0; s_axi_rdata <= 32'd0;

      base_a <= 64'd0; base_b <= 64'd0; base_c <= 64'd0;
      tile_rows <= 32'd0; tile_cols <= 32'd0; k_count <= 32'd0;
      status_reg <= 32'd0;

      fw_cmd <= 32'd0; fw_arg0 <= 32'd0; fw_arg1 <= 32'd0; fw_arg2 <= 32'd0; fw_arg3 <= 32'd0;
      fw_status <= 32'd0; fw_result0 <= 32'd0; fw_result1 <= 32'd0;
      fw_result2 <= 32'd0; fw_result3 <= 32'd0; fw_cycles <= 32'd0;
      fw_version <= 16'd0;

      host_busy <= 1'b0; host_done <= 1'b0; job_pending <= 1'b0;
      cpu_run <= 1'b1; fw_ready <= 1'b0; sw_irq <= 1'b0;
      cpu_boot_addr <= 32'h0000_0000;
      sram_addr <= 32'd0;

      cpu_rvalid_o <= 1'b0;
      cpu_rdata_o  <= 32'd0;
    end else begin
      // ---- Host AXI4-Lite write channel ----
      if (s_axi_awvalid && s_axi_awready) begin
        aw_held <= 1'b1;
        ctrl_aw <= s_axi_awaddr;
      end
      if (s_axi_wvalid && s_axi_wready) begin
        w_held    <= 1'b1;
        ctrl_w    <= s_axi_wdata;
        ctrl_strb <= s_axi_wstrb;
      end
      if (s_axi_bvalid && s_axi_bready) s_axi_bvalid <= 1'b0;

      if (host_wr_fire) begin
        aw_held      <= 1'b0;
        w_held       <= 1'b0;
        s_axi_bvalid <= 1'b1;

        case (ctrl_aw)
          8'h80: begin
            if (ctrl_strb[0]) begin
              cpu_run <= ctrl_w[0];
              if (!ctrl_w[0]) begin
                fw_ready    <= 1'b0;
                host_busy   <= 1'b0;
                job_pending <= 1'b0;
              end
              if (ctrl_w[3]) sw_irq <= 1'b1;
            end
          end
          8'h84: cpu_boot_addr <= merge_bytes(cpu_boot_addr, ctrl_w, ctrl_strb);
          8'h88: sram_addr     <= merge_bytes(sram_addr, ctrl_w, ctrl_strb);
          8'h8c: sram_addr     <= sram_addr + 32'd4;
          default: begin
            if (!host_busy) begin
              case (ctrl_aw)
                8'h00: if (ctrl_strb[0] && ctrl_w[0]) begin
                  host_busy   <= 1'b1;
                  host_done   <= 1'b0;
                  job_pending <= 1'b1;
                end
                8'h10: base_a[31:0]  <= merge_bytes(base_a[31:0],  ctrl_w, ctrl_strb);
                8'h14: base_a[63:32] <= merge_bytes(base_a[63:32], ctrl_w, ctrl_strb);
                8'h1c: base_b[31:0]  <= merge_bytes(base_b[31:0],  ctrl_w, ctrl_strb);
                8'h20: base_b[63:32] <= merge_bytes(base_b[63:32], ctrl_w, ctrl_strb);
                8'h28: base_c[31:0]  <= merge_bytes(base_c[31:0],  ctrl_w, ctrl_strb);
                8'h2c: base_c[63:32] <= merge_bytes(base_c[63:32], ctrl_w, ctrl_strb);
                8'h34: tile_rows     <= merge_bytes(tile_rows,     ctrl_w, ctrl_strb);
                8'h3c: tile_cols     <= merge_bytes(tile_cols,     ctrl_w, ctrl_strb);
                8'h44: k_count       <= merge_bytes(k_count,       ctrl_w, ctrl_strb);
                8'h90: fw_cmd        <= merge_bytes(fw_cmd,        ctrl_w, ctrl_strb);
                8'h94: fw_arg0       <= merge_bytes(fw_arg0,       ctrl_w, ctrl_strb);
                8'h98: fw_arg1       <= merge_bytes(fw_arg1,       ctrl_w, ctrl_strb);
                8'h9c: fw_arg2       <= merge_bytes(fw_arg2,       ctrl_w, ctrl_strb);
                8'ha0: fw_arg3       <= merge_bytes(fw_arg3,       ctrl_w, ctrl_strb);
                default: begin end
              endcase
            end
          end
        endcase
      end

      // ---- Host AXI4-Lite read channel ----
      if (s_axi_rvalid && s_axi_rready) s_axi_rvalid <= 1'b0;

      if (sram_rd_pending) begin
        sram_rd_pending <= 1'b0;
        s_axi_rvalid    <= 1'b1;
        s_axi_rdata     <= host_sram_rdata_i;
      end else if (host_ar_fire) begin
        if (s_axi_araddr == 8'h8c) begin
          sram_rd_pending <= 1'b1;
          sram_addr       <= sram_addr + 32'd4;
        end else begin
          s_axi_rvalid <= 1'b1;
          case (s_axi_araddr)
            8'h00: begin
              // Standard ap_ctrl_hs clear-on-read done bit (matches fp_mac_kernel ABI-1)
              s_axi_rdata <= {28'd0, !host_busy, !host_busy, host_done, host_busy};
              host_done   <= 1'b0;
            end
            8'h10: s_axi_rdata <= base_a[31:0];
            8'h14: s_axi_rdata <= base_a[63:32];
            8'h1c: s_axi_rdata <= base_b[31:0];
            8'h20: s_axi_rdata <= base_b[63:32];
            8'h28: s_axi_rdata <= base_c[31:0];
            8'h2c: s_axi_rdata <= base_c[63:32];
            8'h34: s_axi_rdata <= tile_rows;
            8'h3c: s_axi_rdata <= tile_cols;
            8'h44: s_axi_rdata <= k_count;
            8'h48: s_axi_rdata <= status_reg;
            8'h4c: s_axi_rdata <= capabilities;
            8'h80: s_axi_rdata <= {fw_version, 11'd0, 1'b1, sw_irq, cpu_sleep_i, fw_ready, cpu_run};
            8'h84: s_axi_rdata <= cpu_boot_addr;
            8'h88: s_axi_rdata <= sram_addr;
            8'h90: s_axi_rdata <= fw_cmd;
            8'h94: s_axi_rdata <= fw_arg0;
            8'h98: s_axi_rdata <= fw_arg1;
            8'h9c: s_axi_rdata <= fw_arg2;
            8'ha0: s_axi_rdata <= fw_arg3;
            8'ha4: s_axi_rdata <= fw_status;
            8'ha8: s_axi_rdata <= fw_result0;
            8'hac: s_axi_rdata <= fw_result1;
            8'hb0: s_axi_rdata <= fw_result2;
            8'hb4: s_axi_rdata <= fw_result3;
            8'hb8: s_axi_rdata <= fw_cycles;
            default: s_axi_rdata <= 32'd0;
          endcase
        end
      end

      // ---- Ibex OBI slave channel (0x1000_0000 .. 0x1000_0FFF) ----
      cpu_rvalid_o <= cpu_req_i;
      if (cpu_req_i) begin
        if (cpu_we_i) begin
          case (cpu_addr_i[7:0])
            8'h04: begin
              if (cpu_be_i[0] && cpu_wdata_i[0]) begin
                host_busy   <= 1'b0;
                host_done   <= 1'b1;
                job_pending <= 1'b0;
              end
              if (cpu_be_i[0] && cpu_wdata_i[1]) fw_ready <= 1'b1;
              if (cpu_be_i[0] && cpu_wdata_i[2]) sw_irq   <= 1'b0;
            end
            8'h08: fw_version <= 16'(merge_bytes({16'd0, fw_version}, cpu_wdata_i, cpu_be_i));
            8'h48: status_reg <= merge_bytes(status_reg, cpu_wdata_i, cpu_be_i);
            8'ha4: fw_status  <= merge_bytes(fw_status,  cpu_wdata_i, cpu_be_i);
            8'ha8: fw_result0 <= merge_bytes(fw_result0, cpu_wdata_i, cpu_be_i);
            8'hac: fw_result1 <= merge_bytes(fw_result1, cpu_wdata_i, cpu_be_i);
            8'hb0: fw_result2 <= merge_bytes(fw_result2, cpu_wdata_i, cpu_be_i);
            8'hb4: fw_result3 <= merge_bytes(fw_result3, cpu_wdata_i, cpu_be_i);
            8'hb8: fw_cycles  <= merge_bytes(fw_cycles,  cpu_wdata_i, cpu_be_i);
            default: begin end
          endcase
          cpu_rdata_o <= 32'd0;
        end else begin
          case (cpu_addr_i[7:0])
            8'h00: cpu_rdata_o <= {28'd0, sw_irq, host_done, host_busy, job_pending};
            8'h08: cpu_rdata_o <= {16'd0, fw_version};
            8'h10: cpu_rdata_o <= base_a[31:0];
            8'h14: cpu_rdata_o <= base_a[63:32];
            8'h1c: cpu_rdata_o <= base_b[31:0];
            8'h20: cpu_rdata_o <= base_b[63:32];
            8'h28: cpu_rdata_o <= base_c[31:0];
            8'h2c: cpu_rdata_o <= base_c[63:32];
            8'h34: cpu_rdata_o <= tile_rows;
            8'h3c: cpu_rdata_o <= tile_cols;
            8'h44: cpu_rdata_o <= k_count;
            8'h48: cpu_rdata_o <= status_reg;
            8'h4c: cpu_rdata_o <= capabilities;
            8'h90: cpu_rdata_o <= fw_cmd;
            8'h94: cpu_rdata_o <= fw_arg0;
            8'h98: cpu_rdata_o <= fw_arg1;
            8'h9c: cpu_rdata_o <= fw_arg2;
            8'ha0: cpu_rdata_o <= fw_arg3;
            8'ha4: cpu_rdata_o <= fw_status;
            8'ha8: cpu_rdata_o <= fw_result0;
            8'hac: cpu_rdata_o <= fw_result1;
            8'hb0: cpu_rdata_o <= fw_result2;
            8'hb4: cpu_rdata_o <= fw_result3;
            8'hb8: cpu_rdata_o <= fw_cycles;
            default: cpu_rdata_o <= 32'd0;
          endcase
        end
      end
    end
  end
endmodule
