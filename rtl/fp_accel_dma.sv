`timescale 1ns/1ps
// Ibex-controlled Native FP64/FP128 MAC Accelerator MMIO & 512-bit AXI4 DMA Engine.
// Supports two software-selectable modes of driving fp_mac_array:
//   1. High-speed 512-bit AXI4 DMA mode (reader_a, reader_b, 16-beat C writer)
//   2. Direct MMIO mode (Ibex pushes 512-bit A beats via 0x100..0x144,
//      512-bit B beats via 0x200..0x244, and reads 512-bit C beats via 0x180..0x1C0)
module fp_accel_dma #(
  parameter int F    = 64,
  parameter int ROWS = (F == 64 ? 8 : 5),
  parameter int COLS = (F == 64 ? 17 : 9)
)(
  input  logic         clk,
  input  logic         rst,

  // Ibex OBI MMIO slave (0x2000_0000 .. 0x2000_0FFF)
  input  logic         cpu_req_i,
  input  logic         cpu_we_i,
  input  logic [3:0]   cpu_be_i,
  input  logic [11:0]  cpu_addr_i,
  input  logic [31:0]  cpu_wdata_i,
  output logic         cpu_gnt_o,
  output logic         cpu_rvalid_o,
  output logic [31:0]  cpu_rdata_o,

  // Interrupt & control to Ibex / fp_mac_array
  output logic         accel_irq_o,
  output logic         running_o,
  output logic         array_rst_o,
  output logic [15:0]  k_depth_o,

  // 512-bit AXI4 Read Master (Matrix A)
  output logic [63:0]  m_axi_gmem_araddr,
  output logic [7:0]   m_axi_gmem_arlen,
  output logic [2:0]   m_axi_gmem_arsize,
  output logic [1:0]   m_axi_gmem_arburst,
  output logic         m_axi_gmem_arvalid,
  input  logic         m_axi_gmem_arready,
  input  logic [511:0] m_axi_gmem_rdata,
  input  logic [1:0]   m_axi_gmem_rresp,
  input  logic         m_axi_gmem_rlast,
  input  logic         m_axi_gmem_rvalid,
  output logic         m_axi_gmem_rready,

  // 512-bit AXI4 Read Master (Matrix B)
  output logic [63:0]  m_axi_gmem_b_araddr,
  output logic [7:0]   m_axi_gmem_b_arlen,
  output logic [2:0]   m_axi_gmem_b_arsize,
  output logic [1:0]   m_axi_gmem_b_arburst,
  output logic         m_axi_gmem_b_arvalid,
  input  logic         m_axi_gmem_b_arready,
  input  logic [511:0] m_axi_gmem_b_rdata,
  input  logic [1:0]   m_axi_gmem_b_rresp,
  input  logic         m_axi_gmem_b_rlast,
  input  logic         m_axi_gmem_b_rvalid,
  output logic         m_axi_gmem_b_rready,

  // 512-bit AXI4 Write Master (Matrix C)
  output logic [63:0]  m_axi_out_awaddr,
  output logic [7:0]   m_axi_out_awlen,
  output logic [2:0]   m_axi_out_awsize,
  output logic [1:0]   m_axi_out_awburst,
  output logic         m_axi_out_awvalid,
  input  logic         m_axi_out_awready,
  output logic [511:0] m_axi_out_wdata,
  output logic [63:0]  m_axi_out_wstrb,
  output logic         m_axi_out_wlast,
  output logic         m_axi_out_wvalid,
  input  logic         m_axi_out_wready,
  input  logic [1:0]   m_axi_out_bresp,
  input  logic         m_axi_out_bvalid,
  output logic         m_axi_out_bready,

  // Stream interface to fp_mac_array
  output logic [511:0] arr_a_data_o,
  output logic         arr_a_valid_o,
  input  logic         arr_a_ready_i,
  output logic [511:0] arr_b_data_o,
  output logic         arr_b_valid_o,
  input  logic         arr_b_ready_i,
  input  logic [511:0] arr_c_data_i,
  input  logic         arr_c_valid_i,
  input  logic         arr_c_last_i,
  output logic         arr_c_ready_o
);
  // Software-programmed DMA descriptors & control
  logic        start_pulse, soft_reset_pulse;
  logic        running, done;
  logic        mmio_mode, irq_en;
  logic [63:0] base_a, base_b, base_c;
  logic [31:0] tile_rows, tile_cols, k_reg;
  logic [3:0]  status;
  logic [63:0] free_cycles;
  logic [31:0] job_cycles, out_beats_written;

  wire [15:0] nr    = tile_rows[15:0];
  wire [15:0] nc    = tile_cols[15:0];
  wire [15:0] depth = k_reg[15:0];
  wire bad = !nr || !nc || !depth || |tile_rows[31:16] || |tile_cols[31:16] ||
             |k_reg[31:16] || |base_a[5:0] || |base_b[5:0] || |base_c[9:0];

  // Direct MMIO 512-bit A/B stream injectors & C stream readout
  logic [31:0]  a_stage [0:15];
  logic [31:0]  b_stage [0:15];
  logic [511:0] mmio_a_buf, mmio_b_buf, mmio_c_buf;
  logic         mmio_a_valid, mmio_b_valid, mmio_c_valid, mmio_c_last;
  logic         mmio_c_pop;

  // DMA reader / writer internal signals
  wire         dma_idle = rst || !running || mmio_mode;
  wire [511:0] dma_a, dma_b;
  wire         dma_av, dma_bv, dma_ar, dma_br;
  wire         error_a, error_b, error_c, complete;

  logic [63:0] write_ptr;
  logic        sent_addr, sent_data, final_tile;
  logic [3:0]  pos;
  logic [15:0] ri, cj;

  assign cpu_gnt_o   = 1'b1;
  assign running_o   = running;
  assign k_depth_o   = depth;
  assign array_rst_o = rst || soft_reset_pulse || start_pulse || (!mmio_mode && !running);
  assign accel_irq_o = irq_en && (mmio_mode ? mmio_c_valid : done);

  // Stream muxes between DMA path and Direct MMIO path
  assign arr_a_data_o  = mmio_mode ? mmio_a_buf   : dma_a;
  assign arr_a_valid_o = mmio_mode ? mmio_a_valid : dma_av;
  assign dma_ar        = mmio_mode ? 1'b0         : arr_a_ready_i;

  assign arr_b_data_o  = mmio_mode ? mmio_b_buf   : dma_b;
  assign arr_b_valid_o = mmio_mode ? mmio_b_valid : dma_bv;
  assign dma_br        = mmio_mode ? 1'b0         : arr_b_ready_i;

  wire dma_cr          = running && !mmio_mode && !sent_data && m_axi_out_wready;
  assign arr_c_ready_o = mmio_mode ? !mmio_c_valid : dma_cr;

  // A and B 512-bit AXI4 panel readers (unchanged from baseline)
  fp_reader #(1, (4 * F * ROWS + 511) / 512) reader_a (
    clk, dma_idle, base_a, nr, nc, depth, dma_a, dma_av, dma_ar, error_a,
    m_axi_gmem_araddr, m_axi_gmem_arlen, m_axi_gmem_arsize, m_axi_gmem_arburst,
    m_axi_gmem_arvalid, m_axi_gmem_arready, m_axi_gmem_rdata, m_axi_gmem_rresp,
    m_axi_gmem_rlast, m_axi_gmem_rvalid, m_axi_gmem_rready
  );
  fp_reader #(0, (4 * F * COLS + 511) / 512) reader_b (
    clk, dma_idle, base_b, nr, nc, depth, dma_b, dma_bv, dma_br, error_b,
    m_axi_gmem_b_araddr, m_axi_gmem_b_arlen, m_axi_gmem_b_arsize, m_axi_gmem_b_arburst,
    m_axi_gmem_b_arvalid, m_axi_gmem_b_arready, m_axi_gmem_b_rdata, m_axi_gmem_b_rresp,
    m_axi_gmem_b_rlast, m_axi_gmem_b_rvalid, m_axi_gmem_b_rready
  );

  // 16-beat output burst writer (unchanged from baseline)
  assign m_axi_out_awaddr  = write_ptr;
  assign m_axi_out_awlen   = 8'd15;
  assign m_axi_out_awsize  = 3'd6;
  assign m_axi_out_awburst = 2'b01;
  assign m_axi_out_awvalid = running && !mmio_mode && !sent_addr && (arr_c_valid_i || pos != 0 || sent_data);
  assign m_axi_out_wdata   = arr_c_data_i;
  assign m_axi_out_wstrb   = 64'hffff_ffff_ffff_ffff;
  assign m_axi_out_wvalid  = running && !mmio_mode && arr_c_valid_i && !sent_data;
  assign m_axi_out_wlast   = (pos == 4'd15);
  assign m_axi_out_bready  = sent_addr && sent_data;

  wire response  = m_axi_out_bready && m_axi_out_bvalid;
  assign error_c = response && (m_axi_out_bresp != 2'b00);
  assign complete = response && final_tile;

  function automatic [31:0] merge_bytes(
    input [31:0] old_v,
    input [31:0] new_v,
    input [3:0]  strobe
  );
    for (int i = 0; i < 4; i++) begin
      merge_bytes[8*i +: 8] = strobe[i] ? new_v[8*i +: 8] : old_v[8*i +: 8];
    end
  endfunction

  wire [3:0] word_idx = cpu_addr_i[5:2];

  // Ibex OBI MMIO register interface
  always_ff @(posedge clk) begin
    if (rst) begin
      start_pulse <= 1'b0; soft_reset_pulse <= 1'b0;
      mmio_mode <= 1'b0; irq_en <= 1'b0;
      base_a <= 64'd0; base_b <= 64'd0; base_c <= 64'd0;
      tile_rows <= 32'd0; tile_cols <= 32'd0; k_reg <= 32'd0;
      for (int i = 0; i < 16; i++) begin
        a_stage[i] <= 32'd0;
        b_stage[i] <= 32'd0;
      end
      mmio_a_buf <= 512'd0; mmio_a_valid <= 1'b0;
      mmio_b_buf <= 512'd0; mmio_b_valid <= 1'b0;
      mmio_c_buf <= 512'd0; mmio_c_valid <= 1'b0; mmio_c_last <= 1'b0;
      mmio_c_pop <= 1'b0;
      free_cycles <= 64'd0;
      cpu_rvalid_o <= 1'b0; cpu_rdata_o <= 32'd0;
    end else begin
      start_pulse      <= 1'b0;
      soft_reset_pulse <= 1'b0;
      mmio_c_pop       <= 1'b0;
      free_cycles      <= free_cycles + 64'd1;

      if (soft_reset_pulse || start_pulse) begin
        mmio_a_valid <= 1'b0;
        mmio_b_valid <= 1'b0;
        mmio_c_valid <= 1'b0;
        mmio_c_last  <= 1'b0;
      end else if (mmio_mode) begin
        if (mmio_a_valid && arr_a_ready_i) mmio_a_valid <= 1'b0;
        if (mmio_b_valid && arr_b_ready_i) mmio_b_valid <= 1'b0;
        if (mmio_c_pop) begin
          mmio_c_valid <= 1'b0;
          mmio_c_last  <= 1'b0;
        end else if (!mmio_c_valid && arr_c_valid_i) begin
          mmio_c_buf   <= arr_c_data_i;
          mmio_c_last  <= arr_c_last_i;
          mmio_c_valid <= 1'b1;
        end
      end

      cpu_rvalid_o <= cpu_req_i;
      if (cpu_req_i) begin
        if (cpu_we_i) begin
          if (cpu_addr_i[11:6] == 6'h04) begin
            // 0x100..0x13C: A_WORD[0..15]
            a_stage[word_idx] <= merge_bytes(a_stage[word_idx], cpu_wdata_i, cpu_be_i);
          end else if (cpu_addr_i[11:6] == 6'h08) begin
            // 0x200..0x23C: B_WORD[0..15]
            b_stage[word_idx] <= merge_bytes(b_stage[word_idx], cpu_wdata_i, cpu_be_i);
          end else begin
            case (cpu_addr_i[11:0])
              12'h000: begin
                if (cpu_be_i[0]) begin
                  if (cpu_wdata_i[0] && !running) start_pulse      <= 1'b1;
                  if (cpu_wdata_i[1])             soft_reset_pulse <= 1'b1;
                  mmio_mode <= cpu_wdata_i[2];
                  irq_en    <= cpu_wdata_i[4];
                end
              end
              12'h010: if (!running) base_a[31:0]  <= merge_bytes(base_a[31:0],  cpu_wdata_i, cpu_be_i);
              12'h014: if (!running) base_a[63:32] <= merge_bytes(base_a[63:32], cpu_wdata_i, cpu_be_i);
              12'h01c: if (!running) base_b[31:0]  <= merge_bytes(base_b[31:0],  cpu_wdata_i, cpu_be_i);
              12'h020: if (!running) base_b[63:32] <= merge_bytes(base_b[63:32], cpu_wdata_i, cpu_be_i);
              12'h028: if (!running) base_c[31:0]  <= merge_bytes(base_c[31:0],  cpu_wdata_i, cpu_be_i);
              12'h02c: if (!running) base_c[63:32] <= merge_bytes(base_c[63:32], cpu_wdata_i, cpu_be_i);
              12'h034: if (!running) tile_rows     <= merge_bytes(tile_rows,     cpu_wdata_i, cpu_be_i);
              12'h03c: if (!running) tile_cols     <= merge_bytes(tile_cols,     cpu_wdata_i, cpu_be_i);
              12'h044: if (!running) k_reg         <= merge_bytes(k_reg,         cpu_wdata_i, cpu_be_i);
              12'h140: begin
                if (cpu_be_i[0] && cpu_wdata_i[0] && !mmio_a_valid) begin
                  for (int i = 0; i < 16; i++) mmio_a_buf[i*32 +: 32] <= a_stage[i];
                  mmio_a_valid <= 1'b1;
                  if (cpu_wdata_i[2]) for (int i = 0; i < 16; i++) a_stage[i] <= 32'd0;
                end
              end
              12'h144: for (int i = 0; i < 16; i++) a_stage[i] <= 32'd0;
              12'h240: begin
                if (cpu_be_i[0] && cpu_wdata_i[0] && !mmio_b_valid) begin
                  for (int i = 0; i < 16; i++) mmio_b_buf[i*32 +: 32] <= b_stage[i];
                  mmio_b_valid <= 1'b1;
                  if (cpu_wdata_i[2]) for (int i = 0; i < 16; i++) b_stage[i] <= 32'd0;
                end
              end
              12'h244: for (int i = 0; i < 16; i++) b_stage[i] <= 32'd0;
              12'h1c0: if (cpu_be_i[0] && cpu_wdata_i[0]) mmio_c_pop <= 1'b1;
              default: begin end
            endcase
          end
          cpu_rdata_o <= 32'd0;
        end else begin
          if (cpu_addr_i[11:6] == 6'h04) begin
            cpu_rdata_o <= a_stage[word_idx];
          end else if (cpu_addr_i[11:6] == 6'h06) begin
            // 0x180..0x1BC: C_WORD[0..15]
            cpu_rdata_o <= mmio_c_buf[word_idx*32 +: 32];
          end else if (cpu_addr_i[11:6] == 6'h08) begin
            cpu_rdata_o <= b_stage[word_idx];
          end else begin
            case (cpu_addr_i[11:0])
              12'h000: cpu_rdata_o <= {
                20'd0,
                !mmio_b_valid,
                mmio_c_valid && mmio_c_last,
                mmio_c_valid,
                !mmio_a_valid,
                3'd0,
                irq_en,
                1'b0,
                mmio_mode,
                done,
                running
              };
              12'h004: cpu_rdata_o <= {8'd1, 8'(F), 8'(ROWS), 8'(COLS)};
              12'h008: cpu_rdata_o <= {28'd0, status};
              12'h010: cpu_rdata_o <= base_a[31:0];
              12'h014: cpu_rdata_o <= base_a[63:32];
              12'h01c: cpu_rdata_o <= base_b[31:0];
              12'h020: cpu_rdata_o <= base_b[63:32];
              12'h028: cpu_rdata_o <= base_c[31:0];
              12'h02c: cpu_rdata_o <= base_c[63:32];
              12'h034: cpu_rdata_o <= tile_rows;
              12'h03c: cpu_rdata_o <= tile_cols;
              12'h044: cpu_rdata_o <= k_reg;
              12'h080: cpu_rdata_o <= free_cycles[31:0];
              12'h084: cpu_rdata_o <= free_cycles[63:32];
              12'h088: cpu_rdata_o <= job_cycles;
              12'h08c: cpu_rdata_o <= out_beats_written;
              default: cpu_rdata_o <= 32'd0;
            endcase
          end
        end
      end
    end
  end

  // DMA run & output burst writer state
  always_ff @(posedge clk) begin
    if (rst || soft_reset_pulse) begin
      running <= 1'b0; done <= 1'b0; status <= 4'd0;
      sent_addr <= 1'b0; sent_data <= 1'b0; write_ptr <= 64'd0;
      pos <= 4'd0; ri <= 16'd0; cj <= 16'd0; final_tile <= 1'b0;
      job_cycles <= 32'd0; out_beats_written <= 32'd0;
    end else if (start_pulse) begin
      running <= !bad;
      done    <= bad;
      status  <= {bad, 3'd0};
      sent_addr <= 1'b0; sent_data <= 1'b0; write_ptr <= base_c;
      pos <= 4'd0; ri <= 16'd0; cj <= 16'd0; final_tile <= 1'b0;
      job_cycles <= 32'd0; out_beats_written <= 32'd0;
    end else if (running) begin
      job_cycles <= job_cycles + 32'd1;
      status     <= status | {1'b0, error_c, error_b, error_a};
      if (m_axi_out_awready && m_axi_out_awvalid) sent_addr <= 1'b1;
      if (dma_cr && arr_c_valid_i) begin
        pos               <= pos + 4'd1;
        out_beats_written <= out_beats_written + 32'd1;
        if (pos == 4'd15) sent_data <= 1'b1;
        if (arr_c_last_i) begin
          if (cj == nc - 16'd1) begin
            cj <= 16'd0;
            ri <= ri + 16'd1;
            if (ri == nr - 16'd1) final_tile <= 1'b1;
          end else begin
            cj <= cj + 16'd1;
          end
        end
      end
      if (response) begin
        sent_addr <= 1'b0;
        sent_data <= 1'b0;
        write_ptr <= write_ptr + 64'd1024;
      end
      if (complete) begin
        running <= 1'b0;
        done    <= 1'b1;
      end
    end else if (mmio_mode && !mmio_c_valid && arr_c_valid_i) begin
      out_beats_written <= out_beats_written + 32'd1;
    end
  end
endmodule
