// Alternate custom firmware uploaded dynamically over s_axi_control to verify
// runtime software programmability on both FP64 and FP128 native MAC kernels.
// Computes K=3 dot product: a = [x, x, x], b = [1.0, 2.0, 4.0] => 7.0 * x.
#include "fp_mmio.h"

#define CUSTOM_FW_VER 0x0201u

__attribute__((naked, section(".text.vectors")))
void _vectors(void) {
  __asm__ volatile(
    ".option norvc\n"
    ".rept 32\n"
    "j _start\n"
    ".endr\n"
  );
}

void custom_main(void);

__attribute__((naked, section(".text.start")))
void _start(void) {
  __asm__ volatile(
    ".option norvc\n"
    "li sp, 0x00003FF0\n"
    "jal ra, custom_main\n"
    "1: j 1b\n"
  );
}

void custom_main(void) {
  BRIDGE_FW_VERSION = CUSTOM_FW_VER;
  BRIDGE_JOB_CTRL   = BRIDGE_CTRL_SET_FW_READY;

  for (;;) {
    while ((BRIDGE_JOB_STATUS & BRIDGE_STATUS_JOB_PENDING) == 0u) {
    }

    uint32_t t0      = ACCEL_CYCLE_LO;
    uint32_t cap     = ACCEL_CAP;
    uint32_t fmt     = (cap >> 16) & 0xFFu;
    uint32_t rows    = (cap >> 8)  & 0xFFu;
    uint32_t cols    = cap & 0xFFu;
    uint32_t a_beats = (((fmt == 64u) ? (rows << 8) : (rows << 9)) + 511u) >> 9;
    uint32_t b_beats = (((fmt == 64u) ? (cols << 8) : (cols << 9)) + 511u) >> 9;

    uint32_t x0 = BRIDGE_FW_ARG0;
    uint32_t x1 = BRIDGE_FW_ARG1;
    uint32_t x2 = BRIDGE_FW_ARG2;
    uint32_t x3 = BRIDGE_FW_ARG3;

    fp_mmio_start(3u);

    for (uint32_t k = 0u; k < 3u; k++) {
      ACCEL_A_WORD(0) = x0;
      ACCEL_A_WORD(1) = x1;
      if (fmt == 128u) {
        ACCEL_A_WORD(2) = x2;
        ACCEL_A_WORD(3) = x3;
      }
      fp_mmio_push_a();
      for (uint32_t i = 1u; i < a_beats; i++) fp_mmio_push_a();

      /* b = [1.0, 2.0, 4.0] */
      if (fmt == 64u) {
        ACCEL_B_WORD(0) = 0x00000000u;
        ACCEL_B_WORD(1) = (k == 0u) ? 0x3FF00000u : (k == 1u) ? 0x40000000u : 0x40100000u;
      } else {
        ACCEL_B_WORD(0) = 0x00000000u;
        ACCEL_B_WORD(1) = 0x00000000u;
        ACCEL_B_WORD(2) = 0x00000000u;
        ACCEL_B_WORD(3) = (k == 0u) ? 0x3FFF0000u : (k == 1u) ? 0x40000000u : 0x40010000u;
      }
      fp_mmio_push_b();
      for (uint32_t i = 1u; i < b_beats; i++) fp_mmio_push_b();
    }

    uint32_t w0 = 0u, w1 = 0u, w2 = 0u, w3 = 0u, beats = 0u;
    for (;;) {
      fp_mmio_wait_c();
      uint32_t st = ACCEL_CTRL;
      if (beats == 0u) {
        w0 = ACCEL_C_WORD(0);
        w1 = ACCEL_C_WORD(1);
        w2 = ACCEL_C_WORD(2);
        w3 = ACCEL_C_WORD(3);
      }
      beats++;
      fp_mmio_pop_c();
      if ((st & ACCEL_STAT_C_LAST) != 0u) break;
    }

    BRIDGE_STATUS     = 0u;
    BRIDGE_FW_RESULT0 = w0;
    BRIDGE_FW_RESULT1 = w1;
    BRIDGE_FW_RESULT2 = (fmt == 64u) ? beats : w2;
    BRIDGE_FW_RESULT3 = (fmt == 64u) ? CUSTOM_FW_VER : w3;
    BRIDGE_FW_CYCLES  = ACCEL_CYCLE_LO - t0;
    BRIDGE_FW_STATUS  = CUSTOM_FW_VER;
    BRIDGE_JOB_CTRL   = BRIDGE_CTRL_COMPLETE_JOB;
  }
}
