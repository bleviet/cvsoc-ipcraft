# 05: LEDs from the ARM processor

The Cyclone V has two ARM Cortex-A9 cores beside the FPGA, the *hard processor system*
(HPS). They reach cores in the FPGA over a bridge. In this phase an ARM core sets the LEDs,
without an operating system.

All Linux phases use the FPGA design of this phase, too.

## Build and load it

<!-- run: setup -->

```bash
cd 05_hps_led
make                 # design, timing and program, about 10 minutes
make program-sof     # stops the ARM cores, then loads the FPGA
make download-elf    # loads the program into the on-chip RAM and starts it
```

<!-- run: build -->

<!-- run: usb -->

<!-- run: program -->

<!-- run: download -->

The LEDs show the patterns of phase 04. This also works with an SD card with Linux in the
board: `download-elf` restarts the HPS and stops it before Linux starts.

<!-- run: observe -->

## What is in it

```text
┌──────── HPS (always in the chip) ────────┐   ┌──────── FPGA ────────┐
│ ARM Cortex-A9 ── lightweight bridge ─────┼──>│ led_controller       │──> led[7:0]
│                  at 0xFF200000           │   │ at offset 0x0000     │
└──────────────────────────────────────────┘   └──────────────────────┘
```

`qsys/system.tcl` has the same two lines for the core as in the Nios phases:

```tcl
hps_system
add_core      leds led_controller 0x00000000
export_signal led leds.led
```

`hps_system` (`common/qsys/hps.tcl`) adds the HPS with the settings for the DDR3 memory of
the DE10-Nano. This phase does not use that memory, but Linux needs the settings later.

## The program

There is no BSP generator for the ARM cores here, so `main.c` adds up the address itself.
The driver is the one from phase 04:

```c
#define LEDS (HPS_LW_BRIDGE_BASE + 0x0000)

hps_init();
led_write(LEDS, patterns[i]);
```

After a reset the ARM core starts at a fixed address without a stack, the bridge is closed
and a watchdog is running. `common/software/hps/` deals with that:

- `startup.S`: stack, empty variables, jump to `main()`.
- `hps.c`: `hps_init()` opens the bridge and feeds the watchdogs.
- `ocram.ld`: the program is in the 64 KB on-chip RAM.

An access to the bridge while it is closed, or while the FPGA is empty, stops the processor
with a data abort. That is why the design must be loaded first.

## Try it

Read the version of the core and show it on the LEDs:

```c
led_write(LEDS, led_version(LEDS) >> 16);     /* 0x01: version 1.x.x */
```

Next: [06_nios2_interrupts](../06_nios2_interrupts/README.md)
