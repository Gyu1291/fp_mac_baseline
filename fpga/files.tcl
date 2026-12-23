set ibex_prim_files [list \
  ibex/prim/prim_util_pkg.sv \
  ibex/prim/prim_ram_1p_pkg.sv \
  ibex/prim/prim_secded_pkg.sv \
  ibex/prim/prim_mubi_pkg.sv \
  ibex/prim/prim_cipher_pkg.sv \
  ibex/prim/prim_count_pkg.sv \
  ibex/prim/prim_fpga_cells.sv \
  ibex/prim/prim_lfsr.sv \
  ibex/prim/prim_count.sv \
  ibex/prim/prim_onehot_enc.sv \
  ibex/prim/prim_onehot_mux.sv \
  ibex/prim/prim_onehot_check.sv \
  ibex/prim/prim_secded_inv_28_22_enc.sv \
  ibex/prim/prim_secded_inv_28_22_dec.sv \
  ibex/prim/prim_secded_inv_39_32_enc.sv \
  ibex/prim/prim_secded_inv_39_32_dec.sv \
]

set ibex_rtl_files [list \
  ibex/ibex_pkg.sv \
  ibex/ibex_alu.sv \
  ibex/ibex_branch_predict.sv \
  ibex/ibex_compressed_decoder.sv \
  ibex/ibex_controller.sv \
  ibex/ibex_counter.sv \
  ibex/ibex_cs_registers.sv \
  ibex/ibex_csr.sv \
  ibex/ibex_decoder.sv \
  ibex/ibex_dummy_instr.sv \
  ibex/ibex_ex_block.sv \
  ibex/ibex_fetch_fifo.sv \
  ibex/ibex_icache.sv \
  ibex/ibex_id_stage.sv \
  ibex/ibex_if_stage.sv \
  ibex/ibex_load_store_unit.sv \
  ibex/ibex_lockstep.sv \
  ibex/ibex_multdiv_fast.sv \
  ibex/ibex_multdiv_slow.sv \
  ibex/ibex_pmp.sv \
  ibex/ibex_prefetch_buffer.sv \
  ibex/ibex_register_file_ff.sv \
  ibex/ibex_register_file_fpga.sv \
  ibex/ibex_register_file_latch.sv \
  ibex/ibex_wb_stage.sv \
  ibex/ibex_core.sv \
  ibex/ibex_top.sv \
]

set fp_rtl_files [list \
  fp_product.sv \
  fp_fma.sv \
  fp_mac_array.sv \
  fp_reader.sv \
  fp_ibex_sram.sv \
  fp_ibex_bus.sv \
  fp_host_bridge.sv \
  fp_accel_dma.sv \
  fp_ibex_subsystem.sv \
  fp_mac_kernel.sv \
]

set rtl_files [concat $ibex_prim_files $ibex_rtl_files $fp_rtl_files]
