/*
 * ddr3_test_master.h - driver of the ddr3_test_master core.
 *
 * `base` is the address of the core as the program sees it. Word N of the tested
 * region holds pattern + N.
 */
#ifndef DDR3_TEST_MASTER_H
#define DDR3_TEST_MASTER_H

#include <stdbool.h>
#include <stdint.h>
#include "ddr3_test_master_regs.h"

#define DDR3_TEST_MASTER_REG(base, name) \
  (*(volatile uint32_t *)((uintptr_t)(base) + DDR3_TEST_MASTER_##name##_OFFSET))

enum ddr3_test_mode { DDR3_TEST_WRITE = 0, DDR3_TEST_VERIFY = 1 };

/* Let the FPGA fill or check `words` 32-bit words from `address` on. */
static inline void ddr3_test_start(uintptr_t base, enum ddr3_test_mode mode,
                                   uint32_t address, uint32_t words, uint32_t pattern)
{
  DDR3_TEST_MASTER_REG(base, BASE_ADDR) = address;
  DDR3_TEST_MASTER_REG(base, LENGTH) = words;
  DDR3_TEST_MASTER_REG(base, PATTERN) = pattern;
  DDR3_TEST_MASTER_REG(base, CTRL) =
    DDR3_TEST_MASTER_CTRL_START_MASK |
    ((uint32_t)mode << DDR3_TEST_MASTER_CTRL_MODE_SHIFT);
}

static inline bool ddr3_test_done(uintptr_t base)
{
  return DDR3_TEST_MASTER_REG(base, STATUS) & DDR3_TEST_MASTER_STATUS_DONE_MASK;
}

/* Wrong words of the last run, at most 65535. */
static inline uint32_t ddr3_test_errors(uintptr_t base)
{
  return (DDR3_TEST_MASTER_REG(base, STATUS) & DDR3_TEST_MASTER_STATUS_ERROR_COUNT_MASK)
         >> DDR3_TEST_MASTER_STATUS_ERROR_COUNT_SHIFT;
}

#endif
