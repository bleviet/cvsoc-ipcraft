/*
 * gic.h - interrupts of the HPS through the Generic Interrupt Controller.
 *
 *   gic_init();
 *   gic_connect(GIC_FPGA_IRQ(0), button_isr);
 *   hps_enable_irq();
 */
#ifndef GIC_H
#define GIC_H

#include <stdint.h>

/* Interrupt N of the FPGA: `-irq N` in qsys/system.tcl. */
#define GIC_FPGA_IRQ(n) (72u + (n))

typedef void (*gic_handler)(void);

void gic_init(void);

/* Call `handler` for this interrupt, on processor core 0. */
void gic_connect(uint32_t id, gic_handler handler);

/* ID of the last interrupt, for the debugger. */
extern volatile uint32_t gic_last_id;

#endif
