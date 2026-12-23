/*
 * 05_hps_led: the ARM processor shows a sequence of patterns on the LEDs.
 *
 * The LED core is in the FPGA, at offset 0 of the lightweight bridge.
 */

#include <stdint.h>
#include "hps.h"
#include "led_controller.h"

#define LEDS (HPS_LW_BRIDGE_BASE + 0x0000)

static const uint8_t patterns[] = {
  0x01, 0x03, 0x07, 0x0F, 0x1F, 0x3F, 0x7F, 0xFF,
  0x7F, 0x3F, 0x1F, 0x0F, 0x07, 0x03, 0x01, 0x00,
  0xAA, 0x55, 0xAA, 0x55, 0xFF, 0x00,
};

int main(void)
{
  hps_init();

  while (1) {
    for (unsigned i = 0; i < sizeof(patterns); i++) {
      led_write(LEDS, patterns[i]);
      hps_delay(2000000);
    }
  }
}
