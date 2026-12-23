/*
 * 06b_niosv_interrupts: the buttons interrupt the processor.
 *
 *   KEY[0]  rotate the LED pattern by one position
 *   KEY[1]  count the presses and show the number on the LEDs
 *
 * button_controller holds its interrupt line high until the recorded presses are
 * cleared. The HAL calls button_isr() for it. LEDS_BASE, BUTTONS_BASE and
 * BUTTONS_IRQ come from system.h, generated from the Platform Designer system.
 */

#include <stddef.h>
#include <stdint.h>
#include "system.h"
#include "sys/alt_irq.h"
#include "button_controller.h"
#include "led_controller.h"

/* Written by the interrupt routine, read by main(): the compiler must not keep
 * a copy in a register. */
static volatile uint8_t led_pattern = 0x01;

static void button_isr(void *context)
{
  static uint32_t press_count;
  (void)context;

  uint32_t presses = button_take_presses(BUTTONS_BASE);

  if (presses & 0x1)
    led_pattern = (uint8_t)((led_pattern << 1) | (led_pattern >> 7));
  if (presses & 0x2)
    led_pattern = (uint8_t)++press_count;
}

int main(void)
{
  alt_ic_isr_register(BUTTONS_IRQ_INTERRUPT_CONTROLLER_ID, BUTTONS_IRQ,
                      button_isr, NULL, NULL);
  button_enable_irq(BUTTONS_BASE, 0x3);

  while (1)
    led_write(LEDS_BASE, led_pattern);
}
