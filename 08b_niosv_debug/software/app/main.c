/*
 * 08b_niosv_debug: a program to explore with GDB.
 *
 * It shows a sequence of patterns and counts what happens in debug_state.
 * scripts/niosv_debug.gdb stops it at set_led(). Things to try:
 *
 *   print debug_state           the whole structure
 *   break process_button        then press a button
 *   backtrace                   the way into the interrupt routine
 *   inspect-buttons             the registers of the button core
 *
 * The functions are `noinline`, so that each has a stack frame of its own.
 */

#include <stddef.h>
#include <stdint.h>
#include <unistd.h>
#include "system.h"
#include "sys/alt_irq.h"
#include "button_controller.h"
#include "led_controller.h"

static volatile struct {
  uint32_t step_count;    /* patterns shown, KEY[1] sets it to 0 */
  uint32_t irq_count;     /* interrupts since the start */
  uint8_t  led_pattern;   /* what the LEDs show */
  uint8_t  last_presses;  /* buttons of the last interrupt */
} debug_state;

static const uint8_t patterns[] = {
  0x01, 0x03, 0x07, 0x0F, 0x1F, 0x3F, 0x7F, 0xFF,
  0x7F, 0x3F, 0x1F, 0x0F, 0x07, 0x03, 0x01, 0x00,
  0xAA, 0x55, 0xFF, 0x00,
};

static void __attribute__((noinline)) set_led(uint8_t pattern)
{
  led_write(LEDS_BASE, pattern);
  debug_state.led_pattern = pattern;
}

static void __attribute__((noinline)) process_button(uint8_t presses)
{
  debug_state.last_presses = presses;
  debug_state.irq_count++;

  if (presses & 0x2)
    debug_state.step_count = 0;
}

static void button_isr(void *context)
{
  (void)context;
  process_button((uint8_t)button_take_presses(BUTTONS_BASE));
}

int main(void)
{
  alt_ic_isr_register(BUTTONS_IRQ_INTERRUPT_CONTROLLER_ID, BUTTONS_IRQ,
                      button_isr, NULL, NULL);
  button_enable_irq(BUTTONS_BASE, 0x3);

  while (1) {
    set_led(patterns[debug_state.step_count % sizeof(patterns)]);
    debug_state.step_count++;
    usleep(300000);
  }
}
