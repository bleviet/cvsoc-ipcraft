/* ddr3.ld - run from the DDR3, which U-Boot has set up before.
 *   0x00100000 - 0x001FFFFF  this program and its stacks */
MEMORY { RAM (rwx) : ORIGIN = 0x00100000, LENGTH = 1M }
INCLUDE sections.ld
