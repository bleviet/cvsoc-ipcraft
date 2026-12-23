/*
 * button_controller.h - driver of the button_controller core.
 *
 * `base` is the address of the core as the program sees it. Bit N of every
 * value stands for button N.
 */
#ifndef BUTTON_CONTROLLER_H
#define BUTTON_CONTROLLER_H

#include <stdint.h>
#include "button_controller_regs.h"

#define BUTTON_CONTROLLER_REG(base, name) \
  (*(volatile uint32_t *)((uintptr_t)(base) + BUTTON_CONTROLLER_##name##_OFFSET))

/* The buttons that are held down now. */
static inline uint32_t button_pressed(uintptr_t base)
{
  return BUTTON_CONTROLLER_REG(base, DATA) & BUTTON_CONTROLLER_DATA_PRESSED_MASK;
}

/* Forget earlier presses and let these buttons raise the interrupt. */
static inline void button_enable_irq(uintptr_t base, uint32_t buttons)
{
  BUTTON_CONTROLLER_REG(base, EDGE_CAPTURE) = BUTTON_CONTROLLER_EDGE_CAPTURE_PRESSED_MASK;
  BUTTON_CONTROLLER_REG(base, IRQ_MASK) = buttons & BUTTON_CONTROLLER_IRQ_MASK_ENABLE_MASK;
}

/*
 * The presses since the last call. Clears exactly the bits it returns, so a
 * press that arrives in between is kept. This also ends the interrupt.
 */
static inline uint32_t button_take_presses(uintptr_t base)
{
  uint32_t presses =
    BUTTON_CONTROLLER_REG(base, EDGE_CAPTURE) & BUTTON_CONTROLLER_EDGE_CAPTURE_PRESSED_MASK;
  BUTTON_CONTROLLER_REG(base, EDGE_CAPTURE) = presses;
  return presses;
}

#endif
