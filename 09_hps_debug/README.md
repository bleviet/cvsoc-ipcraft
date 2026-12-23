# 09: Debugging the ARM processor

GDB for the ARM core, with the FPGA design of [phase 07](../07_hps_interrupts/README.md).
The server is OpenOCD, which works with the debug hardware in the ARM cores.

## Start

<!-- run: setup -->

```bash
cd 09_hps_debug
make
make program-sof
make gdb-server      # restarts the HPS, stops it and stays open
```

<!-- run: build -->

<!-- run: usb -->

<!-- run: program -->

<!-- run: server -->

In a second terminal:

```bash
cd 09_hps_debug
make gdb             # or: make gdb-tui
```

<!-- run: gdb -->

GDB loads the program into the on-chip RAM and stops at `main()`.

## Watch a variable

`scripts/hps_debug.gdb` has set a *watchpoint*: the processor itself watches the address of
`debug_state.led_pattern`. Run to the next change:

```text
(gdb) next-pattern
$1 = 0x1
(gdb) next-pattern
$2 = 0x3
```

## Follow an interrupt

```text
(gdb) disable 2                  the watchpoint
(gdb) hbreak button_isr
(gdb) continue                   press a button on the board
(gdb) inspect-gic                bit 8 of ISENABLER2 is interrupt 72
(gdb) inspect-buttons            EDGE_CAPTURE still has the press
(gdb) finish
(gdb) inspect-buttons            now it is clear, and the interrupt with it
```

`hbreak` uses one of six breakpoints in hardware. They also work in memory that GDB cannot
write.

## Try it

Change a variable: after `set var debug_state.step_count = 6` the next `next-pattern` shows
`0xff`, the eighth pattern in the table.

Next: [14_ddr3_hps_test](../14_ddr3_hps_test/README.md)
