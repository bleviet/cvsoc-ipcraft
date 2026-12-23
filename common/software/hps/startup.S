/*
 * startup.S - first instructions of a bare-metal program on the Cortex-A9.
 *
 * Works from the on-chip RAM and from the DDR3 (see ocram.ld and ddr3.ld).
 * A boot loader may have run before, so nothing is taken for granted: the caches
 * and the MMU are turned off and the exception vectors are pointed here.
 */

    .arm
    .section .startup, "ax", %progbits
    .global _start

    /* Exception vectors. Anything unexpected starts the program again. */
    .balign 32
_vectors:
    b       _start          /* 0x00 reset */
    b       _start          /* 0x04 undefined instruction */
    b       _start          /* 0x08 supervisor call */
    b       _start          /* 0x0C prefetch abort */
    b       _start          /* 0x10 data abort */
    b       _start          /* 0x14 reserved */
    b       irq_entry       /* 0x18 IRQ */
    b       _start          /* 0x1C FIQ */

_start:
    /* Each processor mode has its own stack pointer. Interrupts stay off until
     * the program enables them (hps_enable_irq). */
    msr     cpsr_c, #0xD2                   /* IRQ mode, IRQ and FIQ masked */
    ldr     sp, =_irq_stack_top
    msr     cpsr_c, #0xD3                   /* supervisor mode, the same */
    ldr     sp, =_stack_top

    /* SCTLR: instruction cache, data cache and MMU off. Without the MMU every
     * address is a physical one, and registers are never cached. */
    mrc     p15, 0, r0, c1, c0, 0
    bic     r0, r0, #(1 << 12)
    bic     r0, r0, #((1 << 2) | (1 << 0))
    mcr     p15, 0, r0, c1, c0, 0
    isb

    /* Forget instructions of an earlier program at the same address. */
    mov     r0, #0
    mcr     p15, 0, r0, c7, c5, 0
    isb

    ldr     r0, =_vectors                   /* VBAR */
    mcr     p15, 0, r0, c12, c0, 0
    isb

    ldr     r0, =__bss_start                /* C expects zeros in .bss */
    ldr     r1, =__bss_end
    mov     r2, #0
1:  cmp     r0, r1
    strlo   r2, [r0], #4
    blo     1b

    bl      main
2:  b       2b

/*
 * The processor jumps here in IRQ mode. Save what a C function may change, call
 * irq_dispatch() (gic.c), and return to the interrupted instruction: the ^ also
 * restores its mode and flags.
 */
irq_entry:
    sub     lr, lr, #4
    stmfd   sp!, {r0-r3, r12, lr}
    bl      irq_dispatch
    ldmfd   sp!, {r0-r3, r12, pc}^
