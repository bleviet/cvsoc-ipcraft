/* gic.c - see gic.h */

#include "gic.h"
#include "hps.h"

#define GIC_IDS 256u

/* Distributor: which interrupts are on, and which core gets them. */
#define GICD_BASE          0xFFFED000u
#define GICD_CTLR          (*(volatile uint32_t *)(GICD_BASE + 0x000))
#define GICD_ISENABLER(n)  (*(volatile uint32_t *)(GICD_BASE + 0x100 + 4 * (n)))
#define GICD_IPRIORITYR(n) (*(volatile uint8_t *)(GICD_BASE + 0x400 + (n)))
#define GICD_ITARGETSR(n)  (*(volatile uint8_t *)(GICD_BASE + 0x800 + (n)))

/* CPU interface: hands the interrupts to this core. */
#define GICC_BASE          0xFFFEC100u
#define GICC_CTLR          (*(volatile uint32_t *)(GICC_BASE + 0x00))
#define GICC_PMR           (*(volatile uint32_t *)(GICC_BASE + 0x04))
#define GICC_IAR           (*(volatile uint32_t *)(GICC_BASE + 0x0C))
#define GICC_EOIR          (*(volatile uint32_t *)(GICC_BASE + 0x10))

volatile uint32_t gic_last_id;

static gic_handler handlers[GIC_IDS];

void gic_init(void)
{
  GICD_CTLR = 1;
  hps_barrier();
  GICC_PMR  = 0xF0;     /* let every priority above 0xF0 pass */
  GICC_CTLR = 1;
}

void gic_connect(uint32_t id, gic_handler handler)
{
  if (id >= GIC_IDS)
    return;
  handlers[id] = handler;
  GICD_IPRIORITYR(id) = 0xA0;
  GICD_ITARGETSR(id) = 0x01;
  hps_barrier();
  GICD_ISENABLER(id / 32) = 1u << (id % 32);
}

/* Called by startup.S for every IRQ. */
void irq_dispatch(void)
{
  uint32_t acknowledge = GICC_IAR;    /* also marks the interrupt as active */
  uint32_t id = acknowledge & 0x3FF;

  if (id < GIC_IDS) {
    gic_last_id = id;
    if (handlers[id])
      handlers[id]();
  }
  /* The handler has cleared its source. Make sure the write arrived before the
   * GIC looks at the interrupt line again. */
  hps_barrier();
  GICC_EOIR = acknowledge;
}
