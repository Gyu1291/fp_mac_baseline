// Default resident Ibex RISC-V kernel firmware for Native FP64/FP128 MAC kernels.
// Automatically adapts to F=64 or F=128 via ACCEL_CAP at runtime.
//   - FW_CMD = 0: High-speed 512-bit AXI4 DMA GEMM kernel (ABI-1 compatible)
//   - FW_CMD = 1: Direct software-driven MMIO FP64/FP128 FMA dot product (zero HBM DMA)
//   - FW_CMD = 2: Capabilities & heartbeat query
#include "fp_mmio.h"

#define FW_VER_MAJOR_MINOR 0x0100u

__attribute__((naked, section(".text.vectors")))
void _vectors(void) {
  __asm__ volatile(
    ".option norvc\n"
    ".rept 32\n"
    "j _start\n"
    ".endr\n"
  );
}

void kernel_main(void);

__attribute__((naked, section(".text.start")))
void _start(void) {
  __asm__ volatile(
    ".option norvc\n"
    "li sp, 0x00003FF0\n"
    "jal ra, kernel_main\n"
    "1: j 1b\n"
  );
}

static void run_abi1_dma_job(void) {
  uint32_t a_lo = BRIDGE_BASE_A_LO;
  uint32_t a_hi = BRIDGE_BASE_A_HI;
  uint32_t b_lo = BRIDGE_BASE_B_LO;
  uint32_t b_hi = BRIDGE_BASE_B_HI;
  uint32_t c_lo = BRIDGE_BASE_C_LO;
  uint32_t c_hi = BRIDGE_BASE_C_HI;
  uint32_t nr   = BRIDGE_TILE_ROWS;
  uint32_t nc   = BRIDGE_TILE_COLS;
  uint32_t k    = BRIDGE_K_COUNT;

  /* Software argument validation (matches fp_mac_kernel ABI-1) */
  if (nr == 0u || nc == 0u || k == 0u ||
      (nr >> 16) != 0u || (nc >> 16) != 0u || (k >> 16) != 0u ||
      (a_lo & 0x3Fu) != 0u || (b_lo & 0x3Fu) != 0u || (c_lo & 0x3FFu) != 0u) {
    BRIDGE_STATUS     = 8u;
    BRIDGE_FW_STATUS  = 1u;
    BRIDGE_FW_CYCLES  = 0u;
    return;
  }

  /* Program the 512-bit AXI4 DMA engines over Ibex MMIO */
  ACCEL_BASE_A_LO = a_lo;
  ACCEL_BASE_A_HI = a_hi;
  ACCEL_BASE_B_LO = b_lo;
  ACCEL_BASE_B_HI = b_hi;
  ACCEL_BASE_C_LO = c_lo;
  ACCEL_BASE_C_HI = c_hi;
  ACCEL_TILE_ROWS = nr;
  ACCEL_TILE_COLS = nc;
  ACCEL_K_COUNT   = k;

  /* Launch DMA mode (mmio_mode = 0) */
  ACCEL_CTRL = ACCEL_CTRL_START;

  /* Poll for completion */
  while ((ACCEL_CTRL & ACCEL_STAT_DONE) == 0u) {
  }

  BRIDGE_STATUS     = ACCEL_STATUS;
  BRIDGE_FW_CYCLES  = ACCEL_JOB_CYCLES;
  BRIDGE_FW_RESULT0 = ACCEL_OUT_BEATS;
  BRIDGE_FW_STATUS  = 0u;
}

/* Direct MMIO FMA dot product of length K=2 on the real FP64 or FP128 MAC array:
 *   FP64:  a0 = {ARG1, ARG0}, b0 = {ARG3, ARG2}, a1 = 2.0, b1 = 3.0 -> fma(2, 3, fma(a0, b0, +0))
 *   FP128: a0 = {ARG3, ARG2, ARG1, ARG0}, b0 = 2.0, a1 = 1.0, b1 = 3.0 -> fma(1, 3, fma(a0, 2, +0))
 */
static void run_mmio_fma2(void) {
  uint32_t t0      = ACCEL_CYCLE_LO;
  uint32_t cap     = ACCEL_CAP;
  uint32_t fmt     = (cap >> 16) & 0xFFu;
  uint32_t rows    = (cap >> 8)  & 0xFFu;
  uint32_t cols    = cap & 0xFFu;
  uint32_t a_beats = (((fmt == 64u) ? (rows << 8) : (rows << 9)) + 511u) >> 9;
  uint32_t b_beats = (((fmt == 64u) ? (cols << 8) : (cols << 9)) + 511u) >> 9;

  uint32_t arg0 = BRIDGE_FW_ARG0;
  uint32_t arg1 = BRIDGE_FW_ARG1;
  uint32_t arg2 = BRIDGE_FW_ARG2;
  uint32_t arg3 = BRIDGE_FW_ARG3;

  fp_mmio_start(2u);

  for (uint32_t k = 0u; k < 2u; k++) {
    /* Beat 0 of A: lane 0 = a[k], remaining lanes/beats = +0.0 */
    if (fmt == 64u) {
      ACCEL_A_WORD(0) = (k == 0u) ? arg0 : 0x00000000u;
      ACCEL_A_WORD(1) = (k == 0u) ? arg1 : 0x40000000u; /* 2.0 in binary64 */
    } else {
      ACCEL_A_WORD(0) = (k == 0u) ? arg0 : 0x00000000u;
      ACCEL_A_WORD(1) = (k == 0u) ? arg1 : 0x00000000u;
      ACCEL_A_WORD(2) = (k == 0u) ? arg2 : 0x00000000u;
      ACCEL_A_WORD(3) = (k == 0u) ? arg3 : 0x3FFF0000u; /* 1.0 in binary128 */
    }
    fp_mmio_push_a();
    for (uint32_t i = 1u; i < a_beats; i++) {
      fp_mmio_push_a();
    }

    /* Beat 0 of B: lane 0 = b[k], remaining lanes/beats = +0.0 */
    if (fmt == 64u) {
      ACCEL_B_WORD(0) = (k == 0u) ? arg2 : 0x00000000u;
      ACCEL_B_WORD(1) = (k == 0u) ? arg3 : 0x40080000u; /* 3.0 in binary64 */
    } else {
      ACCEL_B_WORD(0) = 0x00000000u;
      ACCEL_B_WORD(1) = 0x00000000u;
      ACCEL_B_WORD(2) = 0x00000000u;
      ACCEL_B_WORD(3) = (k == 0u) ? 0x40000000u : 0x40008000u; /* 2.0 / 3.0 in binary128 */
    }
    fp_mmio_push_b();
    for (uint32_t i = 1u; i < b_beats; i++) {
      fp_mmio_push_b();
    }
  }

  /* Drain all tile output beats; capture beat 0 lane 0 (C[0,0]) */
  uint32_t r0 = 0u, r1 = 0u, r2 = 0u, r3 = 0u, beats = 0u;
  for (;;) {
    fp_mmio_wait_c();
    uint32_t st = ACCEL_CTRL;
    if (beats == 0u) {
      r0 = ACCEL_C_WORD(0);
      r1 = ACCEL_C_WORD(1);
      r2 = ACCEL_C_WORD(2);
      r3 = ACCEL_C_WORD(3);
    }
    beats++;
    fp_mmio_pop_c();
    if ((st & ACCEL_STAT_C_LAST) != 0u) {
      break;
    }
  }

  BRIDGE_STATUS     = 0u;
  BRIDGE_FW_RESULT0 = r0;
  BRIDGE_FW_RESULT1 = r1;
  BRIDGE_FW_RESULT2 = (fmt == 64u) ? beats : r2;
  BRIDGE_FW_RESULT3 = (fmt == 64u) ? 0x4D4D494Fu : r3;
  BRIDGE_FW_CYCLES  = ACCEL_CYCLE_LO - t0;
  BRIDGE_FW_STATUS  = 0u;
}

void kernel_main(void) {
  BRIDGE_FW_VERSION = FW_VER_MAJOR_MINOR;
  BRIDGE_JOB_CTRL   = BRIDGE_CTRL_SET_FW_READY;

  for (;;) {
    while ((BRIDGE_JOB_STATUS & BRIDGE_STATUS_JOB_PENDING) == 0u) {
    }

    uint32_t cmd = BRIDGE_FW_CMD;
    if (cmd == 0u) {
      run_abi1_dma_job();
    } else if (cmd == 1u) {
      run_mmio_fma2();
    } else if (cmd == 2u) {
      BRIDGE_STATUS     = 0u;
      BRIDGE_FW_RESULT0 = ACCEL_CAP;
      BRIDGE_FW_RESULT1 = ACCEL_CYCLE_LO;
      BRIDGE_FW_RESULT2 = 0x46504D42u; /* "FPMB" */
      BRIDGE_FW_RESULT3 = FW_VER_MAJOR_MINOR;
      BRIDGE_FW_CYCLES  = 0u;
      BRIDGE_FW_STATUS  = 0u;
    } else {
      BRIDGE_STATUS     = 0u;
      BRIDGE_FW_STATUS  = 0xDEAD0001u;
    }

    BRIDGE_JOB_CTRL = BRIDGE_CTRL_COMPLETE_JOB;
  }
}
