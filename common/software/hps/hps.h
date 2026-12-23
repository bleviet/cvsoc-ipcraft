/*
 * hps.h - start-up and helpers for bare-metal programs on the HPS.
 *
 * Addresses are from the Cyclone V Hard Processor System Technical Reference
 * Manual.
 */
#ifndef HPS_H
#define HPS_H

#include <stdint.h>

/* The FPGA cores on the lightweight HPS-to-FPGA bridge start here. The offsets
 * are those of qsys/system.tcl. */
#define HPS_LW_BRIDGE_BASE 0xFF200000u

/* Call this first: tames the watchdogs and opens the bridge to the FPGA. */
void hps_init(void);

/* The watchdogs reset the HPS after about 30 seconds without a kick. */
void hps_watchdog_kick(void);

/* Busy loop, kicks the watchdogs. The time per count depends on the clocks that
 * the boot loader has set: 2000000 is roughly 0.1 to 0.2 seconds. */
void hps_delay(uint32_t count);

/* Wait until all earlier memory accesses are complete. */
static inline void hps_barrier(void)
{
  __asm__ volatile("dsb" ::: "memory");
}

static inline void hps_enable_irq(void)
{
  __asm__ volatile("cpsie i" ::: "memory");
}

#endif
