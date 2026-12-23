# 08: Debugging the Nios II

You stop a running program with GDB, look at its variables and at the registers of the
cores. The FPGA design is that of [phase 06](../06_nios2_interrupts/README.md); `make`
builds it there if necessary. Only the firmware is new:

```make
HARDWARE := ../06_nios2_interrupts
```

## Start

<!-- run: setup -->

```bash
cd 08_nios2_debug
make
make program-sof
make gdb-server      # stays open
```

<!-- run: build -->

<!-- run: usb -->

<!-- run: program -->

<!-- run: server -->

In a second terminal:

```bash
cd 08_nios2_debug
make gdb             # or: make gdb-tui, which shows the source code
```

<!-- run: gdb -->

GDB loads the firmware and stops at the first call of `set_led()`.

## Look around

```text
(gdb) print debug_state          the variables of the program
(gdb) backtrace                  how the program came here
(gdb) finish                     run to the end of the function: the LEDs change
(gdb) inspect-leds               the registers of led_controller
(gdb) x/20ub &patterns           the pattern table
```

Now stop in the interrupt:

```text
(gdb) delete
(gdb) break process_button
(gdb) continue                   press a button on the board
(gdb) backtrace                  process_button, button_isr, the HAL ... and set_led or usleep
(gdb) inspect-buttons            EDGE_CAPTURE is 0: button_take_presses() has cleared it
```

`inspect-leds` and `inspect-buttons` are defined in `scripts/nios2_debug.gdb`.

## Try it

Change a register by hand, without the program: `set *(unsigned *)0x10010 = 0x55`.

Next: [08b_niosv_debug](../08b_niosv_debug/README.md) or [09_hps_debug](../09_hps_debug/README.md)
