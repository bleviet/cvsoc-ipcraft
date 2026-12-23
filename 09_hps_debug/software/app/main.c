/*
 * 09_hps_debug: a program to explore with GDB.
 *
 * It shows a sequence of patterns and counts what happens in debug_state.
 * scripts/hps_debug.gdb stops it at main() and watches the LED pattern. Things
 * to try:
 *
 *   next-pattern                run until the pattern changes
 *   hbreak button_isr           then press a button
 *   backtrace                   the way into the interrupt routine
 *   inspect-gic                 the interrupt controller
 */

#include <stdint.h>
#include "gic.h"
#include "hps.h"
#include "button_controller.h"
#include "led_controller.h"

#define LEDS    (HPS_LW_BRIDGE_BASE + 0x0000)
#define BUTTONS (HPS_LW_BRIDGE_BASE + 0x1000)

volatile struct {
  uint32_t step_count;    /* patterns shown, KEY[1] sets it to 0 */
  uint32_t irq_count;     /* button interrupts since the start */
  uint8_t  led_pattern;   /* what the LEDs show */
  uint8_t  last_presses;  /* buttons of the last interrupt */
} debug_state;

static const uint8_t patterns[] = {
  0x01, 0x03, 0x07, 0x0F, 0x1F, 0x3F, 0x7F, 0xFF,
  0x7F, 0x3F, 0x1F, 0x0F, 0x07, 0x03, 0x01, 0x00,
  0xAA, 0x55, 0xFF, 0x00,
};

/* `noinline` gives the functions a stack frame of their own. */
static void __attribute__((noinline)) set_led(uint8_t pattern)
{
  led_write(LEDS, pattern);
  debug_state.led_pattern = pattern;
}

static void __attribute__((noinline)) button_isr(void)
{
  uint32_t presses = button_take_presses(BUTTONS);

  debug_state.last_presses = (uint8_t)presses;
  debug_state.irq_count++;
  if (presses & 0x2)
    debug_state.step_count = 0;
}

int main(void)
{
  hps_init();
  gic_init();
  gic_connect(GIC_FPGA_IRQ(0), button_isr);
  button_enable_irq(BUTTONS, 0x3);
  hps_enable_irq();

  while (1) {
    set_led(patterns[debug_state.step_count % sizeof(patterns)]);
    debug_state.step_count++;
    hps_delay(2000000);
  }
}
