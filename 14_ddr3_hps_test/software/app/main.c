/*
 * 14_ddr3_hps_test: the ARM processor tests the DDR3 memory of the board.
 *
 *   0x00100000 - 0x001FFFFF  this program
 *   0x00200000 - 0x03FFFFFF  tested memory, 62 MB
 *
 * U-Boot must have set up the DDR3 controller before.
 *
 * LEDs: a moving light while testing, all on when every test has passed. If a
 * test fails, its number blinks: LED 0 walking ones, LED 1 address as data,
 * LED 2 alternating patterns.
 */

#include <stdbool.h>
#include <stdint.h>
#include "hps.h"
#include "led_controller.h"

#define LEDS         (HPS_LW_BRIDGE_BASE + 0x0000)
#define TEST_BASE    0x00200000u
#define TEST_BYTES   (62u * 1024 * 1024)
#define TEST_WORDS   (TEST_BYTES / 4)
#define PAGE_WORDS   (4096u / 4)

static volatile uint32_t *const memory = (volatile uint32_t *)TEST_BASE;

/* Move the light every 1M words. LEDs 6 and 7 show the number of the test. */
static void show_progress(uint32_t word, unsigned test)
{
  if (word % (1u << 20) != 0)
    return;
  led_write(LEDS, (1u << ((word >> 20) % 6)) | (test << 6));
  hps_watchdog_kick();
}

/* A stuck or shorted data line: write every single bit, once per 4 KB page. */
static bool test_walking_ones(void)
{
  for (uint32_t i = 0; i < TEST_WORDS; i += PAGE_WORDS) {
    show_progress(i, 0);
    for (unsigned bit = 0; bit < 32; bit++) {
      memory[i] = 1u << bit;
      hps_barrier();
      if (memory[i] != 1u << bit)
        return false;
    }
  }
  return true;
}

/* A wrong address line: every word holds its own address. All words are written
 * before the first is read, so two addresses that share a word are noticed. */
static bool test_address_as_data(void)
{
  for (uint32_t i = 0; i < TEST_WORDS; i++) {
    show_progress(i, 1);
    memory[i] = TEST_BASE + 4 * i;
  }
  hps_barrier();
  for (uint32_t i = 0; i < TEST_WORDS; i++) {
    show_progress(i, 1);
    if (memory[i] != TEST_BASE + 4 * i)
      return false;
  }
  return true;
}

/* Lines that influence each other: neighbouring bits always differ. */
static bool test_alternating(uint32_t pattern)
{
  for (uint32_t i = 0; i < TEST_WORDS; i++) {
    show_progress(i, 2);
    memory[i] = pattern;
  }
  hps_barrier();
  for (uint32_t i = 0; i < TEST_WORDS; i++) {
    show_progress(i, 2);
    if (memory[i] != pattern)
      return false;
  }
  return true;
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

  if (!test_walking_ones())
    blink_forever(1u << 0);
  if (!test_address_as_data())
    blink_forever(1u << 1);
  if (!test_alternating(0xAAAAAAAA) || !test_alternating(0x55555555))
    blink_forever(1u << 2);

  led_write(LEDS, 0xFF);
  while (1)
    hps_delay(5000000);     /* keeps the watchdogs quiet */
}
