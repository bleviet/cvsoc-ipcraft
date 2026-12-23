# 04b: LEDs from a RISC-V processor

The system of [04](../04_nios2_led/README.md) with the successor of the Nios II: the Nios
V/m, a RISC-V processor. The core `led_controller` is the same, down to the last file. The
firmware is in C++ and has a command line.

## Build and load it

This needs Quartus 25.1, a license file for the Nios V, and for the firmware the RiscFree tools
([installation](../docs/howto_install_the_tools.md#license-for-the-nios-v)).

<!-- run: setup -->

```bash
cd 04b_niosv_led
make                 # design, timing and firmware
make program-sof
make download-elf
make terminal        # Ctrl+C to leave
```

<!-- run: hardware -->

<!-- run: app -->

<!-- run: usb -->

<!-- run: program -->

<!-- run: download -->

The LEDs show the patterns of phase 04 until you type a command:

```text
help
led.control 0xaa
led.toggle 0
led.status
led.cycle on
```

<!-- run: terminal -->

<!-- run: observe -->

## What differs from 04

| | 04 | 04b |
|---|---|---|
| Quartus | 23.1 | 25.1 |
| `Makefile` | `include ../common/make/nios2.mk` | `include ../common/make/niosv.mk` |
| `qsys/system.tcl` | `nios2_system 32768` | `niosv_system 65536` |
| Core, address, driver | `led_controller` at `0x00010010`, `led_controller.h` | the same |

A core that you describe with IPCraft does not know which processor uses it.

`project.tcl` has one more line, `SEED 2`. The seed is the starting point of the search for
a good placement. With the default one, a signal inside the debug module of the Nios V
arrived 0.1 ns too early, which `make check_timing` reports as an error.

## The program

`software/app/led.hpp` is a class for the LEDs around `led_controller.h`. The address is a
template parameter, so the compiler knows it and the class costs nothing at run time:

```cpp
using BoardLed = Led<LEDS_BASE>;
```

The command line and the UART are in `common/software/niosv_shell/`. A command is a name,
a help text and a function: see the table at the end of `main.cpp`.

## Try it

Add a command `led.invert` that writes the complement of `led_.status()`.

Next: [05_hps_led](../05_hps_led/README.md), with the ARM processor of the chip.
