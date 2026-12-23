# 04: LEDs from a Nios II processor

Now a program sets the LEDs. The FPGA contains a small processor, the Nios II, and the
first core with registers: `led_controller`. Later phases use the same core with a RISC-V
processor, the ARM cores, Linux and Zephyr, without a change.

## Build and load it

Nios II needs Quartus 23.1 (local or as a Docker image).

<!-- run: setup -->

```bash
cd 04_nios2_led
make                 # design, timing and firmware
make program-sof     # load the design into the FPGA
make download-elf    # load the firmware into its memory and start it
```

<!-- run: build -->

<!-- run: usb -->

<!-- run: program -->

<!-- run: download -->

The LEDs fill up from the right, empty again, and blink.

<!-- run: observe -->

## What is in it

```text
          ┌────────────── nios2_system (Platform Designer) ───────────────┐
clock ──> │ Nios II ──┬── on-chip RAM, 32 KB                              │
          │           ├── JTAG UART, for printf                           │
          │           └── led_controller at 0x00010010 ──────────────────>│──> led[7:0]
          └───────────────────────────────────────────────────────────────┘
```

`qsys/system.tcl` builds this system. The part that is the same in every Nios II phase is
in `common/qsys/nios2.tcl`, so only the cores of the phase remain:

```tcl
nios2_system  32768
add_core      leds led_controller 0x00010010
export_signal led leds.led
```

`add_core` connects clock, reset and registers. It can do that for every core in `ip/`,
because they all use the same names (`clk`, `rst`, `csr`).

## A core with registers

`led_controller` is described by two files:

- `led_controller.ip.yml`: clock, reset, the bus interface `csr` and the port `led`.
- `led_controller.mm.yml`: the registers behind `csr`.

```yaml
- name: DATA
  offset: 0x00
  access: read-write
  description: LED pattern
  fields:
    - name: LED
      bits: "[7:0]"
      access: read-write
      resetValue: 0
```

![Symbol of led_controller](../docs/images/led_controller.svg)

From these, IPCraft generates the files on the left. You write those on the right:

| Generated | Written by hand |
|---|---|
| `rtl/led_controller_avmm.vhd`: the Avalon bus | `rtl/led_controller_core.vhd`: what the core does |
| `rtl/led_controller_regs.vhd`: the registers | `sw/led_controller.h`: `led_write()`, `led_read()` |
| `rtl/led_controller.vhd`: top level | `tb/led_controller_behavior.py`: test of the logic |
| `altera/led_controller_hw.tcl`: component | |
| `sw/led_controller_regs.h`: offsets and masks | |
| [`docs/led_controller_registers.md`](../ip/led_controller/docs/led_controller_registers.md) | |

The logic of this core is a single line, because the registers do the work:

```vhdl
led <= regs_in.data.led;
```

## The program

`software/app/main.c` gets the address from `system.h`, which the BSP generator writes from
the Platform Designer system, and the registers from the core:

```c
#include "system.h"
#include "led_controller.h"

led_write(LEDS_BASE, patterns[i]);
```

So no address and no bit position is written down twice. If you move the core in
`qsys/system.tcl` or change a register in the `.mm.yml`, the program follows.

## Try it

- Add a pattern to `patterns[]`, then `make download-elf`. The FPGA design stays as it is.
- Print the version of the core (`#include <stdio.h>`), and watch it with `make terminal`:

  ```c
  printf("led_controller %06lx\n", (unsigned long)led_version(LEDS_BASE));   /* 010000: version 1.0.0 */
  ```

Next: [04b_niosv_led](../04b_niosv_led/README.md), the same with RISC-V.
