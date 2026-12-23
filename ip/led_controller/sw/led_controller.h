/*
 * led_controller.h - driver of the led_controller core.
 *
 * `base` is the address of the core as the program sees it: a constant from
 * system.h, a bus address, or a pointer from mmap().
 */
#ifndef LED_CONTROLLER_H
#define LED_CONTROLLER_H

#include <stdint.h>
#include "led_controller_regs.h"

#define LED_CONTROLLER_REG(base, name) \
  (*(volatile uint32_t *)((uintptr_t)(base) + LED_CONTROLLER_##name##_OFFSET))

/* Bit N drives LED N. */
static inline void led_write(uintptr_t base, uint32_t leds)
{
  LED_CONTROLLER_REG(base, DATA) = leds & LED_CONTROLLER_DATA_LED_MASK;
}

static inline uint32_t led_read(uintptr_t base)
{
  return LED_CONTROLLER_REG(base, DATA) & LED_CONTROLLER_DATA_LED_MASK;
}

/* 0x00MMmmpp: major, minor and patch version of the core in the FPGA. */
static inline uint32_t led_version(uintptr_t base)
{
  return LED_CONTROLLER_REG(base, VERSION);
}

#endif
