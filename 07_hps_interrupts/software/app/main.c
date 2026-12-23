/*
 * 07_hps_interrupts: the buttons interrupt the ARM processor.
 *
 *   KEY[0]  rotate the LED pattern by one position
 *   KEY[1]  count the presses and show the number on the LEDs
 *
 * The way of an interrupt:
 *   button_controller.irq -> FPGA interrupt 0 -> GIC ID 72 -> irq_entry
 *   (startup.S) -> irq_dispatch (gic.c) -> button_isr
 */

#include <stdint.h>
#include "gic.h"
#include "hps.h"
#include "button_controller.h"
#include "led_controller.h"

#define LEDS    (HPS_LW_BRIDGE_BASE + 0x0000)
#define BUTTONS (HPS_LW_BRIDGE_BASE + 0x1000)

/* Written by the interrupt routine, read by main(): the compiler must not keep
 * a copy in a register. */
static volatile uint8_t led_pattern = 0x01;

static void button_isr(void)
{
  static uint32_t press_count;
  uint32_t presses = button_take_presses(BUTTONS);

  if (presses & 0x1)
    led_pattern = (uint8_t)((led_pattern << 1) | (led_pattern >> 7));
  if (presses & 0x2)
    led_pattern = (uint8_t)++press_count;
}

int main(void)
{
  hps_init();
  gic_init();
  gic_connect(GIC_FPGA_IRQ(0), button_isr);
  button_enable_irq(BUTTONS, 0x3);
  hps_enable_irq();

  while (1) {
    led_write(LEDS, led_pattern);
    hps_delay(100000);
  }
}
