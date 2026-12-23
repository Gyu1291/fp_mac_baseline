# Ibex RISC-V Software Control Architecture (Native FP64 / FP128 MAC Baseline)

`fp_mac_kernel` embeds a **lowRISC Ibex (v2.1.0, RV32IM, `RV32MSlow` with 0 DSP48E2s, `RegFileFPGA`)** RISC-V processor inside each compute unit in the same structure as `ozaki_fpga` for apples-to-apples comparison.

## Memory Map & Register Interface

- **Ibex Memory Map** (`fp_ibex_bus.sv`, identical to `ozaki_fpga`):
  - `0x0000_0000 – 0x0000_3FFF`: 16 KiB dual-port BRAM (`fp_ibex_sram.sv`, reset vector at `0x0080`)
  - `0x1000_0000 – 0x1000_0FFF`: Host AXI4-Lite Bridge (`fp_host_bridge.sv`)
  - `0x2000_0000 – 0x2000_0FFF`: FP64/FP128 Accelerator DMA & Direct MMIO (`fp_accel_dma.sv`)
- **Host `s_axi_control` Register Map**:
  - `0x00..0x4C`: Existing ABI-1 registers (`CTRL`, `matrix_a`, `matrix_b`, `matrix_c`, `tile_rows`, `tile_cols`, `k_count`, `status`, `capabilities`) preserved 100% compatible.
  - `0x80..0xB8`: Identical Ibex control (`CPU_CTRL`, `CPU_BOOT_ADDR`), runtime SRAM loader (`SRAM_ADDR`, `SRAM_DATA`), and custom firmware mailbox (`FW_CMD`, `FW_ARG0..3`, `FW_STATUS`, `FW_RESULT0..3`, `FW_CYCLES`).
- **Accelerator Direct MMIO (`0x2000_0000`)**:
  - `0x000..0x08C`: DMA control/descriptors/status, cycle counters, beat counters
  - `0x100..0x144`: 512-bit A-stream staging buffer (`A_WORD[0..15]`, `A_PUSH`, `A_CLEAR`)
  - `0x200..0x244`: 512-bit B-stream staging buffer (`B_WORD[0..15]`, `B_PUSH`, `B_CLEAR`)
  - `0x180..0x1C0`: 512-bit C-stream readout buffer (`C_WORD[0..15]`, `C_POP`)

## Build & Verification

```sh
make fw           # Build unified FP64/FP128 RV32IM firmware and rtl/fp_ibex_fw_init.svh
make test-ibex    # Run FP64 & FP128 Ibex direct-MMIO and runtime firmware upload tests
make test         # Full FMA + array + Ibex-controlled kernel suite for FP64 & FP128
make package      # Package fp64_mac_kernel.xo and fp128_mac_kernel.xo
```
