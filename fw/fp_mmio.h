#ifndef FP_MMIO_H
#define FP_MMIO_H

#include <stdint.h>

#define MMIO32(addr) (*(volatile uint32_t *)(uintptr_t)(addr))

/* ============================================================================
 * Host AXI4-Lite Bridge / Mailbox (0x1000_0000)
 * ========================================================================== */
#define BRIDGE_BASE         0x10000000u
#define BRIDGE_JOB_STATUS   MMIO32(BRIDGE_BASE + 0x00u)
#define BRIDGE_JOB_CTRL     MMIO32(BRIDGE_BASE + 0x04u)
#define BRIDGE_FW_VERSION   MMIO32(BRIDGE_BASE + 0x08u)

#define BRIDGE_BASE_A_LO    MMIO32(BRIDGE_BASE + 0x10u)
#define BRIDGE_BASE_A_HI    MMIO32(BRIDGE_BASE + 0x14u)
#define BRIDGE_BASE_B_LO    MMIO32(BRIDGE_BASE + 0x1Cu)
#define BRIDGE_BASE_B_HI    MMIO32(BRIDGE_BASE + 0x20u)
#define BRIDGE_BASE_C_LO    MMIO32(BRIDGE_BASE + 0x28u)
#define BRIDGE_BASE_C_HI    MMIO32(BRIDGE_BASE + 0x2Cu)
#define BRIDGE_TILE_ROWS    MMIO32(BRIDGE_BASE + 0x34u)
#define BRIDGE_TILE_COLS    MMIO32(BRIDGE_BASE + 0x3Cu)
#define BRIDGE_K_COUNT      MMIO32(BRIDGE_BASE + 0x44u)
#define BRIDGE_STATUS       MMIO32(BRIDGE_BASE + 0x48u)
#define BRIDGE_CAPABILITIES MMIO32(BRIDGE_BASE + 0x4Cu)

#define BRIDGE_FW_CMD       MMIO32(BRIDGE_BASE + 0x90u)
#define BRIDGE_FW_ARG0      MMIO32(BRIDGE_BASE + 0x94u)
#define BRIDGE_FW_ARG1      MMIO32(BRIDGE_BASE + 0x98u)
#define BRIDGE_FW_ARG2      MMIO32(BRIDGE_BASE + 0x9Cu)
#define BRIDGE_FW_ARG3      MMIO32(BRIDGE_BASE + 0xA0u)
#define BRIDGE_FW_STATUS    MMIO32(BRIDGE_BASE + 0xA4u)
#define BRIDGE_FW_RESULT0   MMIO32(BRIDGE_BASE + 0xA8u)
#define BRIDGE_FW_RESULT1   MMIO32(BRIDGE_BASE + 0xACu)
#define BRIDGE_FW_RESULT2   MMIO32(BRIDGE_BASE + 0xB0u)
#define BRIDGE_FW_RESULT3   MMIO32(BRIDGE_BASE + 0xB4u)
#define BRIDGE_FW_CYCLES    MMIO32(BRIDGE_BASE + 0xB8u)

#define BRIDGE_STATUS_JOB_PENDING  (1u << 0)
#define BRIDGE_CTRL_COMPLETE_JOB   (1u << 0)
#define BRIDGE_CTRL_SET_FW_READY   (1u << 1)
#define BRIDGE_CTRL_CLEAR_SW_IRQ   (1u << 2)

/* ============================================================================
 * Native FP64/FP128 MAC Accelerator DMA & Direct MMIO (0x2000_0000)
 * ========================================================================== */
#define ACCEL_BASE          0x20000000u
#define ACCEL_CTRL          MMIO32(ACCEL_BASE + 0x00u)
#define ACCEL_CAP           MMIO32(ACCEL_BASE + 0x04u)
#define ACCEL_STATUS        MMIO32(ACCEL_BASE + 0x08u)

#define ACCEL_BASE_A_LO     MMIO32(ACCEL_BASE + 0x10u)
#define ACCEL_BASE_A_HI     MMIO32(ACCEL_BASE + 0x14u)
#define ACCEL_BASE_B_LO     MMIO32(ACCEL_BASE + 0x1Cu)
#define ACCEL_BASE_B_HI     MMIO32(ACCEL_BASE + 0x20u)
#define ACCEL_BASE_C_LO     MMIO32(ACCEL_BASE + 0x28u)
#define ACCEL_BASE_C_HI     MMIO32(ACCEL_BASE + 0x2Cu)
#define ACCEL_TILE_ROWS     MMIO32(ACCEL_BASE + 0x34u)
#define ACCEL_TILE_COLS     MMIO32(ACCEL_BASE + 0x3Cu)
#define ACCEL_K_COUNT       MMIO32(ACCEL_BASE + 0x44u)

#define ACCEL_CYCLE_LO      MMIO32(ACCEL_BASE + 0x80u)
#define ACCEL_CYCLE_HI      MMIO32(ACCEL_BASE + 0x84u)
#define ACCEL_JOB_CYCLES    MMIO32(ACCEL_BASE + 0x88u)
#define ACCEL_OUT_BEATS     MMIO32(ACCEL_BASE + 0x8Cu)

/* Direct 512-bit A/B stream injection & C stream readout windows */
#define ACCEL_A_WORD(i)     MMIO32(ACCEL_BASE + 0x100u + ((uint32_t)(i) << 2))
#define ACCEL_A_PUSH        MMIO32(ACCEL_BASE + 0x140u)
#define ACCEL_A_CLEAR       MMIO32(ACCEL_BASE + 0x144u)
#define ACCEL_C_WORD(i)     MMIO32(ACCEL_BASE + 0x180u + ((uint32_t)(i) << 2))
#define ACCEL_C_POP         MMIO32(ACCEL_BASE + 0x1C0u)
#define ACCEL_B_WORD(i)     MMIO32(ACCEL_BASE + 0x200u + ((uint32_t)(i) << 2))
#define ACCEL_B_PUSH        MMIO32(ACCEL_BASE + 0x240u)
#define ACCEL_B_CLEAR       MMIO32(ACCEL_BASE + 0x244u)

/* ACCEL_CTRL bit definitions */
#define ACCEL_CTRL_START      (1u << 0)
#define ACCEL_CTRL_SOFT_RESET (1u << 1)
#define ACCEL_CTRL_MMIO_MODE  (1u << 2)
#define ACCEL_CTRL_IRQ_EN     (1u << 4)

#define ACCEL_STAT_RUNNING    (1u << 0)
#define ACCEL_STAT_DONE       (1u << 1)
#define ACCEL_STAT_A_READY    (1u << 8)
#define ACCEL_STAT_C_VALID    (1u << 9)
#define ACCEL_STAT_C_LAST     (1u << 10)
#define ACCEL_STAT_B_READY    (1u << 11)

#define ACCEL_PUSH_VALID      (1u << 0)
#define ACCEL_PUSH_CLEAR      (1u << 2)

static inline void fp_mmio_start(uint32_t k_steps) {
  ACCEL_K_COUNT = k_steps;
  ACCEL_A_CLEAR = 1u;
  ACCEL_B_CLEAR = 1u;
  ACCEL_CTRL    = ACCEL_CTRL_SOFT_RESET | ACCEL_CTRL_MMIO_MODE;
}

static inline void fp_mmio_push_a(void) {
  while ((ACCEL_CTRL & ACCEL_STAT_A_READY) == 0u) {
  }
  ACCEL_A_PUSH = ACCEL_PUSH_VALID | ACCEL_PUSH_CLEAR;
}

static inline void fp_mmio_push_b(void) {
  while ((ACCEL_CTRL & ACCEL_STAT_B_READY) == 0u) {
  }
  ACCEL_B_PUSH = ACCEL_PUSH_VALID | ACCEL_PUSH_CLEAR;
}

static inline void fp_mmio_wait_c(void) {
  while ((ACCEL_CTRL & ACCEL_STAT_C_VALID) == 0u) {
  }
}

static inline void fp_mmio_pop_c(void) {
  ACCEL_C_POP = 1u;
}

#endif /* FP_MMIO_H */
