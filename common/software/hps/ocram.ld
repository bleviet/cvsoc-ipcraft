/* ocram.ld - run from the 64 KB on-chip RAM of the HPS. Needs no DDR3. */
MEMORY { RAM (rwx) : ORIGIN = 0xFFFF0000, LENGTH = 64K }
INCLUDE sections.ld
