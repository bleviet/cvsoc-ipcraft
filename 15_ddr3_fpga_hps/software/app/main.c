/*
 * 15_ddr3_fpga_hps: ARM processor and FPGA exchange data through the DDR3.
 *
 *   0x00100000  this program
 *   0x00200000  region A, 1 MB: written by the ARM, checked by the FPGA
 *   0x03000000  region B, 1 MB: written by the FPGA, checked by the ARM
 *
 * One more LED is on in each step, and all eight when every step was right. The
 * LEDs of a failed step blink. U-Boot must have set up the DDR3 before.
 */

#include <stdbool.h>
#include <stdint.h>
#include "hps.h"
#include "ddr3_test_master.h"
#include "led_controller.h"

#define LEDS       (HPS_LW_BRIDGE_BASE + 0x0000)
#define DDR3_TEST  (HPS_LW_BRIDGE_BASE + 0x1000)

#define REGION_A   0x00200000u
#define REGION_B   0x03000000u
#define WORDS      (1024u * 1024 / 4)
#define PATTERN_A  0xCAFE0000u
#define PATTERN_B  0xBEEF0000u

static void arm_write(uint32_t address, uint32_t pattern)
{
  volatile uint32_t *memory = (volatile uint32_t *)(uintptr_t)address;

  for (uint32_t i = 0; i < WORDS; i++)
    memory[i] = pattern + i;
  hps_barrier();        /* the FPGA must see all of it */
}

static bool arm_verify(uint32_t address, uint32_t pattern)
{
  volatile uint32_t *memory = (volatile uint32_t *)(uintptr_t)address;

  for (uint32_t i = 0; i < WORDS; i++)
    if (memory[i] != pattern + i)
      return false;
  return true;
}

/* Returns false if the FPGA counted wrong words. */
static bool fpga_run(enum ddr3_test_mode mode, uint32_t address, uint32_t pattern)
{
  ddr3_test_start(DDR3_TEST, mode, address, WORDS, pattern);
  while (!ddr3_test_done(DDR3_TEST))
    hps_watchdog_kick();
  return ddr3_test_errors(DDR3_TEST) == 0;
}

static void blink_forever(uint32_t leds)
{
  while (1) {
    led_write(LEDS, leds);
    hps_delay(2000000);
    led_write(LEDS, 0);
    hps_delay(2000000);
  }
}

int main(void)
{
  hps_init();

  led_write(LEDS, 0x01);
  arm_write(REGION_A, PATTERN_A);

  led_write(LEDS, 0x03);
  fpga_run(DDR3_TEST_WRITE, REGION_B, PATTERN_B);

  led_write(LEDS, 0x07);
  if (!arm_verify(REGION_B, PATTERN_B))
    blink_forever(0x07);

  led_write(LEDS, 0x0F);
  if (!fpga_run(DDR3_TEST_VERIFY, REGION_A, PATTERN_A))
    blink_forever(0x0F);

  led_write(LEDS, 0xFF);
  while (1)
    hps_delay(5000000);     /* keeps the watchdogs quiet */
}
