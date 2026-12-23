/*
 * 04_nios2_led: show a sequence of patterns on the LEDs.
 *
 * LEDS_BASE comes from system.h, which the BSP generator writes from the
 * Platform Designer system. led_controller.h is the driver of the IP core.
 */

#include <stdint.h>
#include <unistd.h>
#include "system.h"
#include "led_controller.h"

static const uint8_t patterns[] = {
  0x01, 0x03, 0x07, 0x0F, 0x1F, 0x3F, 0x7F, 0xFF,
  0x7F, 0x3F, 0x1F, 0x0F, 0x07, 0x03, 0x01, 0x00,
  0xAA, 0x55, 0xFF, 0x00,
};

int main(void)
{
  while (1) {
    for (unsigned i = 0; i < sizeof(patterns); i++) {
      led_write(LEDS_BASE, patterns[i]);
      usleep(200000);
    }
  }
}
