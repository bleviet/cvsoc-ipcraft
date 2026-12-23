/* sections.ld - included by ocram.ld and ddr3.ld, which define the region RAM. */

ENTRY(_start)

SECTIONS
{
  .startup : { *(.startup) } > RAM        /* first, so _start is near the base */
  .text    : { *(.text .text.* .rodata .rodata.*) } > RAM
  .data    : { *(.data .data.*) . = ALIGN(4); } > RAM
  .bss (NOLOAD) : {
    . = ALIGN(4);
    __bss_start = .;
    *(.bss .bss.* COMMON)
    . = ALIGN(4);
    __bss_end = .;
  } > RAM

  /* Stacks grow down from the end of the region and must be 8-byte aligned. */
  _irq_stack_top = ORIGIN(RAM) + LENGTH(RAM) - 8;
  _stack_top     = _irq_stack_top - 0x400;
}
